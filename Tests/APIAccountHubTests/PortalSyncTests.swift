import Foundation
import XCTest
@testable import APIAccountHub

@MainActor
final class PortalSyncTests: XCTestCase {
    func testAgentRouterQuotaUsesPublishedConversionRatio() throws {
        let status: [String: Any] = [
            "success": true,
            "data": ["quota_per_unit": 500_000, "display_in_currency": true]
        ]
        let conversion = try XCTUnwrap(PortalQuotaConversion(response: status))
        let response: [String: Any] = ["success": true, "data": ["quota": 12_375_000]]

        let balance = PortalSyncService.automaticBalance(response, conversion: conversion)

        XCTAssertEqual(balance?.value, "24.75")
        XCTAssertEqual(balance?.unit, "USD")
        XCTAssertEqual(
            PortalSyncService.automaticBalance(["data": ["quota": ["amount": "12375000"]]], conversion: conversion)?.value,
            "24.75"
        )
        XCTAssertEqual(PortalSyncService.automaticBalance(response)?.value, "12375000")
        XCTAssertEqual(PortalSyncService.automaticBalance(response)?.unit, "额度")
        XCTAssertEqual(
            PortalSyncService.automaticBalance(["data": ["quota": 0]], conversion: conversion)?.value,
            "0"
        )
        XCTAssertEqual(
            PortalSyncService.automaticBalance(["data": ["balance": 24.75, "currency": "USD"]], conversion: conversion)?.value,
            "24.75"
        )
        for ratio in [0, -1, true, "NaN", "Infinity"] as [Any] {
            XCTAssertNil(PortalQuotaConversion(response: [
                "success": true, "data": ["quota_per_unit": ratio, "display_in_currency": true]
            ]))
        }
        XCTAssertNil(PortalQuotaConversion(response: [
            "success": true, "data": ["quota_per_unit": 500_000, "display_in_currency": false]
        ]))
    }

    func testNewAPITokenPrefixIsAppliedOnlyToKnownTokenEndpoints() throws {
        let body = #"{"success":true,"data":[{"name":"官网名称","key":"test-token"}]}"#
        let payload = PortalSyncService.automaticPayload(from: [
            "keys.captured.000": BrowserResponse(status: 200, body: body, path: "/api/token/?p=1")
        ], discoveredManagementPages: [])

        XCTAssertEqual(payload.keys?.first?.secret, "sk-test-token")
        XCTAssertEqual(payload.keys?.first?.usesNewAPITokenFormat, true)
        let custom = PortalSyncService.automaticPayload(from: [
            "keys.captured.000": BrowserResponse(status: 200, body: body, path: "/api/v1/keys")
        ], discoveredManagementPages: [])
        XCTAssertEqual(custom.keys?.first?.secret, "test-token")
        XCTAssertEqual(RemoteAPIKey.normalizedSecret(" sk-test-token\n", usesNewAPITokenFormat: true), "sk-test-token")
    }

    func testJarvisCompatibleCapturedEndpointsSyncKeysBalanceAndModels() {
        let payload = PortalSyncService.automaticPayload(from: [
            "keys.captured.000": BrowserResponse(
                status: 200,
                body: #"{"code":0,"data":[{"name":"主要","key":"synthetic-portal-key"}]}"#,
                path: "/api/v1/keys"
            ),
            "balance.captured-profile.000": BrowserResponse(
                status: 200,
                body: #"{"code":0,"data":{"balance":12.5,"currency":"USD"}}"#,
                path: "/api/v1/user/profile"
            ),
            "models.captured.000": BrowserResponse(
                status: 200,
                body: #"{"code":0,"data":{"groups":[{"models":[{"id":"model-one"}]}]}}"#,
                path: "/api/v1/model-plaza"
            )
        ], discoveredManagementPages: [])

        XCTAssertEqual(payload.keys?.first?.secret, "synthetic-portal-key")
        XCTAssertEqual(payload.balance?.value, "12.5")
        XCTAssertEqual(payload.balance?.unit, "USD")
        XCTAssertEqual(payload.models, ["model-one"])
    }

