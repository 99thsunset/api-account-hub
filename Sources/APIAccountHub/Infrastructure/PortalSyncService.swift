import Foundation
import CoreFoundation
import WebKit

struct CapturedPortalResponse: Sendable {
    var url: String
    var status: Int
    var body: String
}

enum PortalSyncPathClassifier {
    private static let keyWords: Set<String> = [
        "token", "tokens", "key", "keys", "apikey", "apikeys", "credential", "credentials", "secret"
    ]
    private static let balanceWords: Set<String> = [
        "balance", "quota", "credit", "credits", "billing", "wallet", "self"
    ]
    private static let accountWords: Set<String> = ["user", "users", "account", "accounts"]
    private static let accountDetailWords: Set<String> = ["info", "detail", "profile", "current"]
    private static let modelWords: Set<String> = ["model", "models"]
    static let balanceFieldNames = [
        "balance", "available_balance", "remain_balance", "remaining_balance",
        "current_balance", "account_balance", "user_balance", "remain_quota",
        "remaining_quota", "available_quota", "quota", "available_credits",
        "remaining_credits", "credit_balance", "credits", "credit", "money"
    ]

    static func categories(for path: String, body: String? = nil) -> [String] {
        let lowercasedPath = path.lowercased()
        let isCurrentUserAuthProfile = lowercasedPath.range(
            of: #"(?:^|/)auth/me/?$"#,
            options: .regularExpression
        ) != nil
        let hasBalanceValue = body.map { containsBalanceValue(in: $0) } == true
        let isSensitiveAuthenticationFlow = lowercasedPath.range(
            of: #"(?:login|sign.?in|session|oauth|password|captcha|refresh)"#,
            options: .regularExpression
        ) != nil
        let isAuthenticationPath = lowercasedPath.range(
            of: #"(?:login|sign.?in|auth|session|oauth|password|captcha|refresh)"#,
            options: .regularExpression
        ) != nil
        guard !isSensitiveAuthenticationFlow,
              !isAuthenticationPath || (isCurrentUserAuthProfile && hasBalanceValue) else {
            return []
        }

        let pathWords = Set(lowercasedPath
            .components(separatedBy: CharacterSet(charactersIn: "/._-"))
            .filter { !$0.isEmpty })
        var categories: [String] = []
        let isKeyPath = !pathWords.isDisjoint(with: keyWords)
        let isModelPath = !pathWords.isDisjoint(with: modelWords)
        if isKeyPath {
            categories.append("keys")
        }
        let isAccountDetail = !pathWords.isDisjoint(with: accountWords)
            && !pathWords.isDisjoint(with: accountDetailWords)
        let hasBalancePath = !pathWords.isDisjoint(with: balanceWords) || isAccountDetail
        let hasBalancePayload = hasBalancePath || hasBalanceValue
        if !isKeyPath, !isModelPath, hasBalancePayload {
            categories.append("balance")
        }
        if isModelPath {
            categories.append("models")
        }
        return categories
    }

    private static func containsBalanceValue(in body: String) -> Bool {
        guard let data = body.data(using: .utf8),
              let response = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
            return false
        }
        return PortalSyncService.automaticBalance(response) != nil
    }
}

@MainActor
enum PortalSyncService {
    static func fetchBalance(
        using webView: WKWebView,
        websiteURL: String,
        settings: PortalSyncSettings
    ) async throws -> SyncedBalance {
        let websiteOrigin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let currentURL = webView.url?.absoluteString,
              (try? EndpointAddress.normalizedOrigin(currentURL)) == websiteOrigin else {
            throw PortalSyncError.requestFailed("请先在账号的网页登录窗口完成登录，然后重试余额探测。")
        }

        var responses = try await request(
            statusEndpoints(websiteURL: websiteURL),
            websiteOrigin: websiteOrigin,
            using: webView
        )
        let configuredEndpoint = settings.balanceEndpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        if !configuredEndpoint.isEmpty {
            var endpoints = ["balance": configuredEndpoint]
            endpoints.merge(statusEndpoints(websiteURL: websiteURL)) { current, _ in current }
            let configuredResponses = try await request(endpoints, websiteOrigin: websiteOrigin, using: webView)
            responses.merge(configuredResponses) { _, configured in configured }
            let configured = configuredPayload(
                from: configuredResponses,
                endpoints: ["balance": configuredEndpoint],
                settings: settings
            )
            if let balance = configured.balance { return balance }
        }

        var discovered = try await discoverEndpoints(websiteOrigin: websiteOrigin, using: webView)
        discovered.balance = discovered.balance.filter(isReadOnlyBalanceEndpoint)
        var endpoints = automaticEndpoints(
            websiteURL: websiteURL,
            discovered: discovered,
            categories: ["balance"]
        )
        endpoints.merge(automaticEndpoints(
            websiteURL: websiteURL,
            discovered: DiscoveredPortalEndpoints(keys: [], balance: [], models: [], managementPages: []),
            categories: ["balance"]
        )) { current, _ in current }
        let automaticResponses = try await request(endpoints, websiteOrigin: websiteOrigin, using: webView)
        responses.merge(automaticResponses) { _, current in current }
        let payload = automaticPayload(from: responses, discoveredManagementPages: [])
        guard let balance = payload.balance else {
            let failure = payload.failures.first(where: { $0.hasPrefix("余额") }) ?? "没有找到可识别的余额接口。"
            throw PortalSyncError.allEndpointsFailed([failure], nil)
        }
        return balance
    }

