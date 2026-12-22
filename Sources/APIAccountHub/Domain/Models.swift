import Foundation

struct CommunitySite: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var invitationURL: String
    var apiBaseURL: String
    var createdAt: Date
    var name: String?

    init(
        id: UUID = UUID(),
        invitationURL: String,
        apiBaseURL: String,
        createdAt: Date = .now,
        name: String? = nil
    ) {
        self.id = id
        self.invitationURL = invitationURL
        self.apiBaseURL = apiBaseURL
        self.createdAt = createdAt
        self.name = name
    }

    var host: String {
        URLComponents(string: invitationURL)?.host ?? invitationURL
    }

    var suggestedProviderName: String {
        if let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty {
            return name
        }
        let value = host
        return value.hasPrefix("www.") ? String(value.dropFirst(4)) : value
    }

    var providerWebsiteURL: String? {
        try? EndpointAddress.normalizedOrigin(invitationURL)
    }
}

struct RelayProvider: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var baseURL: String
    var websiteURL: String?
    var accounts: [ProviderAccount]
    var syncSettings: PortalSyncSettings?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        baseURL: String,
        websiteURL: String? = nil,
        accounts: [ProviderAccount] = [],
        syncSettings: PortalSyncSettings? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.baseURL = baseURL
        self.websiteURL = websiteURL
        self.accounts = accounts
        self.syncSettings = syncSettings
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case baseURL
        case websiteURL
        case accounts
        case syncSettings
        case createdAt
        case loginUsername
        case keys
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        baseURL = try container.decode(String.self, forKey: .baseURL)
        websiteURL = try container.decodeIfPresent(String.self, forKey: .websiteURL)
        syncSettings = try container.decodeIfPresent(PortalSyncSettings.self, forKey: .syncSettings)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now

        if let decodedAccounts = try container.decodeIfPresent([ProviderAccount].self, forKey: .accounts) {
            accounts = decodedAccounts
        } else {
            let loginUsername = try container.decodeIfPresent(String.self, forKey: .loginUsername)
            let keys = try container.decodeIfPresent([APIKeyEntry].self, forKey: .keys) ?? []
            accounts = [
                ProviderAccount(
                    id: id,
                    name: loginUsername ?? "默认账号",
                    loginUsername: loginUsername,
                    keys: keys,
                    createdAt: createdAt
                )
            ]
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(baseURL, forKey: .baseURL)
        try container.encodeIfPresent(websiteURL, forKey: .websiteURL)
        try container.encode(accounts, forKey: .accounts)
        try container.encodeIfPresent(syncSettings, forKey: .syncSettings)
        try container.encode(createdAt, forKey: .createdAt)
    }
}

