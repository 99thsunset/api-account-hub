import Foundation
import WebKit
import XCTest
@testable import APIAccountHub

final class BatchCheckInTests: XCTestCase {
    @MainActor
    func testBatchDoesNotLosePendingStatusWhenVerificationFails() async throws {
        let pending = ProviderAccount(name: "待核验", checkInRecord: AccountCheckInRecord(attemptedAt: .now, status: .uncertain))
        let next = ProviderAccount(name: "新任务")
        let provider = RelayProvider(name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [pending, next])
        let service = BatchTestService()
        service.failAccountIDs = [pending.id]
        let store = AccountStore(
            metadataStore: BatchTestMetadata(providers: [provider]), secretVault: BatchTestVault(), checkInService: service
        )
        try store.startBatchCheckIn(accountIDs: [pending.id, next.id])
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }
        XCTAssertEqual(service.verifications, [true, false])
        XCTAssertEqual(store.providers[0].accounts[0].checkInRecord?.status, .uncertain)
        XCTAssertTrue(store.providers[0].accounts[1].checkInRecord?.completedToday() == true)
        XCTAssertTrue(store.checkingInAccountIDs.isEmpty)
    }

    @MainActor
    func testBatchRelogsOnlySelectedAgentRouterAccountsAndSkipsConfirmedClaims() async throws {
        let pending = AccountCheckInRecord(attemptedAt: .now, status: .uncertain)
        let retry = ProviderAccount(name: "待重新登录", checkInRecord: pending)
        let verify = ProviderAccount(name: "仅核验", checkInRecord: pending)
        let completed = ProviderAccount(
            name: "今日已领取", checkInRecord: AccountCheckInRecord(attemptedAt: .now, completedAt: .now, status: .succeeded)
        )
        let other = ProviderAccount(name: "其他站点待核验", checkInRecord: pending)
        let service = BatchTestService()
        service.statuses[verify.id] = .uncertain
        service.statuses[other.id] = .uncertain
        let store = AccountStore(metadataStore: BatchTestMetadata(providers: [
            RelayProvider(name: "AgentRouter", baseURL: "https://agentrouter.org/v1", websiteURL: "https://agentrouter.org",
                          accounts: [retry, verify, completed]),
            RelayProvider(name: "其他站点", baseURL: "https://other.example/v1", websiteURL: "https://other.example", accounts: [other])
        ]), secretVault: BatchTestVault(), checkInService: service)

        try store.startBatchCheckIn(accountIDs: [retry.id, verify.id, completed.id, other.id],
                                    retryUnconfirmedAccountIDs: [retry.id, completed.id, other.id])
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }

        XCTAssertEqual(service.accountIDs, [retry.id, verify.id, other.id])
        XCTAssertEqual(service.verifications, [false, true, true])
        XCTAssertEqual(service.oauthAccountIDs, [retry.id])
        XCTAssertEqual(store.batchCheckInProgress?.items.map(\.state),
                       [.completed(.succeeded), .completed(.uncertain), .completed(.alreadyCompleted), .completed(.uncertain)])
    }

    @MainActor
    func testBatchUsesSelectedAccountsAcrossSitesAndSkipsCompletedAccounts() async throws {
        let first = ProviderAccount(name: "站点 A 账号")
        let completed = ProviderAccount(
            name: "已签到账号", checkInRecord: AccountCheckInRecord(attemptedAt: .now, completedAt: .now, status: .succeeded)
        )
        let unselected = ProviderAccount(name: "未选择账号")
        let needsLogin = ProviderAccount(name: "需要登录")
        let failed = ProviderAccount(name: "网络失败")
        let metadata = BatchTestMetadata(providers: [
            RelayProvider(name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [first, completed, unselected]),
            RelayProvider(name: "B", baseURL: "https://b.example/v1", websiteURL: "https://b.example", accounts: [failed, needsLogin])
        ])
        let service = BatchTestService()
        service.failAccountIDs = [failed.id]
        service.statuses[needsLogin.id] = .needsLogin
        let store = AccountStore(metadataStore: metadata, secretVault: BatchTestVault(), checkInService: service)

        try store.startBatchCheckIn(accountIDs: [first.id, completed.id, failed.id, needsLogin.id])
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }

        XCTAssertEqual(service.accountIDs, [first.id, failed.id, needsLogin.id])
        XCTAssertEqual(service.maximumActiveCalls, 1)
        let progress = try XCTUnwrap(store.batchCheckInProgress)
        XCTAssertEqual(progress.completedCount, 4)
        XCTAssertEqual(progress.successfulCount, 2)
        XCTAssertEqual(progress.items[1].state, .completed(.alreadyCompleted))
        XCTAssertEqual(progress.items.last?.state, .completed(.needsLogin))
        XCTAssertNil(store.providers[0].accounts[2].checkInRecord)
        XCTAssertNotNil(store.checkInErrors[failed.id])
    }

    @MainActor
    func testCancellationStopsQueuedAccountsAndBlocksOverlappingBatchesAndScheduler() async throws {
        let first = ProviderAccount(name: "正在签到")
        var settings = AccountCheckInSettings()
        settings.isEnabled = true
        settings.hour = 0
        let second = ProviderAccount(name: "等待签到", checkInSettings: settings)
        let metadata = BatchTestMetadata(providers: [
            RelayProvider(name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [first, second])
        ])
        let service = BatchTestService()
        service.waitForCancellation = true
        let store = AccountStore(metadataStore: metadata, secretVault: BatchTestVault(), checkInService: service)

        try store.startBatchCheckIn(accountIDs: [first.id, second.id])
        try await waitUntil { service.accountIDs.count == 1 }
        XCTAssertThrowsError(try store.startBatchCheckIn(accountIDs: [second.id]))
        await store.runDueCheckIns()
        XCTAssertEqual(service.accountIDs, [first.id])
        store.cancelBatchCheckIn()
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }

        XCTAssertEqual(service.accountIDs, [first.id])
        XCTAssertEqual(store.batchCheckInProgress?.items[0].state, .completed(.uncertain))
        XCTAssertTrue(store.checkingInAccountIDs.isEmpty)
        XCTAssertNil(store.providers[0].accounts[1].checkInRecord)
        XCTAssertEqual(store.providers[0].accounts[0].checkInRecord?.status, .uncertain)
    }

    @MainActor
    func testReloadCancelsOldBatchWithoutOverwritingNewProgress() async throws {
        let first = ProviderAccount(name: "旧任务")
        let second = ProviderAccount(name: "新任务")
        let metadata = BatchTestMetadata(providers: [
            RelayProvider(name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [first, second])
        ])
        let service = BatchTestService()
        service.waitForCancellation = true
        let store = AccountStore(metadataStore: metadata, secretVault: BatchTestVault(), checkInService: service)
        try store.startBatchCheckIn(accountIDs: [first.id, second.id])
        try await waitUntil { service.accountIDs.count == 1 }
        store.reload()
        XCTAssertNil(store.batchCheckInProgress)

        service.waitForCancellation = false
        try store.startBatchCheckIn(accountIDs: [second.id])
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }
        XCTAssertEqual(store.batchCheckInProgress?.items.map(\.accountID), [second.id])
        XCTAssertEqual(store.batchCheckInProgress?.successfulCount, 1)
        XCTAssertEqual(service.accountIDs, [first.id, second.id])
    }

    @MainActor
    func testChangingOneAccountsSettingsDoesNotCancelRemainingAccounts() async throws {
        let first = ProviderAccount(name: "修改设置的账号")
        let second = ProviderAccount(name: "后续账号")
        let provider = RelayProvider(
            name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [first, second]
        )
        let service = BatchTestService()
        service.waitForCancellation = true
        let store = AccountStore(
            metadataStore: BatchTestMetadata(providers: [provider]), secretVault: BatchTestVault(), checkInService: service
        )
        try store.startBatchCheckIn(accountIDs: [first.id, second.id])
        try await waitUntil { service.accountIDs.count == 1 }
        service.waitForCancellation = false
        var settings = AccountCheckInSettings()
        settings.minute = 5
        try store.updateCheckInSettings(providerID: provider.id, accountID: first.id, settings: settings)
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }

        XCTAssertEqual(service.accountIDs, [first.id, second.id])
        XCTAssertEqual(store.batchCheckInProgress?.items[0].state, .completed(.uncertain))
        XCTAssertEqual(store.batchCheckInProgress?.items[1].state, .completed(.succeeded))
    }

    @MainActor
    func testEmptySelectionAndPersistenceFailureDoNotSubmit() async throws {
        let account = ProviderAccount(name: "账号")
        let metadata = BatchTestMetadata(providers: [
            RelayProvider(name: "A", baseURL: "https://a.example/v1", websiteURL: "https://a.example", accounts: [account])
        ])
        let service = BatchTestService()
        let store = AccountStore(metadataStore: metadata, secretVault: BatchTestVault(), checkInService: service)
        XCTAssertThrowsError(try store.startBatchCheckIn(accountIDs: []))
        metadata.failSaves = true
        try store.startBatchCheckIn(accountIDs: [account.id])
        try await waitUntil { store.batchCheckInProgress?.isRunning == false }
        XCTAssertTrue(service.accountIDs.isEmpty)
        XCTAssertNotNil(store.checkInErrors[account.id])
        XCTAssertNil(store.providers[0].accounts[0].checkInRecord)
    }

    @MainActor
    private func waitUntil(_ predicate: () -> Bool) async throws {
        for _ in 0..<200 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw CocoaError(.executableRuntimeMismatch)
    }
}

