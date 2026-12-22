import Foundation
import XCTest
@testable import APIAccountHub

final class AccountStoreTests: XCTestCase {
    @MainActor
    func testAnnouncementsRefreshOnStartupAndEveryThirtyMinutesWhileRetainingLastGoodContent() async throws {
        let suiteName = "APIAccountHubAnnouncementTests-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let account = ProviderAccount(name: "测试账号")
        let provider = RelayProvider(
            name: "测试站点",
            baseURL: "https://api.example.com/v1",
            websiteURL: "https://portal.example.com",
            accounts: [account]
        )
        let service = TestPortalAnnouncementFetcher(replies: [
            PortalAnnouncementReply(
                status: .succeeded,
                items: [SiteAnnouncement(id: "notice-1", title: "维护通知", content: "今晚维护", publishedAt: nil)],
                message: ""
            ),
            PortalAnnouncementReply(status: .failed, items: [], message: "网络不可用")
        ])
        let store = AccountStore(
            metadataStore: MemoryMetadataStore(providers: [provider]),
            secretVault: MemorySecretVault(),
            announcementService: service,
            announcementCache: SiteAnnouncementCache(defaults: defaults)
        )
        let now = Date.now

        await store.refreshAnnouncementsIfDue(now: now)

        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(store.visibleAnnouncementFeeds.first?.items.first?.title, "维护通知")
        await store.refreshAnnouncementsIfDue(now: now.addingTimeInterval(29 * 60))
        XCTAssertEqual(service.calls, 1)

        await store.refreshAnnouncementsIfDue(now: now.addingTimeInterval(31 * 60))

        XCTAssertEqual(service.calls, 2)
        XCTAssertEqual(store.visibleAnnouncementFeeds.first?.status, .failed)
        XCTAssertEqual(store.visibleAnnouncementFeeds.first?.items.first?.content, "今晚维护")
        XCTAssertEqual(SiteAnnouncementCache(defaults: defaults).load(for: [provider]).first?.items.first?.id, "notice-1")
    }

    @MainActor
    private func makeCommunitySiteCatalogService() -> CommunitySiteCatalogService {
        let suiteName = "APIAccountHubTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return CommunitySiteCatalogService(defaults: defaults)
    }

    func testNewProviderRequiresOfficialWebsite() async throws {
        try await MainActor.run {
            let store = AccountStore(metadataStore: MemoryMetadataStore(), secretVault: MemorySecretVault())

            XCTAssertThrowsError(
                try store.addProvider(
                    name: "示例服务",
                    baseURL: "https://api.example.com/v1",
                    websiteURL: nil
                )
            )
            XCTAssertTrue(store.providers.isEmpty)
        }
    }

    @MainActor
    func testAccountAutoLoginDefaultsOffAndPersistsAsAnAccountSetting() throws {
        let store = AccountStore(metadataStore: MemoryMetadataStore(), secretVault: MemorySecretVault())
        let providerID = try store.addProvider(
            name: "吾爱破解-aiAPI",
            baseURL: "https://aiapi.52pojie.xyz/v1",
            websiteURL: "https://aiapi.52pojie.xyz"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "测试账号",
            loginUsername: "synthetic-user",
            loginPassword: nil
        )
        XCTAssertEqual(store.providers.first?.accounts.first?.autoLoginEnabled, false)

        try store.updateAccount(
            providerID: providerID,
            accountID: accountID,
            name: "测试账号",
            loginUsername: "synthetic-user",
            autoLoginEnabled: true
        )
        XCTAssertEqual(store.providers.first?.accounts.first?.autoLoginEnabled, true)
    }

