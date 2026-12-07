import AppKit
import WebKit

@MainActor
protocol PortalCheckInPerforming {
    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult
}

@MainActor
struct PortalCheckInService: PortalCheckInPerforming {
    static func bootstrap(for origin: String) -> String? {
        let url = Bundle.main.url(forResource: "PortalCheckIn", withExtension: "js")
            ?? Bundle.module.url(forResource: "PortalCheckIn", withExtension: "js")
        guard let url, let source = try? String(contentsOf: url, encoding: .utf8),
              let encodedOrigin = try? JSONEncoder().encode(origin),
              let literal = String(data: encodedOrigin, encoding: .utf8) else { return nil }
        return source + "\ninstallPortalCheckIn(\(literal));"
    }

    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult {
        let settings = try settings.validated()
        let origin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let script = Self.bootstrap(for: origin) else {
            throw AccountCheckInError.sessionUnavailable
        }
        let session = webView == nil ? CheckInBrowserSession(accountID: accountID, origin: origin, script: script) : nil
        guard let browser = webView ?? session?.webView else {
            throw AccountCheckInError.sessionUnavailable
        }
        defer { session?.close() }
        return try await withTaskCancellationHandler {
            try await run(
                websiteURL: websiteURL,
                origin: origin,
                script: script,
                settings: settings,
                githubCredentials: githubCredentials,
                session: session,
                using: browser
            )
        } onCancel: {
            Task { @MainActor in
                _ = try? await browser.evaluateJavaScript("window.__iApiCheckIn?.cancel(); delete window.__iApiCheckIn;")
                session?.close()
            }
        }
    }

    private func run(
        websiteURL: String, origin: String, script: String, settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        session: CheckInBrowserSession?, using browser: WKWebView
    ) async throws -> AccountCheckInResult {
        if let session {
            guard let url = URL(string: websiteURL) else { throw EndpointAddressError.invalidWebsiteURL }
            try await session.load(url)
            // Let the portal restore its existing session and make its first authenticated requests.
            try await Task.sleep(for: .seconds(2))
        }
        if let githubCredentials, githubCredentials.continueExistingOAuth {
            return try await performAgentRouterGitHubLogin(
                origin: origin,
                credentials: githubCredentials,
                session: session,
                continuingOAuth: true,
                using: browser
            )
        }
        guard let currentURL = browser.url,
              (try? EndpointAddress.normalizedOrigin(currentURL.absoluteString)) == origin else {
            return AccountCheckInResult(status: .needsLogin)
        }
        try Task.checkCancellation()
        _ = try await browser.evaluateJavaScript(script)
        if settings.mode != .page {
            let prefix = URL(string: websiteURL)?.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) ?? ""
            let response = try await evaluate(
                "return JSON.stringify(await window.__iApiCheckIn.background(prefix));",
                arguments: ["prefix": prefix.isEmpty ? "" : "/\(prefix)"], using: browser
            )
            if response.status == "requiresRelogin" || response.status == "needsLogin",
               let githubCredentials {
                return try await performAgentRouterGitHubLogin(
                    origin: origin,
                    credentials: githubCredentials,
                    session: session,
                    continuingOAuth: false,
                    using: browser
                )
            }
            if settings.mode == .background || response.allowPageFallback != true {
                return response.result
            }
        }
        if !settings.pagePath.isEmpty {
            guard let url = URL(string: settings.pagePath, relativeTo: URL(string: origin)),
                  (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == origin else {
                throw AccountCheckInError.invalidSettings
            }
            try await navigate(to: url.absoluteURL, session: session, using: browser)
        }
        for navigation in 0..<3 {
            let response = try await evaluate(
                "return JSON.stringify(await window.__iApiCheckIn.page(selector, allowNavigation));",
                arguments: ["selector": settings.buttonSelector, "allowNavigation": navigation < 2], using: browser
            )
            if response.result.status == .requiresRelogin || response.result.status == .needsLogin,
               let githubCredentials {
                return try await performAgentRouterGitHubLogin(
                    origin: origin,
                    credentials: githubCredentials,
                    session: session,
                    continuingOAuth: false,
                    using: browser
                )
            }
            guard response.status == "navigate", let path = response.path,
                  let url = URL(string: path),
                  (try? EndpointAddress.normalizedOrigin(path)) == origin else {
                return response.result
            }
            try await navigate(to: url, session: session, using: browser)
        }
        return AccountCheckInResult(status: .unsupported)
    }

