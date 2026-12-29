import AppKit
import Foundation
import WebKit

@MainActor
protocol PortalSessionRemoving {
    func remove(accountID: UUID, completion: @escaping (String?) -> Void)
}

@MainActor
struct WebKitPortalSessionRemover: PortalSessionRemoving {
    func remove(accountID: UUID, completion: @escaping (String?) -> Void) {
        PortalBrowserSession.releaseDataStore(for: accountID)
        WKWebsiteDataStore.remove(forIdentifier: accountID) { error in
            completion(error?.localizedDescription)
        }
    }
}

@MainActor
final class PortalBrowserSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    // A store outlives individual views so that session cookies survive between
    // the login window, background checks and a replacement view on retry.
    private static var accountStores: [UUID: WKWebsiteDataStore] = [:]

    static func dataStore(for accountID: UUID) -> WKWebsiteDataStore {
        if let store = accountStores[accountID] { return store }
        let store = WKWebsiteDataStore(forIdentifier: accountID)
        accountStores[accountID] = store
        return store
    }

    fileprivate static func releaseDataStore(for accountID: UUID) {
        accountStores[accountID] = nil
    }

    let webView: WKWebView
    private let origin: String
    private var activeNavigation: WKNavigation?
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?
    private var isClosed = false
    var allowGitHubOAuth = false

    init(accountID: UUID?, origin: String, script: String) {
        self.origin = origin
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = accountID.map { Self.dataStore(for: $0) } ?? .nonPersistent()
        configuration.userContentController.addUserScript(WKUserScript(
            source: script,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 1024, height: 760), configuration: configuration)
        super.init()
        webView.navigationDelegate = self
        webView.uiDelegate = self
    }

    func load(_ url: URL) async throws {
        try Task.checkCancellation()
        guard !isClosed, continuation == nil else { throw AccountCheckInIssue.browserInitialization }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                guard let navigation = webView.load(URLRequest(url: url)) else {
                    continuation.resume(throwing: AccountCheckInIssue.browserInitialization)
                    return
                }
                activeNavigation = navigation
                self.continuation = continuation
                timeout = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(25)) } catch { return }
                    guard let self, activeNavigation === navigation else { return }
                    finish(.failure(AccountCheckInIssue.networkTimeout))
                    webView.stopLoading()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.close() }
        }
        try Task.checkCancellation()
    }

    func close() {
        guard !isClosed else { return }
        isClosed = true
        finish(.failure(CancellationError()))
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.stopLoading()
        webView.configuration.userContentController.removeAllUserScripts()
    }

    private func finish(_ result: Result<Void, Error>) {
        activeNavigation = nil
        timeout?.cancel()
        timeout = nil
        let pending = continuation
        continuation = nil
        pending?.resume(with: result)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === activeNavigation else { return }
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        guard let navigation, navigation === activeNavigation else { return }
        finish(.failure(Self.loadIssue(for: error)))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        finish(.failure(AccountCheckInIssue.browserTerminated))
    }

    static func loadIssue(for error: Error) -> AccountCheckInIssue {
        if let error = error as? WKError, error.code == .webContentProcessTerminated { return .browserTerminated }
        guard let error = error as? URLError else { return .pageLoadFailed }
        switch error.code {
        case .timedOut: return .networkTimeout
        case .cannotConnectToHost, .cannotFindHost, .networkConnectionLost, .dnsLookupFailed, .notConnectedToInternet:
            return .networkFailure
        case .userAuthenticationRequired: return .needsLogin
        default: return .pageLoadFailed
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard navigationResponse.isForMainFrame, activeNavigation != nil,
              let response = navigationResponse.response as? HTTPURLResponse else { return .allow }
        let issue: AccountCheckInIssue
        switch response.statusCode {
        case 401: issue = .needsLogin
        case 408, 504: issue = .networkTimeout
        case 502, 503: issue = .networkFailure
        case 400...599: issue = .pageLoadFailed
        default: return .allow
        }
        finish(.failure(issue))
        return .cancel
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
        guard let url = navigationAction.request.url else { return .cancel }
        let destinationOrigin = try? EndpointAddress.normalizedOrigin(url.absoluteString)
        let isSiteOrigin = destinationOrigin == origin
        let isGitHubOAuth = allowGitHubOAuth && destinationOrigin == "https://github.com"
        // Denying a third-party iframe must not complete the main frame's load.
        guard isSiteOrigin || isGitHubOAuth else { return .cancel }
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
