import SwiftUI
import WebKit

struct PortalLoginSheet: View {
    let provider: RelayProvider
    let account: ProviderAccount
    let canFillCredentials: Bool
    let onFill: (WKWebView) async throws -> String
    let onAutoFill: (WKWebView) async throws -> String?
    let onSync: (WKWebView, [CapturedPortalResponse]) async throws -> PortalSyncReport
    let onCheckIn: (WKWebView) async throws -> AccountCheckInResult
    let onSaveSyncSettings: (PortalSyncSettings) throws -> Void

    @Environment(\.dismiss) private var dismiss
    @StateObject private var browser: PortalBrowserModel
    @State private var isFilling = false
    @State private var isSyncing = false
    @State private var isCheckingIn = false
    @State private var showsSyncSettings = false
    @State private var syncSettings: PortalSyncSettings
    @State private var statusMessage: String?
    @State private var statusError: String?
    @State private var syncWarnings: [String] = []
    @State private var syncDiagnosis: PortalSyncDiagnosis?

    init(
        provider: RelayProvider,
        account: ProviderAccount,
        canFillCredentials: Bool,
        onFill: @escaping (WKWebView) async throws -> String,
        onAutoFill: @escaping (WKWebView) async throws -> String?,
        onSync: @escaping (WKWebView, [CapturedPortalResponse]) async throws -> PortalSyncReport,
        onCheckIn: @escaping (WKWebView) async throws -> AccountCheckInResult,
        onSaveSyncSettings: @escaping (PortalSyncSettings) throws -> Void
    ) {
        self.provider = provider
        self.account = account
        self.canFillCredentials = canFillCredentials
        self.onFill = onFill
        self.onAutoFill = onAutoFill
        self.onSync = onSync
        self.onCheckIn = onCheckIn
        self.onSaveSyncSettings = onSaveSyncSettings
        _browser = StateObject(wrappedValue: PortalBrowserModel(
            accountID: account.id,
            websiteURL: provider.websiteURL
        ))
        _syncSettings = State(initialValue: provider.syncSettings ?? PortalSyncSettings())
    }

