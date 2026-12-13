import Foundation
import XCTest
@testable import APIAccountHub

final class AccountDataExportTests: XCTestCase {
    @MainActor
    func testSingleKeyExportKeepsOtherKeysAndPasswordsOut() throws {
        let firstKey = APIKeyEntry(name: "选中 Key")
        let secondKey = APIKeyEntry(name: "其他 Key")
        let account = ProviderAccount(name: "主账号", loginUsername: "fixture-user", keys: [firstKey, secondKey])
        let provider = RelayProvider(
            name: "测试站点", baseURL: "https://api.example/v1", websiteURL: "https://portal.example", accounts: [account]
        )
        let vault = ExportTestVault(values: [
            firstKey.keychainAccount: "selected-key-fixture",
            secondKey.keychainAccount: "unrelated-key-fixture",
            account.loginPasswordKeychainAccount: "password-fixture",
            account.agentRouterGitHubPasswordVaultAccount: "github-password-fixture"
        ])
        let store = AccountStore(metadataStore: ExportTestMetadata(providers: [provider]), secretVault: vault)
        vault.readAccounts = []
        let data = try store.exportAPIKey(id: firstKey.id)
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let key = try XCTUnwrap(document["key"] as? [String: Any])

        XCTAssertEqual(document["baseURL"] as? String, provider.baseURL)
        XCTAssertEqual(document["accountName"] as? String, account.name)
        XCTAssertEqual(key["apiKey"] as? String, "selected-key-fixture")
        XCTAssertEqual(vault.readAccounts, [firstKey.keychainAccount])
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("unrelated-key-fixture"))
        XCTAssertFalse(text.contains("password-fixture"))
        XCTAssertFalse(text.contains(secondKey.id.uuidString))
    }

    func testAllInformationPreservesMetadataAndNestedCredentials() throws {
        let date = Date(timeIntervalSince1970: 1_800_000_000)
        let key = APIKeyEntry(name: "Key", isEnabled: false, availableModels: ["model-a"], createdAt: date)
        let account = ProviderAccount(
            name: "账号", loginUsername: "user", keys: [key], balance: "25.5", balanceUnit: "CNY",
            syncedModels: ["model-b"], lastSyncedAt: date, checkInSettings: AccountCheckInSettings(),
            checkInRecord: AccountCheckInRecord(attemptedAt: date, status: .needsLogin),
            agentRouterGitHubSettings: AgentRouterGitHubSettings(isEnabled: true, username: "github-user"),
            createdAt: date
        )
        let providers = [
            RelayProvider(
                name: "站点 A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [account],
                syncSettings: PortalSyncSettings(keysEndpoint: "/api/token/"), createdAt: date
            ),
            RelayProvider(name: "站点 B", baseURL: "https://b.example/v1", createdAt: date)
        ]
        let credentials = [
            account.loginPasswordKeychainAccount: "login-fixture",
            account.agentRouterGitHubPasswordVaultAccount: "github-fixture",
            account.agentRouterGitHubTOTPVaultAccount: "totp-fixture",
            key.keychainAccount: "key-fixture"
        ]
        let communitySites = [CommunitySite(
            invitationURL: "https://community.example/join?code=fixture",
            apiBaseURL: "https://api.community.example/v1",
            createdAt: date
        )]
        let data = try AccountDataExport.allInformation(
            providers: providers,
            communitySites: communitySites
        ) { credentials[$0] }
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let exportedCommunitySites = try XCTUnwrap(document["communitySites"] as? [[String: Any]])
        XCTAssertEqual(exportedCommunitySites.first?["invitationURL"] as? String, communitySites[0].invitationURL)
        XCTAssertEqual(exportedCommunitySites.first?["apiBaseURL"] as? String, communitySites[0].apiBaseURL)
        let exportedProviders = try XCTUnwrap(document["providers"] as? [[String: Any]])
        let accounts = try XCTUnwrap(exportedProviders[0]["accounts"] as? [[String: Any]])
        XCTAssertEqual(accounts[0]["loginPassword"] as? String, "login-fixture")
        XCTAssertEqual(accounts[0]["githubPassword"] as? String, "github-fixture")
        XCTAssertEqual(accounts[0]["githubTOTPSecret"] as? String, "totp-fixture")
        let keys = try XCTUnwrap(accounts[0]["keys"] as? [[String: Any]])
        XCTAssertEqual(keys[0]["apiKey"] as? String, "key-fixture")

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let metadata = try decoder.decode([RelayProvider].self, from: JSONSerialization.data(withJSONObject: exportedProviders))
        XCTAssertEqual(metadata, providers)
    }

    @MainActor
    func testMissingAndUnreadableSecretsAreHandledExplicitly() throws {
        let key = APIKeyEntry(name: "缺失 Key")
        let account = ProviderAccount(name: "账号", keys: [key])
        let provider = RelayProvider(name: "站点", baseURL: "https://api.example/v1", accounts: [account])
        let vault = ExportTestVault(values: [:])
        let store = AccountStore(metadataStore: ExportTestMetadata(providers: [provider]), secretVault: vault)
        XCTAssertThrowsError(try store.exportAPIKey(id: key.id))
        XCTAssertThrowsError(try store.exportAPIKey(id: UUID()))

        let data = try store.exportAllInformation()
        let document = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let providers = try XCTUnwrap(document["providers"] as? [[String: Any]])
        let accounts = try XCTUnwrap(providers[0]["accounts"] as? [[String: Any]])
        let keys = try XCTUnwrap(accounts[0]["keys"] as? [[String: Any]])
        XCTAssertTrue(keys[0]["apiKey"] is NSNull)
        XCTAssertTrue(accounts[0]["loginPassword"] is NSNull)

        vault.failReads = true
        XCTAssertThrowsError(try store.exportAllInformation())
    }

    func testExportPreservesSpecialCharactersAndWritesOwnerOnlyFiles() throws {
        let key = APIKeyEntry(name: "测试 Key")
        let account = ProviderAccount(name: "账号", keys: [key])
        let provider = RelayProvider(name: "站点", baseURL: "https://api.example/v1", accounts: [account])
        let secret = "fixture-引号\"-换行\n-反斜线\\"
        let data = try AccountDataExport.singleAPIKey(provider: provider, account: account, key: key, secret: secret)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let exportedKey = try XCTUnwrap(object["key"] as? [String: Any])
        XCTAssertEqual(exportedKey["apiKey"] as? String, secret)

        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("iapi-export-tests-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("export.json")
        try Data("old contents".utf8).write(to: url)
        try AccountDataExport.write(data, to: url)
        XCTAssertEqual(try Data(contentsOf: url), data)
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["export.json"])
    }
}

private final class ExportTestMetadata: ProviderMetadataStore {
    var providers: [RelayProvider]
    init(providers: [RelayProvider]) { self.providers = providers }
    func load() throws -> [RelayProvider] { providers }
    func save(_ providers: [RelayProvider]) throws { self.providers = providers }
}

private final class ExportTestVault: SecretVault {
    var values: [String: String]
    var readAccounts: [String] = []
    var failReads = false
    init(values: [String: String]) { self.values = values }
    func read(account: String) throws -> String? {
        if failReads { throw CocoaError(.fileReadNoPermission) }
        readAccounts.append(account)
        return values[account]
    }
    func save(_ secret: String, account: String) throws { values[account] = secret }
    func remove(account: String) throws { values[account] = nil }
}