struct ProviderAccount: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var loginUsername: String?
    var autoLoginEnabled: Bool
    var keys: [APIKeyEntry]
    var balance: String?
    var balanceUnit: String?
    var syncedModels: [String]
    var lastSyncedAt: Date?
    var balanceProbeRecord: BalanceProbeRecord?
    var checkInSettings: AccountCheckInSettings?
    var checkInRecord: AccountCheckInRecord?
    var agentRouterGitHubSettings: AgentRouterGitHubSettings?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        loginUsername: String? = nil,
        autoLoginEnabled: Bool = false,
        keys: [APIKeyEntry] = [],
        balance: String? = nil,
        balanceUnit: String? = nil,
        syncedModels: [String] = [],
        lastSyncedAt: Date? = nil,
        balanceProbeRecord: BalanceProbeRecord? = nil,
        checkInSettings: AccountCheckInSettings? = nil,
        checkInRecord: AccountCheckInRecord? = nil,
        agentRouterGitHubSettings: AgentRouterGitHubSettings? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.loginUsername = loginUsername
        self.autoLoginEnabled = autoLoginEnabled
        self.keys = keys
        self.balance = balance
        self.balanceUnit = balanceUnit
        self.syncedModels = syncedModels
        self.lastSyncedAt = lastSyncedAt
        self.balanceProbeRecord = balanceProbeRecord
        self.checkInSettings = checkInSettings
        self.checkInRecord = checkInRecord
        self.agentRouterGitHubSettings = agentRouterGitHubSettings
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case loginUsername
        case autoLoginEnabled
        case keys
        case balance
        case balanceUnit
        case syncedModels
        case lastSyncedAt
        case balanceProbeRecord
        case checkInSettings
        case checkInRecord
        case agentRouterGitHubSettings
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        loginUsername = try container.decodeIfPresent(String.self, forKey: .loginUsername)
        autoLoginEnabled = try container.decodeIfPresent(Bool.self, forKey: .autoLoginEnabled) ?? false
        keys = try container.decodeIfPresent([APIKeyEntry].self, forKey: .keys) ?? []
        balance = try container.decodeIfPresent(String.self, forKey: .balance)
        balanceUnit = try container.decodeIfPresent(String.self, forKey: .balanceUnit)
        syncedModels = try container.decodeIfPresent([String].self, forKey: .syncedModels) ?? []
        lastSyncedAt = try container.decodeIfPresent(Date.self, forKey: .lastSyncedAt)
        balanceProbeRecord = try container.decodeIfPresent(BalanceProbeRecord.self, forKey: .balanceProbeRecord)
        checkInSettings = try container.decodeIfPresent(AccountCheckInSettings.self, forKey: .checkInSettings)
        checkInRecord = try container.decodeIfPresent(AccountCheckInRecord.self, forKey: .checkInRecord)
        agentRouterGitHubSettings = try container.decodeIfPresent(AgentRouterGitHubSettings.self, forKey: .agentRouterGitHubSettings)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
    }

    var loginPasswordKeychainAccount: String {
        "provider.\(id.uuidString).login-password"
    }

    var agentRouterGitHubPasswordVaultAccount: String {
        "provider.\(id.uuidString).agentrouter.github-password"
    }

    var agentRouterGitHubTOTPVaultAccount: String {
        "provider.\(id.uuidString).agentrouter.github-totp"
    }
}

struct AgentRouterGitHubSettings: Codable, Equatable, Sendable {
    var isEnabled: Bool
    var username: String?

    init(isEnabled: Bool = false, username: String? = nil) {
        self.isEnabled = isEnabled
        self.username = username
    }
}

struct AgentRouterGitHubCredentials: Equatable, Sendable {
    var username: String?
    var password: String?
    var totpSecret: String?
    var continueExistingOAuth: Bool

    init(
        username: String?,
        password: String?,
        totpSecret: String?,
        continueExistingOAuth: Bool = false
    ) {
        self.username = username
        self.password = password
        self.totpSecret = totpSecret
        self.continueExistingOAuth = continueExistingOAuth
    }
}

struct PortalSyncSettings: Codable, Equatable, Sendable {
    var keysEndpoint: String
    var keysArrayPath: String
    var keyNamePath: String
    var keySecretPath: String
    var balanceEndpoint: String
    var balancePath: String
    var balanceUnitPath: String
    var modelsEndpoint: String
    var modelsArrayPath: String
    var modelNamePath: String

    init(
        keysEndpoint: String = "",
        keysArrayPath: String = "data",
        keyNamePath: String = "name",
        keySecretPath: String = "key",
        balanceEndpoint: String = "",
        balancePath: String = "data.balance",
        balanceUnitPath: String = "data.currency",
        modelsEndpoint: String = "",
        modelsArrayPath: String = "data",
        modelNamePath: String = "id"
    ) {
        self.keysEndpoint = keysEndpoint
        self.keysArrayPath = keysArrayPath
        self.keyNamePath = keyNamePath
        self.keySecretPath = keySecretPath
        self.balanceEndpoint = balanceEndpoint
        self.balancePath = balancePath
        self.balanceUnitPath = balanceUnitPath
        self.modelsEndpoint = modelsEndpoint
        self.modelsArrayPath = modelsArrayPath
        self.modelNamePath = modelNamePath
    }