    private func performAgentRouterGitHubLogin(
        origin: String,
        credentials: AgentRouterGitHubCredentials,
        session: CheckInBrowserSession?,
        continuingOAuth: Bool,
        using browser: WKWebView
    ) async throws -> AccountCheckInResult {
        guard let script = Self.githubLoginBootstrap(for: origin) else {
            throw AccountCheckInError.sessionUnavailable
        }
        if let session { session.allowGitHubOAuth = true }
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
        let source = "return JSON.stringify(window.__iApiAgentRouterGitHub.handleGitHubPage(username, password, totpCode));"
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

    private static func githubLoginBootstrap(for origin: String) -> String? {
        let url =
            Bundle.main.url(forResource: "AgentRouterGitHubLogin", withExtension: "js")
            ?? Bundle.module.url(forResource: "AgentRouterGitHubLogin", withExtension: "js")
        guard let url, let source = try? String(contentsOf: url, encoding: .utf8),
              let encodedOrigin = try? JSONEncoder().encode(origin),
              let literal = String(data: encodedOrigin, encoding: .utf8) else { return nil }
        return source + "\ninstallAgentRouterGitHubLogin(\(literal));"
    }

    private func navigate(to url: URL, session: CheckInBrowserSession?, using browser: WKWebView) async throws {
        try Task.checkCancellation()
        if let session {
            try await session.load(url)
        } else {
            browser.load(URLRequest(url: url))
            for _ in 0..<100 {
                try await Task.sleep(for: .milliseconds(200))
                if !browser.isLoading, browser.url == url { break }
            }
        }
        try await Task.sleep(for: .seconds(1))
    }

    private func evaluate(_ source: String, arguments: [String: Any], using browser: WKWebView) async throws -> CheckInReply {
        try Task.checkCancellation()
        do {
            guard let value = try await browser.callAsyncJavaScript(source, arguments: arguments, in: nil, contentWorld: .page) as? String else {
                return CheckInReply(status: "uncertain")
            }
            return try JSONDecoder().decode(CheckInReply.self, from: Data(value.utf8))
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            // A navigation or timeout may happen after a click or POST has already reached the site.
            return CheckInReply(status: "uncertain")
        }
    }
}

private struct CheckInReply: Decodable {
    var status: String
    var path: String?
    var balanceValue: String?
    var balanceUnit: String?
    var allowPageFallback: Bool?

    var result: AccountCheckInResult {
        AccountCheckInResult(
            status: AccountCheckInStatus(rawValue: status) ?? .uncertain,
            balance: balanceValue.map { SyncedBalance(value: $0, unit: balanceUnit) }
        )
    }
}

@MainActor
private final class CheckInBrowserSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private let origin: String
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?
    var allowGitHubOAuth = false

    init(accountID: UUID, origin: String, script: String) {
        self.origin = origin
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = WKWebsiteDataStore(forIdentifier: accountID)
        configuration.userContentController.addUserScript(WKUserScript(
            source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true
        ))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 760), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func load(_ url: URL) async throws {
        try Task.checkCancellation()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.continuation = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(25)) } catch { return }
                    self?.finish(.failure(AccountCheckInError.sessionUnavailable))
                    self?.webView.stopLoading()
                }
                webView.load(URLRequest(url: url))
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.close() }
        }
    }

    func close() {
        finish(.failure(CancellationError()))
        webView.stopLoading()
    }

    private func finish(_ result: Result<Void, Error>) {
        timeout?.cancel()
        timeout = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(.success(())) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(AccountCheckInError.sessionUnavailable))
    }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(AccountCheckInError.sessionUnavailable))
    }
    func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else {
            finish(.failure(AccountCheckInError.sessionUnavailable))
            return .cancel
        }
        let destinationOrigin = try? EndpointAddress.normalizedOrigin(url.absoluteString)
        let isSiteOrigin = destinationOrigin == origin
        let isGitHubOAuth = allowGitHubOAuth && destinationOrigin == "https://github.com"
        guard isSiteOrigin || isGitHubOAuth else {
            finish(.failure(AccountCheckInError.sessionUnavailable))
            return .cancel
        }
        return .allow
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        guard navigationAction.targetFrame == nil else { return nil }
        webView.load(navigationAction.request)
        return nil
    }
}