    var body: some View {
        VStack(spacing: 0) {
            browserToolbar

            if websiteUsesHTTP {
                Label("此官网使用 HTTP，登录账号和密码可能被同一网络中的其他人读取。", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(HubTheme.surface)
            }

            PortalWebView(browser: browser)
                .background(Color(nsColor: .textBackgroundColor))

            if let statusMessage {
                Label(statusMessage, systemImage: "checkmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.green)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(HubTheme.surface)
            }

            if let syncDiagnosis {
                VStack(alignment: .leading, spacing: 3) {
                    Text("接口特征：\(syncDiagnosis.interfaceProfile)")
                    Text(syncDiagnosis.capabilities.isEmpty
                        ? "尚未同步 API Key、余额或站点模型目录。"
                        : "已读取：\(syncDiagnosis.capabilities.joined(separator: "、"))。签到能力会在签到操作时单独检测。")
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .background(HubTheme.surface)
            }

            if !syncWarnings.isEmpty {
                Label(syncWarnings.joined(separator: "；"), systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(HubTheme.surface)
            }

            if let statusError = browser.loadIssue?.errorDescription ?? statusError {
                Label(statusError, systemImage: "exclamationmark.circle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(HubTheme.surface)
            }
        }
        .tint(HubTheme.accent)
        .frame(minWidth: 620, idealWidth: 900, minHeight: 480, idealHeight: 680)
        .sheet(isPresented: $showsSyncSettings) {
            PortalSyncSettingsSheet(provider: providerWithSyncSettings) { settings in
                try onSaveSyncSettings(settings)
                syncSettings = settings
                statusMessage = "同步设置已保存，可以开始同步数据。"
                statusError = nil
            }
        }
        .task {
            browser.open(provider.websiteURL)
        }
        .onChange(of: browser.completedNavigationCount) { _, _ in
            automaticallyFillCredentials()
        }
    }

    private var browserToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                navigationButtons
                accountLocation
                loginActions
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(spacing: 8) {
                HStack(spacing: 10) {
                    navigationButtons
                    accountLocation
                }

                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    loginActions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(HubButtonStyle())
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(HubTheme.surface)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(HubTheme.separator.opacity(0.7))
                .frame(height: 1)
        }
        .overlay(alignment: .top) {
            if !browser.isReady, !browser.isLoading, browser.loadIssue == nil {
                Text(canFillCredentials
                    ? (account.autoLoginEnabled ? "登录页会尝试填入凭据；受支持站点在手动完成协议和验证后可自动登录。" : "登录页面加载后会自动填入已保存的账号密码，不会自动提交。")
                    : "请先在账号资料中保存登录账号和密码。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.top, 48)
                    .allowsHitTesting(false)
            }
        }
    }

    private var navigationButtons: some View {
        HStack(spacing: 4) {
            Button {
                browser.webView?.goBack()
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!(browser.webView?.canGoBack ?? false))
            .help("后退")
            .accessibilityLabel("后退")

            Button {
                browser.webView?.goForward()
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!(browser.webView?.canGoForward ?? false))
            .help("前进")
            .accessibilityLabel("前进")

            Button {
                if browser.webView?.url == nil { browser.open(provider.websiteURL) }
                else { browser.webView?.reload() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .help("重新载入")
            .accessibilityLabel("重新载入")
        }
        .buttonStyle(HubButtonStyle(iconOnly: true))
    }

    private var accountLocation: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(account.name)
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
                .lineLimit(1)
            Text(browserLocationLabel)
                .modifier(HubTheme.scaledFont(size: 10, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var browserLocationLabel: String {
        guard let currentURL = browser.currentURL,
              let components = URLComponents(string: currentURL),
              let scheme = components.scheme,
              let host = components.host else {
            return provider.websiteURL ?? ""
        }

        let port = components.port.map { ":\($0)" } ?? ""
        return "\(scheme)://\(host)\(port)"
    }

    private var websiteUsesHTTP: Bool {
        provider.websiteURL?.lowercased().hasPrefix("http://") ?? false
    }

    private var loginActions: some View {
        HStack(spacing: 8) {
            Button(action: fillCredentials) {
                if isFilling {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("填入登录信息", systemImage: "person.text.rectangle")
                }
            }
            .disabled(isFilling || isSyncing || isCheckingIn || !browser.isReady || !canFillCredentials)
            .help(canFillCredentials ? "登录页会自动尝试填入，也可手动重试；不会自动提交" : "先在账号资料中保存登录账号和密码")

            Button(action: synchronize) {
                if isSyncing {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Label("同步数据", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(HubButtonStyle(primary: true))
            .disabled(isSyncing || isFilling || isCheckingIn || !browser.isReady)
            .help(syncButtonHelp)

            Button(action: checkIn) {
                Label(isCheckingIn ? "签到中" : "签到", systemImage: isCheckingIn ? "clock" : "calendar.badge.checkmark")
            }
            .disabled(isCheckingIn || isSyncing || isFilling || !browser.isReady)
            .help("使用当前账号的网页登录会话执行签到")

            Button {
                showsSyncSettings = true
            } label: {
                Image(systemName: "slider.horizontal.3")
            }
            .buttonStyle(HubButtonStyle(iconOnly: true))
            .disabled(isSyncing || isFilling || isCheckingIn)
            .help("同步设置，可选")
            .accessibilityLabel("同步设置，可选")

            Button("完成") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .disabled(isSyncing || isFilling || isCheckingIn)
        }
    }

    private func fillCredentials() {
        guard let webView = browser.webView else { return }
        isFilling = true
        statusMessage = nil
        statusError = nil
        syncWarnings = []
        syncDiagnosis = nil

        Task { @MainActor in
            defer { isFilling = false }
            do {
                statusMessage = try await onFill(webView)
            } catch {
                statusError = error.localizedDescription
            }
        }
    }

    private func automaticallyFillCredentials() {
        guard canFillCredentials,
              !isFilling, !isSyncing, !isCheckingIn,
              let webView = browser.webView else { return }
        isFilling = true
        statusMessage = nil
        statusError = nil
        syncWarnings = []
        syncDiagnosis = nil

        Task { @MainActor in
            defer { isFilling = false }
            do {
                statusMessage = try await onAutoFill(webView)
            } catch AccountStoreError.wrongWebsiteOrigin {
                return
            } catch {
                statusError = error.localizedDescription
            }
        }
    }

    private func synchronize() {
        guard let webView = browser.webView else { return }
        isSyncing = true
        statusMessage = nil
        statusError = nil
        syncWarnings = []
        syncDiagnosis = nil

        Task { @MainActor in
            defer { isSyncing = false }
            do {
                let report = try await onSync(webView, browser.capturedResponses)
                browser.clearCapturedResponses()
                statusMessage = report.message
                syncWarnings = report.warnings
                syncDiagnosis = report.diagnosis
            } catch {
                statusError = error.localizedDescription
            }
        }
    }

    private func checkIn() {
        guard let webView = browser.webView else { return }
        isCheckingIn = true
        statusMessage = nil
        statusError = nil
        syncWarnings = []
        Task { @MainActor in
            defer { isCheckingIn = false }
            do {
                let result = try await onCheckIn(webView)
                if result.status.isSuccessful {
                    statusMessage = result.status.title
                } else {
                    statusError = "\(result.status.title(for: result.issue))。\(result.status.guidance(for: result.issue))"
                }
            } catch {
                statusError = error.localizedDescription
            }
        }
    }

    private var providerWithSyncSettings: RelayProvider {
        var updatedProvider = provider
        updatedProvider.syncSettings = syncSettings
        return updatedProvider
    }

    private var syncButtonHelp: String {
        guard browser.isReady else {
            return "等待官网页面加载完成后同步"
        }
        return syncSettings.hasConfiguredEndpoints
            ? "读取已配置接口和当前管理页已加载的数据"
            : "读取当前页面已加载的数据，必要时探测常见接口"
    }
}

@MainActor
private final class PortalBrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    @Published private(set) var currentURL: String?
    @Published private(set) var isLoading = false
    @Published private(set) var isReady = false
    @Published private(set) var loadIssue: AccountCheckInIssue?
    @Published private(set) var completedNavigationCount = 0

    let webView: WKWebView?
    private let websiteOrigin: String?
    private(set) var capturedResponses: [CapturedPortalResponse] = []
    private var capturedResponseBytes = 0

    init(accountID: UUID, websiteURL: String?) {
        websiteOrigin = websiteURL.flatMap { try? EndpointAddress.normalizedOrigin($0) }
        let messageHandler = PortalCaptureMessageHandler()

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = PortalBrowserSession.dataStore(for: accountID)
        if let websiteOrigin, let script = PortalCheckInService.bootstrap(for: websiteOrigin) {
            configuration.userContentController.addUserScript(WKUserScript(
                source: script, injectionTime: .atDocumentStart, forMainFrameOnly: true
            ))
        }
        configuration.userContentController.add(messageHandler, name: "portalSyncCapture")
        if let websiteOrigin {
            configuration.userContentController.addUserScript(WKUserScript(
                source: Self.captureScript(for: websiteOrigin),
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        }
        webView = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        messageHandler.browser = self
        webView?.navigationDelegate = self
        webView?.uiDelegate = self
    }

    func clearCapturedResponses() {
        capturedResponses.removeAll(keepingCapacity: false)
        capturedResponseBytes = 0
    }

    fileprivate func receiveCapturedResponse(_ message: WKScriptMessage) {
        guard message.name == "portalSyncCapture",
              message.frameInfo.isMainFrame,
              let websiteOrigin,
              let body = message.body as? [String: Any],
              let rawURL = body["url"] as? String,
              let url = URL(string: rawURL),
              (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == websiteOrigin,
              let status = body["status"] as? Int,
              let responseBody = body["body"] as? String,
              responseBody.utf8.count <= 2_000_000,
              !PortalSyncPathClassifier.categories(for: url.path, body: responseBody).isEmpty else {
            return
        }

        let capture = CapturedPortalResponse(
            url: url.absoluteString,
            status: status,
            body: responseBody
        )
        capturedResponses.append(capture)
        capturedResponseBytes += responseBody.utf8.count

        while capturedResponses.count > 32 || capturedResponseBytes > 8_000_000 {
            capturedResponseBytes -= capturedResponses.removeFirst().body.utf8.count
        }
    }

    private static func captureScript(for websiteOrigin: String) -> String {
        let originLiteral = (try? JSONEncoder().encode(websiteOrigin))
            .flatMap { String(data: $0, encoding: .utf8) } ?? "\"\""

        return """
        (() => {
            const expectedOrigin = \(originLiteral);
            const excludedPath = /(?:login|sign.?in|auth|session|oauth|password|captcha|refresh)/i;
            const keyWords = new Set([
                'token', 'tokens', 'key', 'keys', 'apikey', 'apikeys', 'credential', 'credentials', 'secret'
            ]);
            const balanceWords = new Set([
                'balance', 'quota', 'credit', 'credits', 'billing', 'wallet', 'self'
            ]);
            const accountWords = new Set(['user', 'users', 'account', 'accounts']);
            const accountDetailWords = new Set(['info', 'detail', 'profile', 'current']);
            const modelWords = new Set(['model', 'models']);
            const balanceFieldNames = new Set([
                'balance', 'available_balance', 'remain_balance', 'remaining_balance',
                'current_balance', 'account_balance', 'user_balance', 'remain_quota',
                'remaining_quota', 'available_quota', 'quota', 'available_credits',
                'remaining_credits', 'credit_balance', 'credits', 'credit', 'money'
            ].map((name) => name.toLowerCase().replace(/[^a-z0-9]/g, '')));
            const safeQueryNames = new Set(['p', 'page', 'size', 'limit', 'offset']);
            const isCurrentUserAuthProfile = (pathname) => new RegExp('(?:^|/)auth/me/?$', 'i').test(pathname)
                && !/(login|sign.?in|session|oauth|password|captcha|refresh)/i.test(pathname);

            const matchesRelevantPath = (pathname) => {
                const pathWords = pathname.toLowerCase()
                    .split('/')
                    .flatMap((part) => part.split(/[._-]+/));
                const hasWord = (words) => pathWords.some((word) => words.has(word));
                const hasAccountDetail = hasWord(accountWords) && hasWord(accountDetailWords);
                return hasWord(keyWords) || hasWord(balanceWords) || hasAccountDetail || hasWord(modelWords);
            };

            const hasBalanceValue = (value, depth = 0) => {
                if (depth >= 10 || value === null || typeof value !== 'object') return false;
                if (Array.isArray(value)) {
                    return value.some((nested) => hasBalanceValue(nested, depth + 1));
                }
                return Object.entries(value).some(([name, nested]) => {
                    const normalizedName = name.toLowerCase().replace(/[^a-z0-9]/g, '');
                    const isScalar = typeof nested === 'number' && Number.isFinite(nested)
                        || typeof nested === 'string' && nested.trim().length > 0;
                    const hasAmount = nested !== null && typeof nested === 'object'
                        && Object.entries(nested).some(([amountName, amount]) => {
                            const normalizedAmountName = amountName.toLowerCase().replace(/[^a-z0-9]/g, '');
                            const isAmountField = normalizedAmountName === 'amount' || normalizedAmountName === 'value';
                            return isAmountField && (
                                typeof amount === 'number' && Number.isFinite(amount)
                                    || typeof amount === 'string' && amount.trim().length > 0
                            );
                        });
                    return (balanceFieldNames.has(normalizedName) && (isScalar || hasAmount))
                        || hasBalanceValue(nested, depth + 1);
                });
            };

            const safeURL = (rawURL, method = 'GET') => {
                try {
                    const url = new URL(rawURL, location.href);
                    const isProfileRead = String(method).toUpperCase() === 'GET'
                        && isCurrentUserAuthProfile(url.pathname);
                    if (url.origin !== expectedOrigin
                        || (excludedPath.test(url.pathname) && !isProfileRead)) return null;
                    const isAPIRoute = url.pathname.split('/').some((segment) => {
                        return segment.toLowerCase() === 'api' || /^v[0-9]+$/i.test(segment);
                    });
                    if (!matchesRelevantPath(url.pathname) && !isAPIRoute) {
                        return null;
                    }
                    const result = new URL(url.pathname, expectedOrigin);
                    for (const [name, value] of url.searchParams) {
                        if (safeQueryNames.has(name.toLowerCase())) result.searchParams.set(name, value);
                    }
                    return result.href;
                } catch (_) {
                    return null;
                }
            };

            const sendCapture = (url, status, body) => {
                if (typeof body !== 'string' || new TextEncoder().encode(body).byteLength > 2000000) return;
                if (!matchesRelevantPath(new URL(url, expectedOrigin).pathname)) {
                    try {
                        if (!hasBalanceValue(JSON.parse(body))) return;
                    } catch (_) {
                        return;
                    }
                }
                try {
                    window.webkit.messageHandlers.portalSyncCapture.postMessage({
                        url, status, body
                    });
                } catch (_) {}
            };

            const readBoundedText = async (response) => {
                const reader = response.body?.getReader();
                if (!reader) return '';
                const chunks = [];
                let total = 0;
                try {
                    while (true) {
                        const { done, value } = await reader.read();
                        if (done) break;
                        total += value.byteLength;
                        if (total > 2000000) {
                            await reader.cancel();
                            return null;
                        }
                        chunks.push(value);
                    }
                } finally {
                    reader.releaseLock();
                }
                const bytes = new Uint8Array(total);
                let offset = 0;
                for (const chunk of chunks) {
                    bytes.set(chunk, offset);
                    offset += chunk.byteLength;
                }
                return new TextDecoder('utf-8').decode(bytes);
            };

            const originalFetch = window.fetch;
            if (typeof originalFetch === 'function') {
                window.fetch = function(input, init) {
                    const requestURL = typeof input === 'string' || input instanceof URL
                        ? String(input)
                        : input?.url;
                    const method = String(init?.method || input?.method || 'GET').toUpperCase();
                    const url = safeURL(requestURL || '', method);
                    const promise = originalFetch.apply(this, arguments);
                    if (url && !window.__apiAccountHubSyncRequest) {
                        promise.then((response) => {
                            if (!/json/i.test(response.headers.get('Content-Type') || '')) return;
                            void readBoundedText(response.clone()).then((body) => {
                                if (body !== null) sendCapture(url, response.status, body);
                            }).catch(() => {});
                        }).catch(() => {});
                    }
                    return promise;
                };
            }

            const originalOpen = XMLHttpRequest.prototype.open;
            const originalSend = XMLHttpRequest.prototype.send;
            XMLHttpRequest.prototype.open = function(method, url) {
                this.__portalSyncCapture = {
                    url: safeURL(String(url), String(method || 'GET').toUpperCase())
                };
                return originalOpen.apply(this, arguments);
            };
            XMLHttpRequest.prototype.send = function() {
                const capture = window.__apiAccountHubSyncRequest
                    ? null
                    : this.__portalSyncCapture;
                if (capture?.url) {
                    this.addEventListener('load', () => {
                        try {
                            if (!/json/i.test(this.getResponseHeader('Content-Type') || '')) return;
                            const responseBody = this.responseType === 'json'
                                ? JSON.stringify(this.response)
                                : this.responseText;
                            sendCapture(capture.url, this.status, responseBody);
                        } catch (_) {}
                    }, { once: true });
                }
                return originalSend.apply(this, arguments);
            };
        })();
        """
    }

    func open(_ websiteURL: String?) {
        guard let websiteURL,
              let url = URL(string: websiteURL),
              webView?.url == nil else { return }
        webView?.load(URLRequest(url: url))
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        loadIssue = nil
        isLoading = true
        isReady = false
        currentURL = webView.url?.absoluteString
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        loadIssue = nil
        isLoading = false
        isReady = true
        currentURL = webView.url?.absoluteString
        completedNavigationCount += 1
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if (error as? URLError)?.code == .cancelled, webView.isLoading { return }
        isLoading = false
        isReady = false
        loadIssue = PortalBrowserSession.loadIssue(for: error)
        currentURL = webView.url?.absoluteString
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        self.webView(webView, didFail: navigation, withError: error)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isLoading = false
        isReady = false
        loadIssue = .browserTerminated
    }

    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

@MainActor
private final class PortalCaptureMessageHandler: NSObject, WKScriptMessageHandler {
    weak var browser: PortalBrowserModel?

    func userContentController(
        _ userContentController: WKUserContentController,
        didReceive message: WKScriptMessage
    ) {
        browser?.receiveCapturedResponse(message)
    }
}

private struct PortalWebView: NSViewRepresentable {
    @ObservedObject var browser: PortalBrowserModel

    func makeNSView(context: Context) -> WKWebView {
        browser.webView ?? WKWebView()
    }

    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