    var hasConfiguredEndpoints: Bool {
        !keysEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !balanceEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !modelsEndpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

struct PortalSyncPayload: Sendable {
    var keys: [RemoteAPIKey]?
    var balance: SyncedBalance?
    var models: [String]?
    var failures: [String]
    var diagnosis: PortalSyncDiagnosis?

    init(
        keys: [RemoteAPIKey]? = nil,
        balance: SyncedBalance? = nil,
        models: [String]? = nil,
        failures: [String] = [],
        diagnosis: PortalSyncDiagnosis? = nil
    ) {
        self.keys = keys
        self.balance = balance
        self.models = models
        self.failures = failures
        self.diagnosis = diagnosis
    }

    var hasSuccessfulEndpoint: Bool {
        keys != nil || balance != nil || models != nil
    }
}

struct SyncedBalance: Sendable {
    var value: String
    var unit: String?
}

struct PortalSyncReport: Sendable {
    var message: String
    var warnings: [String]
    var diagnosis: PortalSyncDiagnosis
}

struct PortalSyncDiagnosis: Equatable, Sendable {
    var interfaceProfile: String
    var capabilities: [String]
}

struct PortalKeySyncChanges: Sendable {
    var added: Int
    var renamed: Int
    var missingFromPortal: Int
    var merged: Int = 0
}

struct RemoteAPIKey: Sendable {
    var name: String
    var secret: String
    var usesNewAPITokenFormat: Bool = false

    static func normalizedSecret(_ value: String, usesNewAPITokenFormat: Bool) -> String {
        let secret = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if usesNewAPITokenFormat, !secret.isEmpty, !secret.hasPrefix("sk-") {
            return "sk-\(secret)"
        }
        return secret
    }
}

struct APIKeyEntry: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var name: String
    var isEnabled: Bool
    var availableModels: [String]
    var portalSyncStatus: PortalKeySyncStatus
    var lastConnectionTest: KeyConnectionTestRecord?
    var createdAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        isEnabled: Bool = true,
        availableModels: [String] = [],
        portalSyncStatus: PortalKeySyncStatus = .manual,
        lastConnectionTest: KeyConnectionTestRecord? = nil,
        createdAt: Date = .now
    ) {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.availableModels = availableModels
        self.portalSyncStatus = portalSyncStatus
        self.lastConnectionTest = lastConnectionTest
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case isEnabled
        case availableModels
        case portalSyncStatus
        case lastConnectionTest
        case createdAt
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
        availableModels = try container.decodeIfPresent([String].self, forKey: .availableModels) ?? []
        portalSyncStatus = try container.decodeIfPresent(PortalKeySyncStatus.self, forKey: .portalSyncStatus) ?? .manual
        lastConnectionTest = try container.decodeIfPresent(KeyConnectionTestRecord.self, forKey: .lastConnectionTest)
        createdAt = try container.decodeIfPresent(Date.self, forKey: .createdAt) ?? .now
    }

    var keychainAccount: String {
        id.uuidString
    }
}

struct KeyConnectionTestRecord: Codable, Equatable, Sendable {
    var testedAt: Date
    var succeeded: Bool
}

enum PortalKeySyncStatus: String, Codable, Sendable {
    case manual
    case synced
    case missingFromPortal
}