    nonisolated static func isReadOnlyBalanceEndpoint(_ endpoint: String) -> Bool {
        guard let url = URL(string: endpoint),
              url.path.range(of: #"(?:key|token|model|credential|secret|login|logout|sign.?in|session|oauth|password|captcha|refresh|delete|remove|reset|redeem|claim|check.?in|transfer|withdraw|recharge|update|edit|create)"#,
                             options: [.regularExpression, .caseInsensitive]) == nil else { return false }
        return PortalSyncPathClassifier.categories(for: url.path).contains("balance")
            || url.path.range(of: #"(?:^|/)auth/me/?$"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    static func fetch(
        using webView: WKWebView,
        websiteURL: String,
        settings: PortalSyncSettings,
        capturedResponses: [CapturedPortalResponse] = []
    ) async throws -> PortalSyncPayload {
        let websiteOrigin = try EndpointAddress.normalizedOrigin(websiteURL)
        let endpoints = configuredEndpoints(settings)
        var payload = PortalSyncPayload()
        var observedPaths = capturedPaths(capturedResponses, websiteOrigin: websiteOrigin)

        if !endpoints.isEmpty {
            var requestEndpoints = endpoints
            if endpoints["balance"] != nil {
                requestEndpoints.merge(statusEndpoints(websiteURL: websiteURL)) { current, _ in current }
            }
            let configuredResponses = try await request(
                requestEndpoints,
                websiteOrigin: websiteOrigin,
                using: webView
            )
            payload = configuredPayload(
                from: configuredResponses,
                endpoints: endpoints,
                settings: settings
            )
            observedPaths.append(contentsOf: successfulPaths(
                configuredResponses,
                endpoints: endpoints,
                websiteOrigin: websiteOrigin
            ))
        }

        var captured = capturedEndpointResponses(
            capturedResponses,
            websiteOrigin: websiteOrigin
        )
        if payload.balance == nil {
            var refreshEndpoints = statusEndpoints(websiteURL: websiteURL)
            var refreshedPaths = Set<String>()
            for name in captured.keys.filter({ $0.hasPrefix("balance.") }).sorted(by: >) {
                if let path = captured[name]?.path, refreshedPaths.insert(path).inserted {
                    refreshEndpoints[name] = path
                }
                captured[name] = nil
            }
            let refreshed = try await request(refreshEndpoints, websiteOrigin: websiteOrigin, using: webView)
            captured.merge(refreshed) { _, current in current }
        }
        let capturedPayload = automaticPayload(
            from: captured,
            discoveredManagementPages: []
        )
        if payload.keys == nil {
            payload.keys = capturedPayload.keys
        }
        if payload.balance == nil {
            payload.balance = capturedPayload.balance
        }
        if payload.models == nil {
            payload.models = capturedPayload.models
        }

        payload.failures.removeAll { failure in
            (payload.keys != nil && failure.hasPrefix("API Key"))
                || (payload.balance != nil && failure.hasPrefix("余额"))
                || (payload.models != nil && failure.hasPrefix("模型"))
        }

        let missingCategories = unresolvedCategories(in: payload)
        guard !missingCategories.isEmpty else {
            payload.diagnosis = diagnosis(paths: observedPaths, payload: payload)
            return payload
        }

        let discoveredEndpoints = try await discoverEndpoints(
            websiteOrigin: websiteOrigin,
            using: webView
        )
        let fallbackEndpoints = automaticEndpoints(
            websiteURL: websiteURL,
            discovered: discoveredEndpoints,
            categories: missingCategories
        )
        let fallbackResponses = try await request(
            fallbackEndpoints,
            websiteOrigin: websiteOrigin,
            using: webView
        )
        observedPaths.append(contentsOf: successfulPaths(
            fallbackResponses,
            endpoints: fallbackEndpoints,
            websiteOrigin: websiteOrigin
        ))
        var automaticResponses = captured
        automaticResponses.merge(fallbackResponses) { _, fallback in fallback }
        let automatic = automaticPayload(
            from: automaticResponses,
            discoveredManagementPages: discoveredEndpoints.managementPages
        )

        if payload.keys == nil { payload.keys = automatic.keys }
        if payload.balance == nil { payload.balance = automatic.balance }
        if payload.models == nil { payload.models = automatic.models }
        payload.failures.removeAll { failure in
            (payload.keys != nil && failure.hasPrefix("API Key"))
                || (payload.balance != nil && failure.hasPrefix("余额"))
                || (payload.models != nil && failure.hasPrefix("模型"))
        }
        payload.failures.append(contentsOf: automatic.failures.filter { failure in
            (payload.keys == nil && failure.hasPrefix("API Key"))
                || (payload.balance == nil && failure.hasPrefix("余额"))
                || (payload.models == nil && failure.hasPrefix("模型"))
        })
        payload.diagnosis = diagnosis(paths: observedPaths, payload: payload)
        return payload
    }

    private static func capturedPaths(
        _ captures: [CapturedPortalResponse],
        websiteOrigin: String
    ) -> [String] {
        captures.compactMap { capture in
            guard (200..<300).contains(capture.status),
                  let url = URL(string: capture.url),
                  (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == websiteOrigin else {
                return nil
            }
            return url.path.lowercased()
        }
    }

    private static func successfulPaths(
        _ responses: [String: BrowserResponse],
        endpoints: [String: String],
        websiteOrigin: String
    ) -> [String] {
        guard let websiteBase = URL(string: websiteOrigin) else { return [] }
        return endpoints.compactMap { name, endpoint in
            guard let response = responses[name],
                  let status = response.status,
                  (200..<300).contains(status),
                  let url = URL(string: endpoint, relativeTo: websiteBase),
                  (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == websiteOrigin else {
                return nil
            }
            return url.path.lowercased()
        }
    }

    static func diagnosis(paths: [String], payload: PortalSyncPayload) -> PortalSyncDiagnosis {
        let normalizedPaths = Set(paths)
        let hasNewAPI = normalizedPaths.contains { path in
            path.contains("/api/token") || path.contains("/api/user/self") || path.contains("/api/models")
        }
        let hasSub2API = normalizedPaths.contains { path in
            path.contains("/api/v1/auth/me")
                || path.contains("/api/v1/user/profile")
                || path.contains("/api/v1/keys")
                || path.contains("/api/v1/model-plaza")
                || path.contains("/api/v1/redeem/")
        }

        let interfaceProfile: String
        switch (hasNewAPI, hasSub2API) {
        case (true, true):
            interfaceProfile = "同时检测到 New API / One API 与 Sub2API 接口特征"
        case (true, false):
            interfaceProfile = "检测到 New API / One API 兼容接口特征"
        case (false, true):
            interfaceProfile = "检测到 Sub2API 接口特征"
        case (false, false) where !normalizedPaths.isEmpty:
            interfaceProfile = "检测到自定义同源接口，未识别标准平台类型"
        default:
            interfaceProfile = "尚未识别到标准平台接口"
        }

        var capabilities: [String] = []
        if payload.keys != nil { capabilities.append("API Key 列表") }
        if payload.balance != nil { capabilities.append("账户余额") }
        if payload.models != nil { capabilities.append("站点模型目录") }
        return PortalSyncDiagnosis(interfaceProfile: interfaceProfile, capabilities: capabilities)
    }

    private static func configuredPayload(
        from responses: [String: BrowserResponse],
        endpoints: [String: String],
        settings: PortalSyncSettings
    ) -> PortalSyncPayload {
        var payload = PortalSyncPayload()

        if endpoints["keys"] != nil {
            do {
                let body = try responseBody(named: "keys", from: responses)
                let record = try decodeJSONResponse(body, endpointName: "API Key")
                payload.keys = try decodeKeys(record, settings: settings)
            } catch {
                payload.failures.append("API Key 接口：\(error.localizedDescription)")
            }
        }

        if endpoints["balance"] != nil {
            do {
                let body = try responseBody(named: "balance", from: responses)
                let record = try decodeJSONResponse(body, endpointName: "余额")
                guard let rawValue = try decodeValue(record, path: settings.balancePath),
                      let value = stringValue(rawValue) else {
                    throw PortalSyncError.invalidMapping("余额字段")
                }
                let unit = try decodeValue(record, path: settings.balanceUnitPath).flatMap(stringValue)
                payload.balance = convertedBalance(
                    value: value,
                    fieldName: settings.balancePath.components(separatedBy: CharacterSet(charactersIn: "./")).last ?? "",
                    unit: unit,
                    conversion: balanceConversion(from: responses)
                )
            } catch {
                payload.failures.append("余额接口：\(error.localizedDescription)")
            }
        }

        if endpoints["models"] != nil {
            do {
                let body = try responseBody(named: "models", from: responses)
                let record = try decodeJSONResponse(body, endpointName: "模型")
                payload.models = try decodeModels(record, settings: settings)
            } catch {
                payload.failures.append("模型接口：\(error.localizedDescription)")
            }
        }

        return payload
    }

    private static func unresolvedCategories(in payload: PortalSyncPayload) -> Set<String> {
        var categories = Set<String>()
        if payload.keys == nil { categories.insert("keys") }
        if payload.balance == nil { categories.insert("balance") }
        if payload.models == nil { categories.insert("models") }
        return categories
    }

    private static func capturedEndpointResponses(
        _ captures: [CapturedPortalResponse],
        websiteOrigin: String
    ) -> [String: BrowserResponse] {
        var responses: [String: BrowserResponse] = [:]
        for (index, capture) in captures.enumerated() {
            guard capture.body.utf8.count <= 2_000_000,
                  let url = URL(string: capture.url),
                  (try? EndpointAddress.normalizedOrigin(url.absoluteString)) == websiteOrigin else {
                continue
            }

            for category in PortalSyncPathClassifier.categories(for: url.path, body: capture.body) {
                let isAccountProfile = category == "balance"
                    && (url.path.range(
                        of: #"(?:^|/)(?:auth/me|(?:user|account)/(?:info|detail|profile|current))/?$"#,
                        options: [.regularExpression, .caseInsensitive]
                    ) != nil)
                let captureType = isAccountProfile ? "captured-profile" : "captured"
                let name = "\(category).\(captureType).\(String(format: "%03d", index))"
                responses[name] = BrowserResponse(
                    status: capture.status,
                    body: capture.body,
                    error: nil,
                    path: url.path + (url.query.map { "?\($0)" } ?? "")
                )
            }
        }
        return responses
    }

    private static func automaticEndpoints(
        websiteURL: String,
        discovered: DiscoveredPortalEndpoints,
        categories: Set<String>
    ) -> [String: String] {
        let knownEndpoints: [(name: String, path: String)] = [
            ("keys.new-api", "/api/token/?p=1&size=100"),
            ("keys.new-api-first-page", "/api/token/?p=0&size=100"),
            ("keys.sub2api", "/api/v1/keys?page=1&page_size=100"),
            ("keys.tokens", "/api/tokens"),
            ("keys.keys", "/api/keys"),
            ("balance.sub2api-user", "/api/v1/auth/me"),
            ("balance.sub2api-profile", "/api/v1/user/profile"),
            ("balance.new-api", "/api/user/self"),
            ("balance.user-info", "/api/user/info"),
            ("models.new-api", "/api/models"),
            ("models.sub2api-plaza", "/api/v1/model-plaza")
        ]
        let prefix = websitePathPrefix(websiteURL)
        var endpoints: [String: String] = [:]
        for endpoint in knownEndpoints {
            let category = endpoint.name.hasPrefix("keys.")
                ? "keys"
                : endpoint.name.hasPrefix("balance.") ? "balance" : "models"
            guard categories.contains(category) else { continue }
            let hasDiscoveredEndpoints = switch category {
            case "keys": !discovered.keys.isEmpty
            case "balance": !discovered.balance.isEmpty
            default: !discovered.models.isEmpty
            }
            if hasDiscoveredEndpoints && !endpoint.name.hasPrefix("keys.sub2api") { continue }
            endpoints[endpoint.name] = endpoint.path
            if !prefix.isEmpty {
                endpoints["\(endpoint.name)-prefixed"] = "/\(prefix)\(endpoint.path)"
            }
        }
        if categories.contains("keys") {
            appendDiscovered(discovered.keys, category: "keys", to: &endpoints)
        }
        if categories.contains("balance") {
            appendDiscovered(discovered.balance, category: "balance", to: &endpoints)
        }
        if categories.contains("models") {
            appendDiscovered(discovered.models, category: "models", to: &endpoints)
        }
        return endpoints
    }

    private static func websitePathPrefix(_ websiteURL: String) -> String {
        guard let path = URLComponents(string: websiteURL)?.percentEncodedPath else { return "" }
        return path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
    }

    private static func statusEndpoints(websiteURL: String) -> [String: String] {
        var endpoints = ["status.new-api": "/api/status"]
        let prefix = websitePathPrefix(websiteURL)
        if !prefix.isEmpty {
            endpoints["status.new-api-prefixed"] = "/\(prefix)/api/status"
        }
        return endpoints
    }

    private static func usesNewAPITokenFormat(_ path: String) -> Bool {
        let pathname = path.components(separatedBy: "?")[0]
        return pathname.hasSuffix("/api/token/") || pathname.hasSuffix("/api/token")
    }

    private static func appendDiscovered(
        _ paths: [String],
        category: String,
        to endpoints: inout [String: String]
    ) {
        for (index, path) in paths.enumerated() {
            endpoints["\(category).discovered.\(index)"] = path
        }
    }

    private static func discoverEndpoints(
        websiteOrigin: String,
        using webView: WKWebView
    ) async throws -> DiscoveredPortalEndpoints {
        let function = """
        if (window.location.origin !== websiteOrigin) {
            throw new Error('请返回服务商官网页面后再同步');
        }
        const found = { keys: [], balance: [], models: [], managementPages: [] };
        const seen = { keys: new Set(), balance: new Set(), models: new Set(), managementPages: new Set() };
        const safeQueryNames = new Set(['p', 'page', 'size', 'limit', 'offset']);
        const addEndpoint = (rawURL) => {
            try {
                const url = new URL(rawURL, websiteOrigin);
                if (url.origin !== websiteOrigin || !/\\/api(?:\\/|$)/i.test(url.pathname)) return;
                const path = url.pathname.toLowerCase();
                const categories = [];
                if (/(token|api[-_]?key|key[-_]?list|credential)/i.test(path)) categories.push('keys');
                const isCurrentUserProfile = new RegExp('(?:^|/)auth/me/?$', 'i').test(path)
                    && !/(login|sign.?in|session|oauth|password|captcha|refresh)/i.test(path);
                if (/(user|self|account|wallet|balance|quota|credit|billing)/i.test(path)
                    || isCurrentUserProfile) categories.push('balance');
                if (/model/i.test(path)) categories.push('models');
                for (const category of categories) {
                    if (found[category].length >= 8) continue;
                    const safeURL = new URL(url.pathname, websiteOrigin);
                    for (const [name, value] of url.searchParams) {
                        if (safeQueryNames.has(name.toLowerCase())) safeURL.searchParams.set(name, value);
                    }
                    if (seen[category].has(safeURL.href)) continue;
                    seen[category].add(safeURL.href);
                    found[category].push(safeURL.href);
                }
            } catch (_) {}
        };

        for (const entry of performance.getEntriesByType('resource')) addEndpoint(entry.name);
        for (const anchor of document.querySelectorAll('a[href]')) {
            try {
                const url = new URL(anchor.href, websiteOrigin);
                if (url.origin !== websiteOrigin) continue;
                const label = `${anchor.innerText || ''} ${anchor.getAttribute('aria-label') || ''} ${anchor.title || ''}`;
                if (/(api.?key|key.?management|token|credential|密钥|令牌)/i.test(label)) {
                    const pagePath = new URL(url.pathname, websiteOrigin).href;
                    if (found.managementPages.length < 10 && !seen.managementPages.has(pagePath)) {
                        seen.managementPages.add(pagePath);
                        found.managementPages.push(pagePath);
                    }
                }
            } catch (_) {}
        }
        return JSON.stringify(found);
        """

        do {
            guard let result = try await webView.callAsyncJavaScript(
                function,
                arguments: ["websiteOrigin": websiteOrigin],
                in: nil,
                contentWorld: .page
            ) as? String,
            let data = result.data(using: .utf8) else {
                throw PortalSyncError.invalidResponse
            }
            return try JSONDecoder().decode(DiscoveredPortalEndpoints.self, from: data)
        } catch let error as PortalSyncError {
            throw error
        } catch {
            throw PortalSyncError.requestFailed(error.localizedDescription)
        }
    }

    static func automaticPayload(
        from responses: [String: BrowserResponse],
        discoveredManagementPages: [String]
    ) -> PortalSyncPayload {
        let keyResult = automaticValue(
            endpointNames: endpointNames(
                category: "keys",
                preferred: ["keys.new-api", "keys.new-api-first-page", "keys.sub2api", "keys.tokens", "keys.keys"],
                responses: responses
            ),
            label: "API Key",
            responses: responses,
            decode: { response, endpoint in
                automaticKeys(
                    response,
                    usesNewAPITokenFormat: usesNewAPITokenFormat(responses[endpoint]?.path ?? "")
                        || endpoint == "keys.new-api" || endpoint == "keys.new-api-first-page"
                )
            }
        )
        let balanceResult = automaticValue(
            endpointNames: endpointNames(
                category: "balance",
                preferred: ["balance.sub2api-user", "balance.sub2api-profile", "balance.new-api", "balance.user-info"],
                responses: responses
            ),
            label: "余额",
            responses: responses,
            decode: { response, _ in
                automaticBalance(response, conversion: balanceConversion(from: responses))
            }
        )
        let modelsResult = automaticValue(
            endpointNames: endpointNames(
                category: "models",
                preferred: ["models.new-api", "models.sub2api-plaza"],
                responses: responses
            ),
            label: "模型",
            responses: responses,
            decode: { response, _ in automaticModels(response) }
        )

        var failures: [String] = []
        if keyResult.value == nil {
            failures.append("API Key 自动识别失败：\(keyResult.errors.joined(separator: "；"))")
        }
        if balanceResult.value == nil {
            failures.append("余额自动识别失败：\(balanceResult.errors.joined(separator: "；"))")
        }
        if modelsResult.value == nil {
            failures.append("模型自动识别失败：\(modelsResult.errors.joined(separator: "；"))")
        }
        if keyResult.value == nil && !discoveredManagementPages.isEmpty {
            failures.append("发现了 API Key 管理页面入口。请在内置浏览器中打开该页面，等待密钥列表加载完成后再同步。")
        }

        return PortalSyncPayload(
            keys: keyResult.value,
            balance: balanceResult.value,
            models: modelsResult.value,
            failures: failures
        )
    }

    private static func endpointNames(
        category: String,
        preferred: [String],
        responses: [String: BrowserResponse]
    ) -> [String] {
        let profileCaptures = category == "balance"
            ? responses.keys
                .filter { $0.hasPrefix("\(category).captured-profile.") }
                .sorted(by: >)
            : []
        let captured = responses.keys
            .filter { $0.hasPrefix("\(category).captured.") }
            .sorted(by: >)
        let discovered = responses.keys
            .filter { $0.hasPrefix("\(category).discovered.") }
            .sorted()
        let prefixed = responses.keys
            .filter { name in
                name.hasPrefix("\(category).") && name.hasSuffix("-prefixed")
            }
            .sorted()
        return profileCaptures + captured + preferred + prefixed + discovered
    }

    private static func automaticValue<Value>(
        endpointNames: [String],
        label: String,
        responses: [String: BrowserResponse],
        decode: (Any, String) -> Value?
    ) -> (value: Value?, errors: [String]) {
        var errors: [String] = []
        for endpointName in endpointNames {
            do {
                let body = try responseBody(named: endpointName, from: responses)
                let response = try decodeJSONResponse(body, endpointName: label)
                guard isSuccessful(response) else {
                    errors.append("\(endpointName)返回失败状态")
                    continue
                }
                if let value = decode(response, endpointName) {
                    return (value, [])
                }
                errors.append("\(endpointName)响应结构未识别")
            } catch {
                errors.append("\(endpointName)：\(error.localizedDescription)")
            }
        }
        return (nil, summarizedFailures(
            endpointNames: endpointNames,
            label: label,
            responses: responses,
            fallback: errors
        ))
    }

    private static func summarizedFailures(
        endpointNames: [String],
        label: String,
        responses: [String: BrowserResponse],
        fallback: [String]
    ) -> [String] {
        let statuses = endpointNames.compactMap { responses[$0]?.status }
        if !statuses.isEmpty, statuses.allSatisfy({ $0 == 404 }) {
            return ["所有已探测的\(label)接口均返回 HTTP 404。404 表示路径不存在，不代表登录失败。请在内置浏览器中打开对应的管理页面（密钥、账户或模型），再点击同步，让应用从该页面加载的请求中识别实际接口。"]
        }
        if statuses.contains(401) || statuses.contains(403) {
            return ["\(label)接口返回 HTTP 401/403，请检查当前网页登录会话或该账号的访问权限。"]
        }
        if label == "余额", statuses.contains(where: { (200..<300).contains($0) }) {
            return ["\(label)接口已返回成功，但响应结构未识别。请在内置浏览器打开显示账户余额的概览或账户页面，等待数据加载后再同步；特殊站点可在同步设置中填写余额字段路径。"]
        }
        return fallback
    }

    static func automaticKeys(_ response: Any, usesNewAPITokenFormat: Bool = false) -> [RemoteAPIKey]? {
        guard isSuccessful(response),
              !hasIncompletePaginatedKeyList(response, depth: 0),
              let records = findKeyRecords(in: response, depth: 0) else {
            return nil
        }

        let keys = records.compactMap { record -> RemoteAPIKey? in
            guard let object = record as? [String: Any],
                  let secret = stringField(in: object, names: keySecretFieldNames),
                  !secret.isEmpty,
                  !isMaskedSecret(secret) else {
                return nil
            }
            let name = stringField(in: object, names: keyNameFieldNames) ?? "同步密钥"
            return RemoteAPIKey(
                name: name,
                secret: RemoteAPIKey.normalizedSecret(secret, usesNewAPITokenFormat: usesNewAPITokenFormat),
                usesNewAPITokenFormat: usesNewAPITokenFormat
            )
        }

        return records.isEmpty || !keys.isEmpty ? keys : nil
    }

    private static func hasIncompletePaginatedKeyList(_ value: Any, depth: Int) -> Bool {
        guard depth < 10 else { return false }
        if let object = value as? [String: Any] {
            if fieldValue(in: object, named: "page_size") != nil,
               let items = fieldValue(in: object, named: "items") as? [Any],
               let rawTotal = fieldValue(in: object, named: "total") {
                let total = (rawTotal as? NSNumber)?.intValue
                    ?? (rawTotal as? String).flatMap(Int.init)
                if let total, total > items.count { return true }
            }
            return object.values.contains { hasIncompletePaginatedKeyList($0, depth: depth + 1) }
        }
        if let array = value as? [Any] {
            return array.contains { hasIncompletePaginatedKeyList($0, depth: depth + 1) }
        }
        return false
    }

    private static let keySecretFieldNames: [String] = [
        "key", "token", "secret", "apikey", "accesstoken", "accesskey", "keyvalue", "tokenvalue"
    ]

    private static let keyNameFieldNames: [String] = [
        "name", "keyname", "tokenname", "label", "title", "remark", "description"
    ]

    private static let keyListFieldNames: Set<String> = [
        "items", "tokens", "keys", "list", "records", "results", "data"
    ]

    private static func findKeyRecords(in value: Any, depth: Int) -> [Any]? {
        guard depth < 10 else { return nil }

        if let records = value as? [Any] {
            if records.contains(where: containsKeySecretField) {
                return records
            }
            for record in records {
                if let nested = findKeyRecords(in: record, depth: depth + 1) {
                    return nested
                }
            }
            return nil
        }

        guard let object = value as? [String: Any] else { return nil }
        for fieldName in ["items", "tokens", "keys", "list", "records", "results", "data"] {
            guard keyListFieldNames.contains(normalizedFieldName(fieldName)),
                  let nestedValue = fieldValue(in: object, named: fieldName) else {
                continue
            }
            if let records = nestedValue as? [Any] {
                if records.isEmpty, fieldName != "data" {
                    return records
                }
                if records.contains(where: containsKeySecretField) {
                    return records
                }
            }
            if let nested = findKeyRecords(in: nestedValue, depth: depth + 1) {
                return nested
            }
        }
        return nil
    }

    private static func containsKeySecretField(in value: Any) -> Bool {
        guard let object = value as? [String: Any] else { return false }
        return object.keys.contains { keySecretFieldNames.contains(normalizedFieldName($0)) }
    }

    private static func isMaskedSecret(_ secret: String) -> Bool {
        secret.contains("*") || secret.contains("…") || secret.contains("...")
    }

    nonisolated static func automaticBalance(_ response: Any, conversion: PortalQuotaConversion? = nil) -> SyncedBalance? {
        guard isSuccessful(response) else { return nil }
        return findBalance(in: response, depth: 0, inheritedUnit: nil, conversion: conversion)
    }

    private nonisolated static func findBalance(
        in response: Any,
        depth: Int,
        inheritedUnit: String?,
        conversion: PortalQuotaConversion?
    ) -> SyncedBalance? {
        guard depth < 10, let object = response as? [String: Any], isSuccessful(object) else {
            return nil
        }
        let unit = stringField(in: object, names: ["unit", "currency", "balance_unit", "quota_unit"])
            ?? inheritedUnit
        for fieldName in PortalSyncPathClassifier.balanceFieldNames {
            guard let rawValue = fieldValue(in: object, named: fieldName) else { continue }
            if let value = balanceValue(rawValue) {
                let normalizedName = normalizedFieldName(fieldName)
                let defaultUnit = normalizedName.contains("quota") || normalizedName.contains("credit")
                    ? "额度" : nil
                return convertedBalance(value: value, fieldName: fieldName, unit: unit ?? defaultUnit, conversion: conversion)
            }
            if let balanceObject = rawValue as? [String: Any],
               let amount = fieldValue(in: balanceObject, named: "amount").flatMap(balanceValue)
                    ?? fieldValue(in: balanceObject, named: "value").flatMap(balanceValue) {
                let balanceUnit = stringField(in: balanceObject, names: ["unit", "currency"]) ?? unit
                return convertedBalance(value: amount, fieldName: fieldName, unit: balanceUnit, conversion: conversion)
            }
        }

        // Account balances may be wrapped, while lists contain key quotas or transaction amounts.
        for fieldName in [
            "data", "result", "payload", "user", "user_info", "current_user",
            "account", "account_info", "current_account", "profile", "wallet",
            "wallet_info", "billing", "balance_info", "summary", "overview",
            "account_summary", "user_summary"
        ] {
            if let nested = fieldValue(in: object, named: fieldName),
               let balance = findBalance(in: nested, depth: depth + 1, inheritedUnit: unit, conversion: conversion) {
                return balance
            }
        }
        return nil
    }

    private nonisolated static func convertedBalance(
        value: String,
        fieldName: String,
        unit: String?,
        conversion: PortalQuotaConversion?
    ) -> SyncedBalance {
        let quotaFields: Set<String> = ["quota", "remainquota", "remainingquota", "availablequota"]
        if quotaFields.contains(normalizedFieldName(fieldName)),
           unit == nil || unit == "额度" || unit == "",
           let conversion,
           let numericValue = Double(value), numericValue.isFinite,
           let quota = Decimal(string: value, locale: Locale(identifier: "en_US_POSIX")), !quota.isNaN {
            let amount = quota / conversion.quotaPerUnit
            if !amount.isNaN {
                return SyncedBalance(value: NSDecimalNumber(decimal: amount).stringValue, unit: "USD")
            }
        }
        return SyncedBalance(value: value, unit: unit)
    }

    private static func balanceConversion(from responses: [String: BrowserResponse]) -> PortalQuotaConversion? {
        for name in ["status.new-api-prefixed", "status.new-api"] {
            if let body = try? responseBody(named: name, from: responses),
               let response = try? decodeJSONResponse(body, endpointName: "站点配置"),
               let conversion = PortalQuotaConversion(response: response) {
                return conversion
            }
        }
        return nil
    }

    private nonisolated static func balanceValue(_ value: Any) -> String? {
        if let number = value as? NSNumber {
            guard CFGetTypeID(number) != CFBooleanGetTypeID(), number.doubleValue.isFinite else { return nil }
            return number.stringValue
        }
        guard let string = value as? String else { return nil }
        let cleanedValue = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleanedValue.isEmpty ? nil : cleanedValue
    }

    static func automaticModels(_ response: Any) -> [String]? {
        guard isSuccessful(response) else { return nil }
        if let groups = findSub2APIModelGroups(in: response, depth: 0) {
            let names = groups.flatMap { group in
                (fieldValue(in: group, named: "models") as? [Any] ?? []).compactMap(modelName)
            }
            return Array(Set(names)).sorted()
        }
        return findModelCollection(in: response, depth: 0)
    }

    private static func findSub2APIModelGroups(in value: Any, depth: Int) -> [[String: Any]]? {
        guard depth < 10, let object = value as? [String: Any] else { return nil }
        if let rawGroups = fieldValue(in: object, named: "groups") as? [Any] {
            return rawGroups.compactMap { $0 as? [String: Any] }
        }
        for fieldName in ["data", "result", "payload"] {
            if let nested = fieldValue(in: object, named: fieldName),
               let groups = findSub2APIModelGroups(in: nested, depth: depth + 1) {
                return groups
            }
        }
        return nil
    }

    private static let modelCollectionFieldNames: Set<String> = [
        "models", "modellist", "availablemodels", "allmodels", "modelnames"
    ]

    private static func findModelCollection(in value: Any, depth: Int) -> [String]? {
        guard depth < 10 else { return nil }

        if let records = value as? [Any] {
            if records.isEmpty { return [] }
            let names = records.compactMap(modelName)
            return names.isEmpty ? nil : Array(Set(names)).sorted()
        }

        guard let object = value as? [String: Any] else { return nil }
        if let name = modelName(in: object) {
            return [name]
        }

        for fieldName in ["models", "model_list", "available_models", "all_models", "model_names"] {
            guard modelCollectionFieldNames.contains(normalizedFieldName(fieldName)),
                  let nestedValue = fieldValue(in: object, named: fieldName),
                  let names = decodeModelCollection(nestedValue, depth: depth + 1) else {
                continue
            }
            return names
        }

        for fieldName in ["data", "result", "payload", "items", "list"] {
            guard let nestedValue = fieldValue(in: object, named: fieldName),
                  let names = findModelCollection(in: nestedValue, depth: depth + 1) else {
                continue
            }
            return names
        }

        let envelopeFields: Set<String> = [
            "success", "message", "code", "data", "result", "payload", "total", "count",
            "items", "list", "models"
        ]
        let names = object.keys.filter { !envelopeFields.contains(normalizedFieldName($0)) }
        return names.isEmpty ? nil : names.sorted()
    }

    private static func decodeModelCollection(_ value: Any, depth: Int) -> [String]? {
        if let records = value as? [Any] {
            if records.isEmpty { return [] }
            let names = records.compactMap(modelName)
            return names.isEmpty ? nil : Array(Set(names)).sorted()
        }
        return findModelCollection(in: value, depth: depth)
    }

    private static func modelName(_ value: Any) -> String? {
        if let name = value as? String {
            let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
            return cleanName.isEmpty ? nil : cleanName
        }
        guard let object = value as? [String: Any] else { return nil }
        return stringField(in: object, names: ["id", "model", "model_name", "name"])
    }

    private static func modelName(in object: [String: Any]) -> String? {
        stringField(in: object, names: ["id", "model", "model_name", "name"])
    }

    private nonisolated static func isSuccessful(_ response: Any) -> Bool {
        guard let object = response as? [String: Any] else { return true }
        if let success = fieldValue(in: object, named: "success") as? Bool, !success {
            return false
        }
        if let error = fieldValue(in: object, named: "error"), !(error is NSNull) {
            return false
        }
        guard let code = fieldValue(in: object, named: "code") else { return true }
        if let number = code as? NSNumber {
            return number.intValue == 0 || number.intValue == 200
        }
        if let string = code as? String, let number = Int(string) {
            return number == 0 || number == 200
        }
        return true
    }

    private nonisolated static func fieldValue(in object: [String: Any], named name: String) -> Any? {
        let normalizedName = normalizedFieldName(name)
        return object.first { normalizedFieldName($0.key) == normalizedName }?.value
    }

    private nonisolated static func stringField(in object: [String: Any], names: [String]) -> String? {
        for name in names {
            if let value = fieldValue(in: object, named: name),
               let string = stringValue(value) {
                return string.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
        return nil
    }

    private nonisolated static func normalizedFieldName(_ value: String) -> String {
        value.lowercased().filter { $0.isLetter || $0.isNumber }
    }

    private static func configuredEndpoints(_ settings: PortalSyncSettings) -> [String: String] {
        var endpoints: [String: String] = [:]
        if !settings.keysEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            endpoints["keys"] = settings.keysEndpoint
        }
        if !settings.balanceEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            endpoints["balance"] = settings.balanceEndpoint
        }
        if !settings.modelsEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            endpoints["models"] = settings.modelsEndpoint
        }
        return endpoints
    }

    private static func request(
        _ endpoints: [String: String],
        websiteOrigin: String,
        using webView: WKWebView
    ) async throws -> [String: BrowserResponse] {
        let function = """
        const result = {};
        if (window.location.origin !== websiteOrigin) {
            throw new Error('请返回服务商官网页面后再同步');
        }
        const fetchForSync = (url, signal) => window.__iApiCheckIn?.syncGet
            ? window.__iApiCheckIn.syncGet(url, signal)
            : fetch(url, {
                method: 'GET', credentials: 'include', redirect: 'error', cache: 'no-store',
                headers: { 'Accept': 'application/json' }, signal
            });

        const readBoundedBody = async (response) => {
            const declaredLength = Number(response.headers.get('Content-Length'));
            if (Number.isFinite(declaredLength) && declaredLength > 2000000) {
                throw new Error('接口响应超过 2 MB');
            }

            const reader = response.body?.getReader();
            if (!reader) return '';

            const chunks = [];
            let totalLength = 0;
            try {
                while (true) {
                    const { done, value } = await reader.read();
                    if (done) break;
                    totalLength += value.byteLength;
                    if (totalLength > 2000000) {
                        await reader.cancel();
                        throw new Error('接口响应超过 2 MB');
                    }
                    chunks.push(value);
                }
            } finally {
                reader.releaseLock();
            }

            const body = new Uint8Array(totalLength);
            let offset = 0;
            for (const chunk of chunks) {
                body.set(chunk, offset);
                offset += chunk.byteLength;
            }
            return new TextDecoder('utf-8').decode(body);
        };

        const previousSyncRequest = window.__apiAccountHubSyncRequest;
        window.__apiAccountHubSyncRequest = true;
        try {
            await Promise.all(Object.entries(endpoints).map(async ([name, endpoint]) => {
                try {
                    const url = new URL(endpoint, websiteOrigin);
                    if (url.origin !== websiteOrigin) {
                        throw new Error('同步接口必须与官网同源');
                    }

                    if (name === 'keys.sub2api' || name === 'keys.sub2api-prefixed') {
                        const pageSize = 100;
                        const maximumPages = 10;
                        const allItems = [];
                        let firstPage;
                        let total = null;
                        let lastPageCount = 0;

                        for (let page = 1; page <= maximumPages; page++) {
                            const pageURL = new URL(url.href);
                            pageURL.searchParams.set('page', String(page));
                            pageURL.searchParams.set('page_size', String(pageSize));
                            const controller = new AbortController();
                            const timeout = setTimeout(() => controller.abort(), 15000);
                            let response;
                            let body;
                            try {
                                response = await fetchForSync(pageURL.href, controller.signal);
                                if (!response.ok) {
                                    result[name] = { status: response.status };
                                    return;
                                }
                                body = await readBoundedBody(response);
                            } finally {
                                clearTimeout(timeout);
                            }

                            const parsed = JSON.parse(body);
                            const pageData = parsed?.data;
                            if (!Array.isArray(pageData?.items)) {
                                throw new Error('Sub2API API Key 响应缺少分页列表');
                            }
                            if (page === 1) {
                                firstPage = parsed;
                                const parsedTotal = pageData.total == null ? Number.NaN : Number(pageData.total);
                                total = Number.isFinite(parsedTotal) && parsedTotal >= 0 ? parsedTotal : null;
                            }
                            allItems.push(...pageData.items);
                            lastPageCount = pageData.items.length;

                            const isComplete = total === null
                                ? lastPageCount < pageSize
                                : allItems.length >= total;
                            if (isComplete) break;
                        }

                        if (total !== null && allItems.length < total) {
                            throw new Error('Sub2API API Key 超过 1000 条，未写入不完整列表');
                        }
                        if (total === null && lastPageCount === pageSize && allItems.length >= pageSize * maximumPages) {
                            throw new Error('Sub2API API Key 分页超过 1000 条，未写入不完整列表');
                        }

                        const merged = { ...firstPage, data: { ...firstPage.data, items: allItems } };
                        const mergedBody = JSON.stringify(merged);
                        if (new TextEncoder().encode(mergedBody).byteLength > 2000000) {
                            throw new Error('Sub2API API Key 汇总响应超过 2 MB');
                        }
                        result[name] = { status: 200, body: mergedBody };
                        return;
                    }

                    const controller = new AbortController();
                    const timeout = setTimeout(() => controller.abort(), 15000);
                    try {
                        const response = await fetchForSync(url.href, controller.signal);
                        if (!response.ok) {
                            result[name] = { status: response.status };
                            return;
                        }
                        const body = await readBoundedBody(response);
                        result[name] = { status: response.status, body };
                    } finally {
                        clearTimeout(timeout);
                    }
                } catch (error) {
                    result[name] = { error: String(error) };
                }
            }));
        } finally {
            if (previousSyncRequest === undefined) {
                delete window.__apiAccountHubSyncRequest;
            } else {
                window.__apiAccountHubSyncRequest = previousSyncRequest;
            }
        }
        return JSON.stringify(result);
        """

        do {
            guard let result = try await webView.callAsyncJavaScript(
                function,
                arguments: ["endpoints": endpoints, "websiteOrigin": websiteOrigin],
                in: nil,
                contentWorld: .page
            ) as? String,
            let data = result.data(using: .utf8) else {
                throw PortalSyncError.invalidResponse
            }

            var responses = try JSONDecoder().decode([String: BrowserResponse].self, from: data)
            for name in responses.keys {
                responses[name]?.path = endpoints[name]
            }
            return responses
        } catch let error as PortalSyncError {
            throw error
        } catch {
            throw PortalSyncError.requestFailed(error.localizedDescription)
        }
    }

    private static func responseBody(
        named endpoint: String,
        from responses: [String: BrowserResponse]
    ) throws -> String {
        guard let response = responses[endpoint] else {
            throw PortalSyncError.invalidResponse
        }
        if let error = response.error {
            throw PortalSyncError.requestFailed(error)
        }
        guard let status = response.status, (200..<300).contains(status) else {
            throw PortalSyncError.httpStatus(response.status ?? 0)
        }
        guard let body = response.body else {
            throw PortalSyncError.invalidResponse
        }
        return body
    }

    private static func decodeJSONResponse(
        _ body: String,
        endpointName: String
    ) throws -> Any {
        guard let data = body.data(using: .utf8) else {
            throw PortalSyncError.invalidJSON(endpointName)
        }
        do {
            return try JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
        } catch {
            throw PortalSyncError.invalidJSON(endpointName)
        }
    }

    private static func decodeKeys(
        _ response: Any,
        settings: PortalSyncSettings
    ) throws -> [RemoteAPIKey] {
        guard let records = try resolve(settings.keysArrayPath, in: response) as? [Any] else {
            throw PortalSyncError.invalidMapping("API Key 列表")
        }

        return try records.compactMap { record in
            guard let rawSecret = try resolve(settings.keySecretPath, in: record),
                  let secret = stringValue(rawSecret),
                  !secret.isEmpty else { return nil }
            let name = try resolve(settings.keyNamePath, in: record).flatMap(stringValue)
                ?? "同步密钥"
            let usesTokenFormat = usesNewAPITokenFormat(settings.keysEndpoint)
            return RemoteAPIKey(
                name: name,
                secret: RemoteAPIKey.normalizedSecret(secret, usesNewAPITokenFormat: usesTokenFormat),
                usesNewAPITokenFormat: usesTokenFormat
            )
        }
    }

    private static func decodeModels(
        _ response: Any,
        settings: PortalSyncSettings
    ) throws -> [String] {
        guard let records = try resolve(settings.modelsArrayPath, in: response) as? [Any] else {
            throw PortalSyncError.invalidMapping("模型列表")
        }

        let modelNames = try records.compactMap { record in
            try resolve(settings.modelNamePath, in: record).flatMap(stringValue)
        }.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        return Array(Set(modelNames)).sorted()
    }

    private static func decodeValue(_ response: Any, path: String) throws -> Any? {
        return try resolve(path, in: response)
    }

    private static func resolve(_ path: String, in value: Any) throws -> Any? {
        guard !path.isEmpty else { return value }
        let components: [String]
        if path.hasPrefix("/") {
            components = path.dropFirst().split(separator: "/", omittingEmptySubsequences: false)
                .map { String($0).replacingOccurrences(of: "~1", with: "/").replacingOccurrences(of: "~0", with: "~") }
        } else {
            components = path.split(separator: ".", omittingEmptySubsequences: false).map(String.init)
        }

        return try components.reduce(Optional(value)) { current, component in
            guard let current else { return nil }
            if let object = current as? [String: Any] {
                return object[component]
            }
            if let array = current as? [Any], let index = Int(component), array.indices.contains(index) {
                return array[index]
            }
            throw PortalSyncError.invalidMapping(path)
        }
    }

    private nonisolated static func stringValue(_ value: Any) -> String? {
        if value is NSNull { return nil }
        if let string = value as? String { return string }
        if let number = value as? NSNumber { return number.stringValue }
        return nil
    }
}

private struct DiscoveredPortalEndpoints: Decodable {
    var keys: [String] = []
    var balance: [String] = []
    var models: [String] = []
    var managementPages: [String] = []
}

struct BrowserResponse: Decodable {
    var status: Int?
    var body: String?
    var error: String?
    var path: String? = nil
}

struct PortalQuotaConversion: Sendable {
    var quotaPerUnit: Decimal

    init?(response: Any) {
        guard let object = response as? [String: Any],
              object["success"] as? Bool == true,
              let data = object["data"] as? [String: Any],
              data["display_in_currency"] as? Bool == true,
              let rawRatio = data["quota_per_unit"],
              (rawRatio as? NSNumber).map({ CFGetTypeID($0) != CFBooleanGetTypeID() }) ?? (rawRatio is String),
              let numericRatio = Double(String(describing: rawRatio)), numericRatio.isFinite, numericRatio > 0,
              let ratio = Decimal(string: String(describing: rawRatio), locale: Locale(identifier: "en_US_POSIX")),
              !ratio.isNaN, ratio > 0 else {
            return nil
        }
        quotaPerUnit = ratio
    }
}

enum PortalSyncError: LocalizedError {
    case noEndpoints
    case invalidWebsiteOrigin
    case invalidResponse
    case allEndpointsFailed([String], PortalSyncDiagnosis?)
    case requestFailed(String)
    case httpStatus(Int)
    case invalidJSON(String)
    case invalidMapping(String)

    var errorDescription: String? {
        switch self {
        case .noEndpoints:
            return "未检测到可用的网页登录同步接口。"
        case .invalidWebsiteOrigin:
            return "服务商官网地址无效，无法校验登录会话。"
        case .invalidResponse:
            return "同步接口没有返回有效数据。"
        case let .allEndpointsFailed(failures, diagnosis):
            let profile = diagnosis.map { "接口诊断：\($0.interfaceProfile)。" } ?? ""
            return "网页已加载数据和已配置的同步接口均未能读取数据。\(profile)\(failures.joined(separator: "；"))"
        case let .requestFailed(message):
            return "请求同步接口失败。\(message)"
        case let .httpStatus(status):
            switch status {
            case 401, 403:
                return "同步接口返回 HTTP \(status)，请检查网页登录状态或账号权限。"
            case 404:
                return "同步接口返回 HTTP 404，表示请求路径不存在，不代表登录失败。"
            default:
                return "同步接口返回 HTTP \(status)。"
            }
        case let .invalidJSON(name):
            return "\(name)接口没有返回有效 JSON。"
        case let .invalidMapping(name):
            return "\(name)的数据字段映射无效，请检查 JSON 路径设置。"
        }
    }
}