    @MainActor
    func testBuiltInCommunitySiteCatalogCreatesProviderWithoutChangingCatalog() throws {
        let metadata = MemoryMetadataStore()
        let store = AccountStore(
            metadataStore: metadata,
            secretVault: MemorySecretVault(),
            communitySiteCatalogService: makeCommunitySiteCatalogService()
        )

        XCTAssertEqual(store.communitySites, CommunitySiteCatalog.sites)
        XCTAssertEqual(store.communitySites.map(\.invitationURL), [
            "https://xingchiapi.com/",
            "https://agentrouter.org/",
            "https://apifuli.com/",
            "https://openminds.one/",
            "https://aiapi.52pojie.xyz/sign-up?aff=CYIQ",
            "https://jarvisai.to/register?aff=U2PFGCFY7TPZ"
        ])
        let site = try XCTUnwrap(store.communitySites.first)

        let providerID = try store.createProvider(fromCommunitySiteID: site.id)
        let provider = try XCTUnwrap(store.providers.first(where: { $0.id == providerID }))
        XCTAssertEqual(provider.name, "星驰 API")
        XCTAssertEqual(provider.websiteURL, "https://xingchiapi.com")
        XCTAssertEqual(provider.baseURL, "https://api.xingchiapi.com")
        XCTAssertTrue(provider.accounts.isEmpty)
        XCTAssertEqual(store.communitySites, CommunitySiteCatalog.sites)
        XCTAssertEqual(store.providers, [provider])
        XCTAssertTrue(metadata.communitySites.isEmpty)
    }

    @MainActor
    func testBuiltInCommunitySiteCatalogIgnoresLegacyLocalEntries() throws {
        let directoryURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("APIAccountHubCommunitySites-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let repository = MetadataRepository(directoryURL: directoryURL)
        let legacySite = CommunitySite(
            invitationURL: "https://community.example/invite?id=fixture",
            apiBaseURL: "https://api.community.example/v1"
        )
        try repository.saveCommunitySites([legacySite])

        let catalogService = makeCommunitySiteCatalogService()
        let store = AccountStore(
            metadataStore: repository,
            secretVault: MemorySecretVault(),
            communitySiteCatalogService: catalogService
        )
        let fileURL = directoryURL.appendingPathComponent("community-sites.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertEqual(try repository.loadCommunitySites(), [legacySite])
        XCTAssertEqual(store.communitySites, CommunitySiteCatalog.sites)

        let reloaded = AccountStore(
            metadataStore: repository,
            secretVault: MemorySecretVault(),
            communitySiteCatalogService: catalogService
        )
        XCTAssertEqual(reloaded.communitySites, CommunitySiteCatalog.sites)
    }

    func testPortalSyncSettingsAreStoredAndRejectExternalHosts() async throws {
        try await MainActor.run {
            let store = AccountStore(metadataStore: MemoryMetadataStore(), secretVault: MemorySecretVault())
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com/v1",
                websiteURL: "https://portal.example.com"
            )
            let settings = PortalSyncSettings(
                keysEndpoint: "/api/token/",
                balanceEndpoint: "/api/user/self",
                modelsEndpoint: "/api/models"
            )

            try store.updatePortalSyncSettings(providerID: providerID, settings: settings)

            XCTAssertEqual(store.providers.first?.syncSettings, settings)
            XCTAssertThrowsError(
                try store.updatePortalSyncSettings(
                    providerID: providerID,
                    settings: PortalSyncSettings(balanceEndpoint: "https://other.example/api/balance")
                )
            )
            XCTAssertEqual(store.providers.first?.syncSettings, settings)
        }
    }

    func testAPIKeyValueIsKeptOutOfMetadataFile() async throws {
        try await MainActor.run {
            let directoryURL = FileManager.default.temporaryDirectory
                .appendingPathComponent("APIAccountHubTests-\(UUID().uuidString)", isDirectory: true)
            defer { try? FileManager.default.removeItem(at: directoryURL) }

            let repository = MetadataRepository(directoryURL: directoryURL)
            let vault = MemorySecretVault()
            let store = AccountStore(metadataStore: repository, secretVault: vault)
            let secret = "dummy-test-secret"
            let providerID = try store.addProvider(
                name: "示例中转站",
                baseURL: "https://relay.example.com/v1",
                websiteURL: "https://relay.example.com"
            )
            let accountID = try store.addAccount(
                providerID: providerID,
                name: "主账号",
                loginUsername: "user@example.com",
                loginPassword: "dummy-login-password"
            )
            try store.addKey(providerID: providerID, accountID: accountID, name: "生产环境", secret: secret)

            let key = try XCTUnwrap(store.providers.first?.accounts.first?.keys.first)
            let metadataURL = directoryURL.appendingPathComponent("providers.json")
            let metadata = try String(contentsOf: metadataURL, encoding: .utf8)

            XCTAssertEqual(try vault.read(account: key.keychainAccount), secret)
            XCTAssertEqual(try store.loginPassword(for: accountID), "dummy-login-password")
            XCTAssertTrue(metadata.contains("示例中转站"))
            XCTAssertFalse(metadata.contains(secret))
            XCTAssertFalse(metadata.contains("dummy-login-password"))
        }
    }

    func testMultipleAccountsCanKeepIndependentKeysAndPasswords() async throws {
        try await MainActor.run {
            let vault = MemorySecretVault()
            let store = AccountStore(
                metadataStore: MemoryMetadataStore(),
                secretVault: vault
            )
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com/v1",
                websiteURL: "https://example.com"
            )
            let firstAccountID = try store.addAccount(
                providerID: providerID,
                name: "个人账号",
                loginUsername: "user@example.com",
                loginPassword: "first-password"
            )
            let secondAccountID = try store.addAccount(
                providerID: providerID,
                name: "团队账号",
                loginUsername: "team@example.com",
                loginPassword: "second-password"
            )
            try store.addKey(providerID: providerID, accountID: firstAccountID, name: "个人 Key 1", secret: "first-key-1")
            try store.addKey(providerID: providerID, accountID: firstAccountID, name: "个人 Key 2", secret: "first-key-2")
            try store.addKey(providerID: providerID, accountID: secondAccountID, name: "团队 Key", secret: "second-key")

            let provider = try XCTUnwrap(store.providers.first)
            XCTAssertEqual(provider.accounts.count, 2)
            XCTAssertEqual(provider.accounts[0].keys.count, 2)
            XCTAssertEqual(provider.accounts[1].keys.count, 1)
            XCTAssertEqual(try store.loginPassword(for: firstAccountID), "first-password")
            XCTAssertEqual(try store.loginPassword(for: secondAccountID), "second-password")
            XCTAssertEqual(try store.secret(for: provider.accounts[0].keys[1].id), "first-key-2")
            XCTAssertEqual(try store.secret(for: provider.accounts[1].keys[0].id), "second-key")
        }
    }