    func testSyncUpdatesExistingManualKeyAndMergesPrefixDuplicates() throws {
        let metadata = SyncMetadataStore()
        let vault = SyncSecretVault()
        let store = AccountStore(metadataStore: metadata, secretVault: vault)
        let providerID = try store.addProvider(name: "AgentRouter", baseURL: "https://agentrouter.org/v1", websiteURL: "https://agentrouter.org")
        let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)
        try store.addKey(providerID: providerID, accountID: accountID, name: "本地名称", secret: " sk-test-token\n")
        try store.addKey(providerID: providerID, accountID: accountID, name: "历史重复项", secret: "test-token")
        let original = try XCTUnwrap(store.providers.first?.accounts.first?.keys.first)
        let duplicate = try XCTUnwrap(store.providers.first?.accounts.first?.keys.last)
        try store.setKeyEnabled(providerID: providerID, accountID: accountID, keyID: original.id, isEnabled: false)
        let payload = PortalSyncPayload(keys: [
            RemoteAPIKey(name: "官网名称", secret: "test-token", usesNewAPITokenFormat: true),
            RemoteAPIKey(name: "重复响应", secret: "sk-test-token", usesNewAPITokenFormat: true)
        ])

        let changes = try store.applyPortalSync(payload, providerID: providerID, accountID: accountID)
        let keys = try XCTUnwrap(store.providers.first?.accounts.first?.keys)

        XCTAssertEqual(keys.count, 1)
        XCTAssertEqual(keys.first?.id, original.id)
        XCTAssertEqual(keys.first?.name, "官网名称")
        XCTAssertEqual(keys.first?.isEnabled, false)
        XCTAssertEqual(keys.first?.createdAt, original.createdAt)
        XCTAssertEqual(keys.first?.portalSyncStatus, .synced)
        XCTAssertEqual(try store.secret(for: original.id), "sk-test-token")
        XCTAssertNil(try vault.read(account: duplicate.keychainAccount))
        XCTAssertEqual(changes?.added, 0)
        XCTAssertEqual(changes?.merged, 1)
        XCTAssertEqual(try store.applyPortalSync(payload, providerID: providerID, accountID: accountID)?.added, 0)
        XCTAssertEqual(store.providers.first?.accounts.first?.keys.count, 1)
    }

    func testSameNameWithDifferentSecretAndOtherAccountsRemainIndependent() throws {
        let store = AccountStore(metadataStore: SyncMetadataStore(), secretVault: SyncSecretVault())
        let providerID = try store.addProvider(name: "示例", baseURL: "https://example.test/v1", websiteURL: "https://example.test")
        let accountID = try store.addAccount(providerID: providerID, name: "账号一", loginUsername: nil, loginPassword: nil)
        let otherID = try store.addAccount(providerID: providerID, name: "账号二", loginUsername: nil, loginPassword: nil)
        try store.addKey(providerID: providerID, accountID: accountID, name: "同名", secret: "first-token")
        try store.addKey(providerID: providerID, accountID: otherID, name: "其他账号", secret: "second-token")
        let otherAccount = store.providers.first?.accounts.last

        let changes = try store.applyPortalSync(
            PortalSyncPayload(keys: [RemoteAPIKey(name: "同名", secret: "second-token")]),
            providerID: providerID, accountID: accountID
        )

        XCTAssertEqual(changes?.added, 1)
        XCTAssertEqual(store.providers.first?.accounts.first?.keys.count, 2)
        XCTAssertEqual(store.providers.first?.accounts.last, otherAccount)
    }

    func testMetadataFailureRestoresMergedAndReplacedCredentials() throws {
        let metadata = SyncMetadataStore()
        let vault = SyncSecretVault()
        let store = AccountStore(metadataStore: metadata, secretVault: vault)
        let providerID = try store.addProvider(name: "示例", baseURL: "https://example.test/v1", websiteURL: "https://example.test")
        let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)
        try store.addKey(providerID: providerID, accountID: accountID, name: "原名称", secret: "test-token")
        try store.addKey(providerID: providerID, accountID: accountID, name: "重复项", secret: "sk-test-token")
        let previousProviders = store.providers
        let previousValues = vault.values
        metadata.failSaves = true

        XCTAssertThrowsError(try store.applyPortalSync(PortalSyncPayload(keys: [
            RemoteAPIKey(name: "更新名称", secret: "test-token", usesNewAPITokenFormat: true),
            RemoteAPIKey(name: "新增", secret: "another-token", usesNewAPITokenFormat: true)
        ]), providerID: providerID, accountID: accountID))

        XCTAssertEqual(store.providers, previousProviders)
        XCTAssertEqual(vault.values, previousValues)
    }
}

private final class SyncMetadataStore: ProviderMetadataStore {
    var providers: [RelayProvider] = []
    var failSaves = false

    func load() throws -> [RelayProvider] { providers }

    func save(_ providers: [RelayProvider]) throws {
        if failSaves { throw CocoaError(.fileWriteUnknown) }
        self.providers = providers
    }
}

private final class SyncSecretVault: SecretVault {
    var values: [String: String] = [:]

    func read(account: String) throws -> String? { values[account] }
    func save(_ secret: String, account: String) throws { values[account] = secret }
    func remove(account: String) throws { values[account] = nil }
}
