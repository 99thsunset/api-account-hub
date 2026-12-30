import WebKit

@MainActor
protocol PortalCheckInPerforming {
    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        verifyOnly: Bool,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult
}

@MainActor
struct PortalCheckInService: PortalCheckInPerforming {
    static func bootstrap(for origin: String) -> String? {
        bootstrap(resource: "PortalCheckIn", for: origin)
    }

    private static func bootstrap(resource: String, for origin: String) -> String? {
        let resources = Bundle.main.url(forResource: "APIAccountHub_APIAccountHub", withExtension: "bundle")
            .flatMap(Bundle.init(url:))
        guard let url = Bundle.main.url(forResource: resource, withExtension: "js")
                ?? resources?.url(forResource: resource, withExtension: "js"),
              let source = try? String(contentsOf: url, encoding: .utf8),
              let encodedOrigin = try? JSONEncoder().encode(origin),
              let literal = String(data: encodedOrigin, encoding: .utf8) else { return nil }
        return source + "\ninstall\(resource)(\(literal));"
    }

    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        verifyOnly: Bool = false,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult {
        try Task.checkCancellation()
        let settings = try settings.validated()
        let origin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let url = URL(string: websiteURL) else { throw EndpointAddressError.invalidWebsiteURL }
        guard let script = Self.bootstrap(for: origin),
              webView == nil || webView?.configuration.websiteDataStore.identifier == accountID else {
            return AccountCheckInResult(status: verifyOnly ? .uncertain : .failed, issue: .browserInitialization)
        }

        // Only a load before any signing action may start a fresh browser. User-owned
        // windows and ongoing OAuth flows must never be replaced by a retry.
        var canRetry = webView == nil && githubCredentials?.continueExistingOAuth != true && !verifyOnly
        while true {
            try Task.checkCancellation()
            do {
                let session = webView == nil ? PortalBrowserSession(accountID: accountID, origin: origin, script: script) : nil
                defer { session?.close() }
                guard let browser = webView ?? session?.webView else { throw AccountCheckInIssue.browserInitialization }
                if let session {
                    try await session.load(url)
                    // Allow the portal to restore the account and make its first authenticated reads.
                    try await Task.sleep(for: .seconds(2))
                }
                return try await run(
                    websiteURL: url, origin: origin, script: script, settings: settings,
                    githubCredentials: githubCredentials, verifyOnly: verifyOnly, session: session, using: browser
                )
            } catch let issue as AccountCheckInIssue {
                try Task.checkCancellation()
                guard canRetry, issue.canRetryLoad else {
                    let status: AccountCheckInStatus = issue == .needsLogin ? .needsLogin : .failed
                    return AccountCheckInResult(status: verifyOnly ? .uncertain : status, issue: issue)
                }
                canRetry = false
                try await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private func run(
        websiteURL: URL, origin: String, script: String, settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?, verifyOnly: Bool,
        session: PortalBrowserSession?, using browser: WKWebView
    ) async throws -> AccountCheckInResult {
        if !verifyOnly, let githubCredentials, githubCredentials.continueExistingOAuth {
            return try await performAgentRouterGitHubLogin(
                origin: origin, credentials: githubCredentials, session: session, continuingOAuth: true, using: browser
            )
        }
        let path = websiteURL.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        let prefix = path.isEmpty ? "" : "/\(path)"
        try await prepare(browser, origin: origin, script: script)
        if !verifyOnly, settings.mode != .page {
            let response = try await evaluate(
                "return JSON.stringify(await window.__iApiCheckIn.background(prefix));",
                arguments: ["prefix": prefix], using: browser
            )
            if response.retryableLoad == true, response.status == "failed", let issue = response.issue {
                throw issue
            }
            if response.submitted != true, response.status == "requiresRelogin" || response.status == "needsLogin",
               let githubCredentials {
                return try await performAgentRouterGitHubLogin(
                    origin: origin, credentials: githubCredentials, session: session, continuingOAuth: false, using: browser
                )
            }
            if response.result.status == .uncertain {
                return try await verify(prefix: prefix, after: response, using: browser)
            }
            if settings.mode == .background || response.allowPageFallback != true {
                return response.result
            }
        }
        if settings.mode != .background, !settings.pagePath.isEmpty {
            guard let url = URL(string: settings.pagePath, relativeTo: URL(string: origin)),
                  (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == origin else {
                throw AccountCheckInError.invalidSettings
            }
            if browser.url != url.absoluteURL || !verifyOnly {
                try await navigate(to: url.absoluteURL, session: session, using: browser)
                try await prepare(browser, origin: origin, script: script)
            }
        }
        if verifyOnly { return try await verify(prefix: prefix, using: browser) }
        for navigation in 0..<3 {
            let response = try await evaluate(
                "return JSON.stringify(await window.__iApiCheckIn.page(selector, allowNavigation));",
                arguments: ["selector": settings.buttonSelector, "allowNavigation": navigation < 2], using: browser
            )
            if response.retryableLoad == true, response.status == "failed", let issue = response.issue {
                throw issue
            }
            if response.result.status == .uncertain {
                return try await verify(prefix: prefix, after: response, using: browser)
            }
            if response.result.status == .requiresRelogin || response.result.status == .needsLogin,
               let githubCredentials {
                return try await performAgentRouterGitHubLogin(
                    origin: origin, credentials: githubCredentials, session: session, continuingOAuth: false, using: browser
                )
            }
            guard response.status == "navigate", let path = response.path,
                  let url = URL(string: path),
                  (try? EndpointAddress.normalizedOrigin(path)) == origin else {
                return response.result
            }
            try await navigate(to: url, session: session, using: browser)
            try await prepare(browser, origin: origin, script: script)
        }
        return AccountCheckInResult(status: .unsupported)
    }

    private func prepare(_ browser: WKWebView, origin: String, script: String) async throws {
        try await waitForLoad(browser)
        guard let url = browser.url else { throw AccountCheckInIssue.pageLoadFailed }
        guard (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == origin else {
            throw AccountCheckInIssue.needsLogin
        }
        do {
            let ready = try await CheckInScriptCall().run(
                script + "\nreturn document.readyState === 'complete' && !!window.__iApiCheckIn ? 'ready' : 'unavailable';",
                using: browser, timeout: .seconds(10)
            )
            guard ready == "ready" else { throw AccountCheckInIssue.browserInitialization }
        } catch let issue as AccountCheckInIssue {
            throw issue
        } catch {
            try Task.checkCancellation()
            if PortalBrowserSession.loadIssue(for: error) == .browserTerminated { throw AccountCheckInIssue.browserTerminated }
            throw AccountCheckInIssue.browserInitialization
        }
    }

    private func verify(prefix: String, after reply: CheckInReply? = nil, using browser: WKWebView) async throws -> AccountCheckInResult {
        try Task.checkCancellation()
        do {
            try await waitForLoad(browser)
            let checked = try await evaluate(
                "return JSON.stringify(await window.__iApiCheckIn.verify(prefix));",
                arguments: ["prefix": prefix], using: browser, timeout: .seconds(20)
            )
            if checked.status == "alreadyCompleted" { return checked.result }
            return AccountCheckInResult(status: .uncertain, issue: checked.issue ?? reply?.issue)
        } catch let issue as AccountCheckInIssue {
            return AccountCheckInResult(status: .uncertain, issue: issue)
        }
    }

    private func performAgentRouterGitHubLogin(
        origin: String, credentials: AgentRouterGitHubCredentials, session: PortalBrowserSession?,
        continuingOAuth: Bool, using browser: WKWebView
    ) async throws -> AccountCheckInResult {
        do {
            return try await runGitHubLogin(
                origin: origin, credentials: credentials, session: session, continuingOAuth: continuingOAuth, using: browser
            )
        } catch {
            try Task.checkCancellation()
            // The OAuth callback itself can grant credit. Never restart login after an interruption.
            return AccountCheckInResult(status: .uncertain, issue: error as? AccountCheckInIssue)
        }
    }

    private func runGitHubLogin(
        origin: String,
        credentials: AgentRouterGitHubCredentials,
        session: PortalBrowserSession?,
        continuingOAuth: Bool,
        using browser: WKWebView
    ) async throws -> AccountCheckInResult {
        guard let script = Self.bootstrap(resource: "AgentRouterGitHubLogin", for: origin) else {
            return AccountCheckInResult(status: .failed, issue: .browserInitialization)
        }
        if let session { session.allowGitHubOAuth = true }
        try await waitForLoad(browser)
        _ = try await browser.evaluateJavaScript(script)

        var shouldWaitForCurrentOAuth = false
        if continuingOAuth, let currentURL = browser.url {
            let host = currentURL.host?.lowercased()
            if host == "github.com" {
                shouldWaitForCurrentOAuth = true
            } else if (try? EndpointAddress.normalizedOrigin(currentURL.absoluteString)) == origin {
                let status = try await evaluateHelper(
                    "return window.__iApiAgentRouterGitHub.callbackStatus();",
                    using: browser
                )
                switch status {
                case "succeeded": return AccountCheckInResult(status: .succeeded)
                case "alreadyCompleted": return AccountCheckInResult(status: .alreadyCompleted)
                case "creditNotClaimed": return AccountCheckInResult(status: .creditNotClaimed)
                default: break
                }
                shouldWaitForCurrentOAuth = currentURL.path == "/oauth/github"
            }
        }

        if !shouldWaitForCurrentOAuth {
            let logoutResult = try await evaluateHelper(
                "return await window.__iApiAgentRouterGitHub.logoutAndOpenLogin();",
                using: browser
            )
            guard logoutResult == "loggedOut" else {
                return AccountCheckInResult(status: .failed)
            }

            guard let loginURL = URL(string: "\(origin)/login") else {
                throw EndpointAddressError.invalidWebsiteURL
            }
            try await navigate(to: loginURL, session: session, using: browser)
            _ = try await browser.evaluateJavaScript(script)
            let startResult = try await evaluateHelper(
                "return window.__iApiAgentRouterGitHub.startGitHubOAuth();",
                using: browser
            )
            guard startResult == "oauthStarted" else {
                return AccountCheckInResult(status: .needsVerification)
            }
        }

        var submittedPageURLs = Set<String>()
        var loginPageWaitCount = 0
        for _ in 0..<180 {
            try Task.checkCancellation()
            try await Task.sleep(for: .milliseconds(500))
            try await waitForLoad(browser)

            guard let currentURL = browser.url,
                let host = currentURL.host?.lowercased()
            else {
                continue
            }

            if host == "github.com" {
                _ = try await browser.evaluateJavaScript(script)
                let pageKey = currentURL.path
                if submittedPageURLs.contains(pageKey) {
                    let state = try await githubPageState(using: browser)
                    if state == "needsVerification" || state == "needsCredentials" {
                        return AccountCheckInResult(status: state == "needsCredentials" ? .needsGitHubCredentials : .needsVerification)
                    }
                    if state == "loginFailed" {
                        return AccountCheckInResult(status: .needsGitHubCredentials)
                    }
                    continue
                }

                let totpCode: String?
                if let secret = credentials.totpSecret {
                    if GitHubTOTP.secondsRemaining() <= 5 {
                        try await Task.sleep(for: .seconds(GitHubTOTP.secondsRemaining() + 1))
                    }
                    totpCode = try GitHubTOTP.code(secret: secret)
                } else {
                    totpCode = nil
                }

                let pageResult = try await callGitHubPageHandler(
                    username: credentials.username,
                    password: credentials.password,
                    totpCode: totpCode,
                    using: browser
                )
                switch pageResult {
                case "submitted":
                    submittedPageURLs.insert(pageKey)
                case "waiting":
                    submittedPageURLs.insert(pageKey)
                case "needsCredentials":
                    return AccountCheckInResult(status: .needsGitHubCredentials)
                case "needsVerification":
                    return AccountCheckInResult(status: .needsVerification)
                case "wrongOrigin":
                    continue
                default:
                    continue
                }
            } else if (try? EndpointAddress.normalizedOrigin(currentURL.absoluteString)) == origin {
                _ = try await browser.evaluateJavaScript(script)
                let callbackStatus = try await evaluateHelper(
                    "return window.__iApiAgentRouterGitHub.callbackStatus();",
                    using: browser
                )
                switch callbackStatus {
                case "succeeded": return AccountCheckInResult(status: .succeeded)
                case "alreadyCompleted": return AccountCheckInResult(status: .alreadyCompleted)
                case "creditNotClaimed": return AccountCheckInResult(status: .creditNotClaimed)
                default: break
                }
                if currentURL.path == "/login", submittedPageURLs.isEmpty {
                    loginPageWaitCount += 1
                    if loginPageWaitCount >= 20 {
                        return AccountCheckInResult(status: .needsVerification)
                    }
                } else {
                    loginPageWaitCount = 0
                }
            }
        }

        return AccountCheckInResult(status: .needsVerification)
    }

    private func githubPageState(using browser: WKWebView) async throws -> String {
        try await callGitHubPageHandler(username: nil, password: nil, totpCode: nil, using: browser)
    }

    private func callGitHubPageHandler(
        username: String?,
        password: String?,
        totpCode: String?,
        using browser: WKWebView
    ) async throws -> String {
        let source = "return window.__iApiAgentRouterGitHub.handleGitHubPage(username, password, totpCode);"
        return try await browser.callAsyncJavaScript(
            source,
            arguments: [
                "username": username ?? "",
                "password": password ?? "",
                "totpCode": totpCode ?? "",
            ],
            in: nil,
            contentWorld: .page
        ) as? String ?? "needsVerification"
    }

    private func evaluateHelper(_ source: String, using browser: WKWebView) async throws -> String {
        try Task.checkCancellation()
        return try await browser.callAsyncJavaScript(source, arguments: [:], in: nil, contentWorld: .page) as? String
            ?? ""
    }

    private func navigate(to url: URL, session: PortalBrowserSession?, using browser: WKWebView) async throws {
        try Task.checkCancellation()
        if let session {
            try await session.load(url)
        } else {
            guard browser.load(URLRequest(url: url)) != nil else { throw AccountCheckInIssue.browserInitialization }
            try await Task.sleep(for: .milliseconds(100))
            try await waitForLoad(browser)
            guard browser.url == url else {
                if browser.url?.lastPathComponent == "login" { throw AccountCheckInIssue.needsLogin }
                throw AccountCheckInIssue.pageLoadFailed
            }
        }
        try await Task.sleep(for: .seconds(1))
    }

    private func waitForLoad(_ browser: WKWebView) async throws {
        try Task.checkCancellation()
        let deadline = ContinuousClock.now + .seconds(20)
        while browser.isLoading {
            guard ContinuousClock.now < deadline else { throw AccountCheckInIssue.networkTimeout }
            try await Task.sleep(for: .milliseconds(100))
        }
    }

    private func evaluate(
        _ source: String, arguments: [String: Any], using browser: WKWebView, timeout: Duration = .seconds(65)
    ) async throws -> CheckInReply {
        try Task.checkCancellation()
        do {
            guard let value = try await CheckInScriptCall().run(source, arguments: arguments, using: browser, timeout: timeout) else {
                return CheckInReply(status: "uncertain")
            }
            return try JSONDecoder().decode(CheckInReply.self, from: Data(value.utf8))
        } catch {
            try Task.checkCancellation()
            // A navigation or timeout may happen after a click or POST has reached the site.
            let issue = error as? AccountCheckInIssue ?? PortalBrowserSession.loadIssue(for: error)
            return CheckInReply(status: "uncertain", issue: issue == .pageLoadFailed ? nil : issue)
        }
    }
}

@MainActor
private final class CheckInScriptCall {
    private var continuation: CheckedContinuation<String?, Error>?

    func run(
        _ source: String, arguments: [String: Any] = [:], using browser: WKWebView, timeout: Duration
    ) async throws -> String? {
        try Task.checkCancellation()
        let timer = Task {
            do { try await Task.sleep(for: timeout) } catch { return }
            self.interrupt(browser, error: AccountCheckInIssue.networkTimeout)
        }
        defer { timer.cancel() }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                browser.callAsyncJavaScript(source, arguments: arguments, in: nil, in: .page) { [weak self] result in
                    self?.finish(result.map { $0 as? String })
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.interrupt(browser, error: CancellationError()) }
        }
    }

    private func interrupt(_ browser: WKWebView, error: Error) {
        guard continuation != nil else { return }
        browser.evaluateJavaScript("window.__iApiCheckIn?.cancel(); delete window.__iApiCheckIn;", completionHandler: nil)
        finish(.failure(error))
    }

    private func finish(_ result: Result<String?, Error>) {
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }
}

private struct CheckInReply: Decodable {
    var status: String
    var path: String?
    var balanceValue: String?
    var balanceUnit: String?
    var allowPageFallback: Bool?
    var submitted: Bool?
    var retryableLoad: Bool?
    var issue: AccountCheckInIssue?

    var result: AccountCheckInResult {
        AccountCheckInResult(
            status: AccountCheckInStatus(rawValue: status) ?? .uncertain,
            balance: balanceValue.map { SyncedBalance(value: $0, unit: balanceUnit) },
            issue: issue
        )
    }
}