    func testMultipleProvidersKeepIndependentAddressesAccountsAndKeys() async throws {
        try await MainActor.run {
            let store = AccountStore(
                metadataStore: MemoryMetadataStore(),
                secretVault: MemorySecretVault()
            )
            let firstProviderID = try store.addProvider(
                name: "平台 A",
                baseURL: "https://api-a.example.com/v1",
                websiteURL: "https://portal-a.example.com"
            )
            let secondProviderID = try store.addProvider(
                name: "平台 B",
                baseURL: "https://api-b.example.com/v1",
                websiteURL: "https://portal-b.example.com"
            )
            let firstAccountID = try store.addAccount(
                providerID: firstProviderID,
                name: "平台 A 账号",
                loginUsername: "a@example.com",
                loginPassword: "platform-a-password"
            )
            let secondAccountID = try store.addAccount(
                providerID: secondProviderID,
                name: "平台 B 账号",
                loginUsername: "b@example.com",
                loginPassword: "platform-b-password"
            )
            try store.addKey(
                providerID: firstProviderID,
                accountID: firstAccountID,
                name: "平台 A Key",
                secret: "platform-a-key"
            )
            try store.addKey(
                providerID: secondProviderID,
                accountID: secondAccountID,
                name: "平台 B Key",
                secret: "platform-b-key"
            )

            let firstProvider = try XCTUnwrap(store.providers.first { $0.id == firstProviderID })
            let secondProvider = try XCTUnwrap(store.providers.first { $0.id == secondProviderID })

            XCTAssertEqual(firstProvider.baseURL, "https://api-a.example.com/v1")
            XCTAssertEqual(firstProvider.websiteURL, "https://portal-a.example.com")
            XCTAssertEqual(firstProvider.accounts.map(\.id), [firstAccountID])
            XCTAssertEqual(try store.secret(for: try XCTUnwrap(firstProvider.accounts.first?.keys.first).id), "platform-a-key")

            XCTAssertEqual(secondProvider.baseURL, "https://api-b.example.com/v1")
            XCTAssertEqual(secondProvider.websiteURL, "https://portal-b.example.com")
            XCTAssertEqual(secondProvider.accounts.map(\.id), [secondAccountID])
            XCTAssertEqual(try store.secret(for: try XCTUnwrap(secondProvider.accounts.first?.keys.first).id), "platform-b-key")
        }
    }