enum EndpointAddress {
    static func normalizedInvitationURL(_ value: String) throws -> String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)

        guard var components = URLComponents(string: trimmedValue),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.url != nil else {
            throw EndpointAddressError.invalidInvitationURL
        }

        components.scheme = scheme
        components.host = host.lowercased()
        if (scheme == "https" && components.port == 443) || (scheme == "http" && components.port == 80) {
            components.port = nil
        }

        guard let normalizedURL = components.string else {
            throw EndpointAddressError.invalidInvitationURL
        }

        return normalizedURL
    }

    static func normalizedOrigin(_ value: String) throws -> String {
        guard let components = URLComponents(string: value),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(),
              scheme == "https" || scheme == "http" else {
            throw EndpointAddressError.invalidWebsiteURL
        }

        let isDefaultPort = (scheme == "https" && components.port == 443)
            || (scheme == "http" && components.port == 80)
        let port = components.port.flatMap { isDefaultPort ? nil : ":\($0)" } ?? ""
        let unbracketedHost = host.hasPrefix("[") && host.hasSuffix("]")
            ? String(host.dropFirst().dropLast())
            : host
        let normalizedHost = unbracketedHost.contains(":") ? "[\(unbracketedHost)]" : unbracketedHost
        return "\(scheme)://\(normalizedHost)\(port)"
    }

    static func normalizedBaseURL(_ value: String) throws -> String {
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)

        guard var components = URLComponents(string: trimmedValue),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw EndpointAddressError.invalidBaseURL
        }

        components.scheme = scheme
        let path = components.percentEncodedPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = path.isEmpty ? "" : "/\(path)"

        guard let normalizedURL = components.string else {
            throw EndpointAddressError.invalidBaseURL
        }

        return normalizedURL
    }

    static func modelsURL(for baseURL: String) throws -> URL {
        let normalizedBaseURL = try normalizedBaseURL(baseURL)

        guard var components = URLComponents(string: normalizedBaseURL) else {
            throw EndpointAddressError.invalidBaseURL
        }

        let path = components.percentEncodedPath
        components.percentEncodedPath = "\(path)/models"

        guard let url = components.url else {
            throw EndpointAddressError.invalidBaseURL
        }

        return url
    }

    static func normalizedPortalEndpoint(_ value: String) throws -> String {
        let endpoint = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard endpoint.isEmpty || (
            !endpoint.hasPrefix("//")
                && !endpoint.contains("\\")
                && URLComponents(string: endpoint)?.scheme == nil
                && URLComponents(string: endpoint)?.host == nil
                && URLComponents(string: endpoint)?.fragment == nil
        ) else {
            throw EndpointAddressError.invalidPortalEndpoint
        }
        return endpoint
    }

    static func normalizedWebsiteURL(_ value: String?) throws -> String? {
        guard let value else { return nil }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedValue.isEmpty else { return nil }

        guard var components = URLComponents(string: trimmedValue),
              let scheme = components.scheme?.lowercased(),
              scheme == "https" || scheme == "http",
              let host = components.host,
              !host.isEmpty,
              components.user == nil,
              components.password == nil,
              components.query == nil,
              components.fragment == nil else {
            throw EndpointAddressError.invalidWebsiteURL
        }

        components.scheme = scheme
        let path = components.percentEncodedPath
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        components.percentEncodedPath = path.isEmpty ? "" : "/\(path)"

        guard let normalizedURL = components.string else {
            throw EndpointAddressError.invalidWebsiteURL
        }

        return normalizedURL
    }
}

enum EndpointAddressError: LocalizedError {
    case invalidBaseURL
    case invalidWebsiteURL
    case invalidInvitationURL
    case missingWebsiteURL
    case invalidPortalEndpoint

    var errorDescription: String? {
        switch self {
        case .invalidBaseURL:
            return "请输入有效的 HTTP 或 HTTPS 地址，不要在地址中填写账号、密钥、查询参数或片段。"
        case .invalidWebsiteURL:
            return "请输入有效的官网 HTTP 或 HTTPS 地址，不要在地址中填写账号、密码、查询参数或片段。"
        case .invalidInvitationURL:
            return "请输入有效的 HTTP 或 HTTPS 邀请链接。"
        case .missingWebsiteURL:
            return "请填写服务商官网地址。"
        case .invalidPortalEndpoint:
            return "同步接口请填写官网下的相对路径，例如 /api/user/self。"
        }
    }
}

enum CredentialAvailability: Equatable {
    case saved
    case empty
    case unavailable
}

enum ConnectionState: Equatable {
    case testing
    case success(String)
    case failure(String)

    var message: String {
        switch self {
        case .testing:
            return "正在测试"
        case let .success(message), let .failure(message):
            return message
        }
    }

    var symbolName: String {
        switch self {
        case .testing:
            return "arrow.triangle.2.circlepath"
        case .success:
            return "checkmark.circle.fill"
        case .failure:
            return "exclamationmark.circle.fill"
        }
    }
}