@MainActor
private final class BatchTestService: PortalCheckInPerforming {
    var accountIDs: [UUID] = []
    var verifications: [Bool] = []
    var oauthAccountIDs: [UUID] = []
    var statuses: [UUID: AccountCheckInStatus] = [:]
    var failAccountIDs = Set<UUID>()
    var waitForCancellation = false
    var activeCalls = 0
    var maximumActiveCalls = 0

    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        verifyOnly: Bool,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult {
        accountIDs.append(accountID)
        verifications.append(verifyOnly)
        if githubCredentials != nil { oauthAccountIDs.append(accountID) }
        activeCalls += 1
        maximumActiveCalls = max(maximumActiveCalls, activeCalls)
        defer { activeCalls -= 1 }
        if waitForCancellation { try await Task.sleep(for: .seconds(30)) }
        await Task.yield()
        if failAccountIDs.contains(accountID) { throw URLError(.timedOut) }
        return AccountCheckInResult(status: statuses[accountID] ?? .succeeded)
    }
}

private final class BatchTestMetadata: ProviderMetadataStore {
    var providers: [RelayProvider]
    var failSaves = false
    init(providers: [RelayProvider]) { self.providers = providers }
    func load() throws -> [RelayProvider] { providers }
    func save(_ providers: [RelayProvider]) throws {
        if failSaves { throw CocoaError(.fileWriteNoPermission) }
        self.providers = providers
    }
}

private struct BatchTestVault: SecretVault {
    func read(account: String) throws -> String? { nil }
    func save(_ secret: String, account: String) throws {}
    func remove(account: String) throws {}
}