    func testAccountCredentialsCanBeUpdatedAndCleared() async throws {
        try await MainActor.run {
            let vault = MemorySecretVault()
            let store = AccountStore(metadataStore: MemoryMetadataStore(), secretVault: vault)
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com/v1",
                websiteURL: "https://example.com"
            )
            let accountID = try store.addAccount(
                providerID: providerID,
                name: "主账号",
                loginUsername: " user@example.com ",
                loginPassword: "original-password"
            )

            var account = try XCTUnwrap(store.providers.first?.accounts.first)
            XCTAssertEqual(account.name, "主账号")
            XCTAssertEqual(account.loginUsername, "user@example.com")
            XCTAssertEqual(try store.loginPassword(for: accountID), "original-password")
            XCTAssertEqual(store.loginPasswordAvailability[accountID], .saved)

            try store.updateAccount(
                providerID: providerID,
                accountID: accountID,
                name: "更新后的账号",
                loginUsername: "next-user",
                loginPassword: "replacement-password"
            )

            account = try XCTUnwrap(store.providers.first?.accounts.first)
            XCTAssertEqual(account.name, "更新后的账号")
            XCTAssertEqual(account.loginUsername, "next-user")
            XCTAssertEqual(try store.loginPassword(for: accountID), "replacement-password")

            try store.updateAccount(
                providerID: providerID,
                accountID: accountID,
                name: account.name,
                loginUsername: account.loginUsername,
                clearLoginPassword: true
            )
            XCTAssertEqual(store.loginPasswordAvailability[accountID], .empty)
            XCTAssertNil(try vault.read(account: account.loginPasswordKeychainAccount))
        }
    }

    func testAgentRouterGitHubCredentialsAreStoredSeparatelyAndRemovedWithAccount() async throws {
        try await MainActor.run {
            let vault = MemorySecretVault()
            let metadata = MemoryMetadataStore()
            let sessionRemover = TestPortalSessionRemover()
            let store = AccountStore(metadataStore: metadata, secretVault: vault, portalSessionRemover: sessionRemover)
            let providerID = try store.addProvider(
                name: "AgentRouter",
                baseURL: "https://agentrouter.org/v1",
                websiteURL: "https://agentrouter.org"
            )
            let settings = AgentRouterGitHubSettings(isEnabled: true, username: "octo@example.com")
            let accountID = try store.addAccount(
                providerID: providerID,
                name: "每日额度",
                loginUsername: nil,
                loginPassword: nil,
                agentRouterGitHubSettings: settings,
                githubPassword: "github-test-password",
                githubTOTPSecret: "JBSW Y3DP-EHPK3PXP===="
            )
            let account = try XCTUnwrap(store.providers.first?.accounts.first)

            XCTAssertEqual(account.agentRouterGitHubSettings, settings)
            XCTAssertEqual(try vault.read(account: account.agentRouterGitHubPasswordVaultAccount), "github-test-password")
            XCTAssertEqual(try vault.read(account: account.agentRouterGitHubTOTPVaultAccount), "JBSWY3DPEHPK3PXP")
            XCTAssertEqual(store.githubPasswordAvailability[accountID], .saved)
            XCTAssertEqual(store.githubTOTPAvailability[accountID], .saved)
            let metadataJSON = String(data: try JSONEncoder().encode(metadata.providers), encoding: .utf8) ?? ""
            XCTAssertTrue(metadataJSON.contains("octo@example.com"))
            XCTAssertFalse(metadataJSON.contains("github-test-password"))
            XCTAssertFalse(metadataJSON.contains("JBSWY3DPEHPK3PXP"))

            try store.updateAccount(
                providerID: providerID,
                accountID: accountID,
                name: account.name,
                loginUsername: nil,
                agentRouterGitHubSettings: AgentRouterGitHubSettings(isEnabled: false, username: "octo@example.com"),
                clearGitHubPassword: true,
                clearGitHubTOTPSecret: true
            )

            XCTAssertNil(try vault.read(account: account.agentRouterGitHubPasswordVaultAccount))
            XCTAssertNil(try vault.read(account: account.agentRouterGitHubTOTPVaultAccount))
            XCTAssertEqual(store.githubPasswordAvailability[accountID], .empty)
            XCTAssertEqual(store.githubTOTPAvailability[accountID], .empty)

            try store.updateAccount(
                providerID: providerID,
                accountID: accountID,
                name: account.name,
                loginUsername: nil,
                githubPassword: "remove-on-delete",
                githubTOTPSecret: "JBSWY3DPEHPK3PXP"
            )
            try store.removeAccount(providerID: providerID, accountID: accountID)
            XCTAssertNil(try vault.read(account: account.agentRouterGitHubPasswordVaultAccount))
            XCTAssertNil(try vault.read(account: account.agentRouterGitHubTOTPVaultAccount))
            XCTAssertEqual(sessionRemover.removedAccountIDs, [accountID])
        }
    }

    func testAccountDeletionRemovesItsCredentialsAndKeys() async throws {
        try await MainActor.run {
            let vault = MemorySecretVault()
            let sessionRemover = TestPortalSessionRemover()
            let store = AccountStore(
                metadataStore: MemoryMetadataStore(),
                secretVault: vault,
                portalSessionRemover: sessionRemover
            )
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com",
                websiteURL: "https://example.com"
            )
            let removedAccountID = try store.addAccount(
                providerID: providerID,
                name: "待删除账号",
                loginUsername: "remove@example.com",
                loginPassword: "remove-password"
            )
            let retainedAccountID = try store.addAccount(
                providerID: providerID,
                name: "保留账号",
                loginUsername: "keep@example.com",
                loginPassword: "keep-password"
            )
            try store.addKey(providerID: providerID, accountID: removedAccountID, name: "待删除 Key", secret: "remove-key")
            try store.addKey(providerID: providerID, accountID: retainedAccountID, name: "保留 Key", secret: "keep-key")

            let removedAccount = try XCTUnwrap(store.providers.first?.accounts.first)
            let removedKey = try XCTUnwrap(removedAccount.keys.first)
            try store.removeAccount(providerID: providerID, accountID: removedAccountID)

            XCTAssertNil(try vault.read(account: removedAccount.loginPasswordKeychainAccount))
            XCTAssertNil(try vault.read(account: removedKey.keychainAccount))
            XCTAssertEqual(try store.loginPassword(for: retainedAccountID), "keep-password")
            XCTAssertEqual(store.providers.first?.accounts.count, 1)
            XCTAssertEqual(store.providers.first?.accounts.first?.keys.count, 1)
            XCTAssertEqual(sessionRemover.removedAccountIDs, [removedAccountID])
        }
    }

    func testAccountDeletionRestoresSecretsIfMetadataSaveFails() async throws {
        try await MainActor.run {
            let metadataStore = MemoryMetadataStore()
            let vault = MemorySecretVault()
            let sessionRemover = TestPortalSessionRemover()
            let store = AccountStore(metadataStore: metadataStore, secretVault: vault, portalSessionRemover: sessionRemover)
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com",
                websiteURL: "https://example.com"
            )
            let accountID = try store.addAccount(
                providerID: providerID,
                name: "主账号",
                loginUsername: "user@example.com",
                loginPassword: "private-password"
            )
            try store.addKey(providerID: providerID, accountID: accountID, name: "主 Key", secret: "private-key")
            let account = try XCTUnwrap(store.providers.first?.accounts.first)
            let key = try XCTUnwrap(account.keys.first)
            metadataStore.failSaves = true

            XCTAssertThrowsError(try store.removeAccount(providerID: providerID, accountID: accountID))
            XCTAssertEqual(try vault.read(account: account.loginPasswordKeychainAccount), "private-password")
            XCTAssertEqual(try vault.read(account: key.keychainAccount), "private-key")
            XCTAssertEqual(store.providers.first?.accounts.first?.id, accountID)
            XCTAssertTrue(sessionRemover.removedAccountIDs.isEmpty)
        }
    }

    func testProviderDeletionRemovesCredentialsFromEveryAccount() async throws {
        try await MainActor.run {
            let vault = MemorySecretVault()
            let sessionRemover = TestPortalSessionRemover()
            let store = AccountStore(
                metadataStore: MemoryMetadataStore(),
                secretVault: vault,
                portalSessionRemover: sessionRemover
            )
            let providerID = try store.addProvider(
                name: "示例服务",
                baseURL: "https://api.example.com",
                websiteURL: "https://example.com"
            )

            for index in 1...2 {
                let accountID = try store.addAccount(
                    providerID: providerID,
                    name: "账号 \(index)",
                    loginUsername: "user\(index)@example.com",
                    loginPassword: "password-\(index)"
                )
                try store.addKey(
                    providerID: providerID,
                    accountID: accountID,
                    name: "Key \(index)",
                    secret: "secret-\(index)"
                )
            }

            let provider = try XCTUnwrap(store.providers.first)
            let removedCredentials = provider.accounts.flatMap { account in
                account.keys.map(\.keychainAccount) + [account.loginPasswordKeychainAccount]
            }
            try store.removeProvider(id: providerID)

            XCTAssertTrue(store.providers.isEmpty)
            for credential in removedCredentials {
                XCTAssertNil(try vault.read(account: credential))
            }
            XCTAssertEqual(Set(sessionRemover.removedAccountIDs), Set(provider.accounts.map(\.id)))
        }
    }

    func testLegacyMetadataMigratesItsCredentialsAndKeysIntoDefaultAccount() async throws {
        let providerID = UUID()
        let keyID = UUID()
        let oldProvider = [
            "id": providerID.uuidString,
            "name": "旧版中转站",
            "baseURL": "https://api.example.com/v1",
            "loginUsername": "legacy@example.com",
            "keys": [[
                "id": keyID.uuidString,
                "name": "旧密钥",
                "isEnabled": true,
                "createdAt": 0.0
            ]],
            "createdAt": 0.0
        ] as [String: Any]
        let data = try JSONSerialization.data(withJSONObject: [oldProvider])

        let providers = try JSONDecoder().decode([RelayProvider].self, from: data)
        let provider = try XCTUnwrap(providers.first)
        let account = try XCTUnwrap(provider.accounts.first)

        XCTAssertEqual(provider.id, providerID)
        XCTAssertEqual(account.id, providerID)
        XCTAssertEqual(account.name, "legacy@example.com")
        XCTAssertEqual(account.loginUsername, "legacy@example.com")
        XCTAssertEqual(account.keys.map(\.id), [keyID])
        XCTAssertEqual(account.loginPasswordKeychainAccount, "provider.\(providerID.uuidString).login-password")

        let migratedData = try JSONEncoder().encode(providers)
        let migratedObject = try XCTUnwrap(
            JSONSerialization.jsonObject(with: migratedData) as? [[String: Any]]
        ).first
        XCTAssertNotNil(migratedObject?["accounts"])
        XCTAssertNil(migratedObject?["keys"])
        XCTAssertNil(migratedObject?["loginUsername"])

        try await MainActor.run {
            let vault = MemorySecretVault()
            try vault.save("legacy-password", account: account.loginPasswordKeychainAccount)
            let store = AccountStore(
                metadataStore: MemoryMetadataStore(providers: providers),
                secretVault: vault
            )
            XCTAssertEqual(store.loginPasswordAvailability[providerID], .saved)
            XCTAssertEqual(try store.loginPassword(for: providerID), "legacy-password")
        }
    }

    func testPreviouslySavedAccountsDecodeWithoutPortalSyncSnapshots() throws {
        let accountID = UUID().uuidString
        let json = """
        [{"id":"\(accountID)","name":"旧账号","keys":[],"createdAt":0}]
        """
        let data = Data(json.utf8)

        let accounts = try JSONDecoder().decode([ProviderAccount].self, from: data)

        XCTAssertEqual(accounts.first?.name, "旧账号")
        XCTAssertEqual(accounts.first?.syncedModels, [])
        XCTAssertNil(accounts.first?.balance)
        XCTAssertNil(accounts.first?.lastSyncedAt)
    }

    func testPreviouslySavedAPIKeysDecodeAsManuallyManaged() throws {
        let keyID = UUID().uuidString
        let json = """
        {"id":"\(keyID)","name":"旧密钥","isEnabled":true,"createdAt":0}
        """
        let key = try JSONDecoder().decode(APIKeyEntry.self, from: Data(json.utf8))

        XCTAssertEqual(key.portalSyncStatus, .manual)
        XCTAssertEqual(key.availableModels, [])
        XCTAssertNil(key.lastConnectionTest)
    }

    @MainActor
    func testEncryptedBackupRestoresMetadataAndAllAssociatedCredentials() async throws {
        let metadata = MemoryMetadataStore()
        let vault = MemorySecretVault()
        let sessionRemover = TestPortalSessionRemover()
        let store = AccountStore(
            metadataStore: metadata,
            secretVault: vault,
            portalSessionRemover: sessionRemover,
            communitySiteCatalogService: makeCommunitySiteCatalogService()
        )
        let password = "backup password 123"
        let providerID = try store.addProvider(
            name: "备份站点",
            baseURL: "https://relay.example.com/v1",
            websiteURL: "https://portal.example.com"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "备份账号",
            loginUsername: "portal-user",
            loginPassword: "portal-password",
            agentRouterGitHubSettings: AgentRouterGitHubSettings(isEnabled: true, username: "github-user"),
            githubPassword: "github-password",
            githubTOTPSecret: "JBSWY3DPEHPK3PXP"
        )
        try store.addKey(providerID: providerID, accountID: accountID, name: "备份 Key", secret: "backup-key-secret")
        let communitySite = try XCTUnwrap(store.communitySites.first)
        let backup = try await store.makeEncryptedBackup(password: password)

        let otherProviderID = try store.addProvider(
            name: "临时站点",
            baseURL: "https://other.example.com/v1",
            websiteURL: "https://other.example.com"
        )
        let otherAccountID = try store.addAccount(
            providerID: otherProviderID,
            name: "临时账号",
            loginUsername: nil,
            loginPassword: nil
        )
        try store.addKey(providerID: otherProviderID, accountID: otherAccountID, name: "临时 Key", secret: "temporary-key-secret")
        let temporaryKey = try XCTUnwrap(store.providers.last?.accounts.first?.keys.first)

        let summary = try await store.restoreEncryptedBackup(backup, password: password)

        XCTAssertEqual(summary, BackupSummary(providers: store.providers, communitySites: CommunitySiteCatalog.sites))
        XCTAssertEqual(store.providers.count, 1)
        XCTAssertEqual(store.communitySites, CommunitySiteCatalog.sites)
        XCTAssertEqual(communitySite.id, CommunitySiteCatalog.sites[0].id)
        XCTAssertEqual(store.providers.first?.name, "备份站点")
        XCTAssertEqual(try store.loginPassword(for: accountID), "portal-password")
        XCTAssertEqual(try store.secret(for: try XCTUnwrap(store.providers.first?.accounts.first?.keys.first?.id)), "backup-key-secret")
        XCTAssertEqual(try vault.read(account: "provider.\(accountID.uuidString).agentrouter.github-password"), "github-password")
        XCTAssertEqual(try vault.read(account: "provider.\(accountID.uuidString).agentrouter.github-totp"), "JBSWY3DPEHPK3PXP")
        XCTAssertNil(try vault.read(account: temporaryKey.keychainAccount))
        XCTAssertEqual(metadata.providers, store.providers)
        XCTAssertTrue(metadata.communitySites.isEmpty)
        XCTAssertEqual(Set(sessionRemover.removedAccountIDs), Set([accountID, otherAccountID]))
    }

    @MainActor
    func testEncryptedBackupRestoreRollsBackCredentialsWhenMetadataSaveFails() async throws {
        let metadata = MemoryMetadataStore()
        let vault = MemorySecretVault()
        let store = AccountStore(metadataStore: metadata, secretVault: vault)
        let providerID = try store.addProvider(
            name: "当前站点",
            baseURL: "https://current.example.com/v1",
            websiteURL: "https://current.example.com"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "当前账号",
            loginUsername: "current-user",
            loginPassword: "current-password"
        )
        try store.addKey(providerID: providerID, accountID: accountID, name: "当前 Key", secret: "current-secret")
        let previousProviders = store.providers

        let replacementKey = APIKeyEntry(name: "备份 Key")
        let replacementAccount = ProviderAccount(
            name: "备份账号",
            keys: [replacementKey]
        )
        let replacementProvider = RelayProvider(
            name: "备份站点",
            baseURL: "https://backup.example.com/v1",
            websiteURL: "https://backup.example.com",
            accounts: [replacementAccount]
        )
        let password = "backup password 123"
        let backup = try BackupArchive.encrypt(
            AccountHubBackupSnapshot(
                version: 1,
                createdAt: .now,
                providers: [replacementProvider],
                credentials: [BackupCredential(account: replacementKey.keychainAccount, value: "replacement-secret")]
            ),
            password: password
        )
        metadata.failSaves = true

        do {
            _ = try await store.restoreEncryptedBackup(backup, password: password)
            XCTFail("Expected the metadata save to fail")
        } catch {}

        XCTAssertEqual(store.providers, previousProviders)
        XCTAssertEqual(try store.loginPassword(for: accountID), "current-password")
        XCTAssertEqual(try store.secret(for: try XCTUnwrap(previousProviders.first?.accounts.first?.keys.first?.id)), "current-secret")
        XCTAssertNil(try vault.read(account: replacementKey.keychainAccount))
    }
}

