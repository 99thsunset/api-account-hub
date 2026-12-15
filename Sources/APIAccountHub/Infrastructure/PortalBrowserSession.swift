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
        WKWebsiteDataStore.remove(forIdentifier: accountID) { error in
            completion(error?.localizedDescription)
        }
    }
}

@MainActor
final class PortalBrowserSession: NSObject, WKNavigationDelegate, WKUIDelegate {
    let webView: WKWebView
    private let origin: String
    private var continuation: CheckedContinuation<Void, Error>?
    private var timeout: Task<Void, Never>?
    var allowGitHubOAuth = false

    init(accountID: UUID?, origin: String, script: String) {
        self.origin = origin
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = accountID.map { WKWebsiteDataStore(forIdentifier: $0) } ?? .nonPersistent()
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

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish(.success(()))
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finish(.failure(AccountCheckInError.sessionUnavailable))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finish(.failure(AccountCheckInError.sessionUnavailable))
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction
    ) async -> WKNavigationActionPolicy {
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
