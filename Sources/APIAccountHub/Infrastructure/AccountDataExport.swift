import Darwin
import Foundation

enum AccountDataExport {
    static func allInformation(
        providers: [RelayProvider],
        balanceProbeSettings: BalanceProbeSettings = BalanceProbeSettings(),
        communitySites: [CommunitySite] = [],
        readSecret: (String) throws -> String?
    ) throws -> Data {
        let exportedProviders = try providers.map { provider in
            let accounts = try provider.accounts.map { account in
                ExportedAccount(
                    metadata: account,
                    loginPassword: try readSecret(account.loginPasswordKeychainAccount),
                    githubPassword: try readSecret(account.agentRouterGitHubPasswordVaultAccount),
                    githubTOTPSecret: try readSecret(account.agentRouterGitHubTOTPVaultAccount),
                    keys: try account.keys.map { key in
                        ExportedAPIKey(metadata: key, apiKey: try readSecret(key.keychainAccount))
                    }
                )
            }
            return ExportedProvider(metadata: provider, accounts: accounts)
        }
        return try encoder().encode(AllInformationExport(
            providers: exportedProviders,
            balanceProbeSettings: balanceProbeSettings,
            communitySites: communitySites
        ))
    }

    static func singleAPIKey(
        provider: RelayProvider, account: ProviderAccount, key: APIKeyEntry, secret: String
    ) throws -> Data {
        try encoder().encode(SingleAPIKeyExport(
            providerName: provider.name,
            websiteURL: provider.websiteURL,
            baseURL: provider.baseURL,
            accountName: account.name,
            loginUsername: account.loginUsername,
            key: ExportedAPIKey(metadata: key, apiKey: secret)
        ))
    }

    static func write(_ data: Data, to url: URL) throws {
        var template = Array(url.deletingLastPathComponent()
            .appendingPathComponent(".iapi-export-XXXXXX").path.utf8CString)
        let descriptor = mkstemp(&template)
        guard descriptor >= 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
        let temporaryPath = String(decoding: template.dropLast().map { UInt8(bitPattern: $0) }, as: UTF8.self)
        defer { unlink(temporaryPath) }
        // mkstemp creates an owner-only file before any credential bytes are written.
        let file = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        try file.write(contentsOf: data)
        try file.synchronize()
        try file.close()
        guard rename(temporaryPath, url.path) == 0 else {
            throw NSError(domain: NSPOSIXErrorDomain, code: Int(errno))
        }
    }

    private static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private struct AllInformationExport: Encodable {
    let version = 1
    let exportedAt = Date.now
    var providers: [ExportedProvider]
    var balanceProbeSettings: BalanceProbeSettings
    var communitySites: [CommunitySite]
}

private struct SingleAPIKeyExport: Encodable {
    let version = 1
    let exportedAt = Date.now
    var providerName: String
    var websiteURL: String?
    var baseURL: String
    var accountName: String
    var loginUsername: String?
    var key: ExportedAPIKey
}

private struct ExportedProvider: Encodable {
    var metadata: RelayProvider
    var accounts: [ExportedAccount]

    private enum CodingKeys: String, CodingKey { case accounts }

    func encode(to encoder: Encoder) throws {
        try metadata.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(accounts, forKey: .accounts)
    }
}

private struct ExportedAccount: Encodable {
    var metadata: ProviderAccount
    var loginPassword: String?
    var githubPassword: String?
    var githubTOTPSecret: String?
    var keys: [ExportedAPIKey]

    private enum CodingKeys: String, CodingKey {
        case loginPassword, githubPassword, githubTOTPSecret, keys
    }

    func encode(to encoder: Encoder) throws {
        try metadata.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(loginPassword, forKey: .loginPassword)
        try container.encode(githubPassword, forKey: .githubPassword)
        try container.encode(githubTOTPSecret, forKey: .githubTOTPSecret)
        try container.encode(keys, forKey: .keys)
    }
}

private struct ExportedAPIKey: Encodable {
    var metadata: APIKeyEntry
    var apiKey: String?

    private enum CodingKeys: String, CodingKey { case apiKey }

    func encode(to encoder: Encoder) throws {
        try metadata.encode(to: encoder)
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(apiKey, forKey: .apiKey)
    }
}