private final class MemoryMetadataStore: ProviderMetadataStore {
    private(set) var providers: [RelayProvider] = []
    private(set) var communitySites: [CommunitySite] = []
    var failSaves = false

    init(providers: [RelayProvider] = []) {
        self.providers = providers
    }

    func load() throws -> [RelayProvider] {
        providers
    }

    func save(_ providers: [RelayProvider]) throws {
        if failSaves {
            throw MetadataStoreError.saveFailed
        }
        self.providers = providers
    }

    func loadCommunitySites() throws -> [CommunitySite] { communitySites }

    func saveCommunitySites(_ sites: [CommunitySite]) throws {
        if failSaves { throw MetadataStoreError.saveFailed }
        communitySites = sites
    }
}

private enum MetadataStoreError: Error {
    case saveFailed
}

@MainActor
private final class TestPortalSessionRemover: PortalSessionRemoving {
    private(set) var removedAccountIDs: [UUID] = []

    func remove(accountID: UUID, completion: @escaping (String?) -> Void) {
        removedAccountIDs.append(accountID)
        completion(nil)
    }
}

@MainActor
private final class TestPortalAnnouncementFetcher: PortalAnnouncementFetching {
    private var replies: [PortalAnnouncementReply]
    private(set) var calls = 0

    init(replies: [PortalAnnouncementReply]) {
        self.replies = replies
    }

    func fetch(websiteURL: String, accountID: UUID?) async throws -> PortalAnnouncementReply {
        calls += 1
        return replies.isEmpty
            ? PortalAnnouncementReply(status: .failed, items: [], message: "无更多测试结果")
            : replies.removeFirst()
    }
}

private final class MemorySecretVault: SecretVault {
    private var values: [String: String] = [:]

    func read(account: String) throws -> String? {
        values[account]
    }

    func save(_ secret: String, account: String) throws {
        values[account] = secret
    }

    func remove(account: String) throws {
        values.removeValue(forKey: account)
    }
}
