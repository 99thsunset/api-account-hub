import Foundation
import XCTest
@testable import APIAccountHub

final class BalanceProbeTests: XCTestCase {
    func testGlobalCycleAndFailureRetryUseElapsedTime() throws {
        var settings = BalanceProbeSettings(isEnabled: true, intervalHours: 24)
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertTrue(settings.isDue(record: nil, now: now))

        let success = BalanceProbeRecord(attemptedAt: now, status: .succeeded)
        XCTAssertFalse(settings.isDue(record: success, now: now.addingTimeInterval(86_399)))
        XCTAssertTrue(settings.isDue(record: success, now: now.addingTimeInterval(86_400)))

        let failure = BalanceProbeRecord(attemptedAt: now, status: .failed, message: "网络超时")
        XCTAssertFalse(settings.isDue(record: failure, now: now.addingTimeInterval(3_599)))
        XCTAssertTrue(settings.isDue(record: failure, now: now.addingTimeInterval(3_600)))

        let interrupted = BalanceProbeRecord(attemptedAt: now, status: .inProgress)
        XCTAssertTrue(settings.isDue(record: interrupted, now: now.addingTimeInterval(300)))
        settings.isEnabled = false
        XCTAssertFalse(settings.isDue(record: nil, now: now))
        settings.intervalHours = 169
        XCTAssertThrowsError(try settings.validated())
        XCTAssertEqual(
            BalanceProbeError.sessionUnavailable.localizedDescription,
            "余额探测浏览器未能加载，请打开网页登录后重试。"
        )
    }

    func testBalanceProbeRejectsKnownWriteAndUnrelatedEndpoints() {
        XCTAssertTrue(PortalSyncService.isReadOnlyBalanceEndpoint("/api/v1/user/profile"))
        XCTAssertTrue(PortalSyncService.isReadOnlyBalanceEndpoint("/api/v1/auth/me"))
        XCTAssertFalse(PortalSyncService.isReadOnlyBalanceEndpoint("/api/users"))
        XCTAssertFalse(PortalSyncService.isReadOnlyBalanceEndpoint("/api/user/update"))
        XCTAssertFalse(PortalSyncService.isReadOnlyBalanceEndpoint("/api/check-in"))
    }

    @MainActor
    func testProbeUpdatesOnlyBalanceAndPersistsFailureWithoutLosingLastValue() async throws {
        let metadata = BalanceProbeTestMetadata()
        let service = TestBalanceProbeService()
        let store = AccountStore(
            metadataStore: metadata,
            secretVault: BalanceProbeTestVault(),
            balanceProbeService: service
        )
        let providerID = try store.addProvider(
            name: "测试站点",
            baseURL: "https://api.example.test/v1",
            websiteURL: "https://portal.example.test"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "测试账号",
            loginUsername: nil,
            loginPassword: nil
        )

        _ = try await store.probeBalance(providerID: providerID, accountID: accountID)
        var account = try XCTUnwrap(store.providers.first?.accounts.first)
        XCTAssertEqual(account.balance, "12.75")
        XCTAssertEqual(account.balanceUnit, "USD")
        XCTAssertEqual(account.balanceProbeRecord?.status, .succeeded)
        XCTAssertNil(account.lastSyncedAt)
        XCTAssertTrue(account.keys.isEmpty)

        service.failure = BalanceProbeTestError.unavailable
        do {
            _ = try await store.probeBalance(providerID: providerID, accountID: accountID)
            XCTFail("Expected the portal balance request to fail")
        } catch {}
        account = try XCTUnwrap(store.providers.first?.accounts.first)
        XCTAssertEqual(account.balance, "12.75")
        XCTAssertEqual(account.balanceProbeRecord?.status, .failed)
        XCTAssertNotNil(account.balanceProbeRecord?.message)
        XCTAssertEqual(service.calls, 2)
    }

    @MainActor
    func testGlobalSettingsPersistAcrossStoreReload() throws {
        let metadata = BalanceProbeTestMetadata()
        let store = AccountStore(metadataStore: metadata, secretVault: BalanceProbeTestVault(), balanceProbeService: TestBalanceProbeService())
        let settings = BalanceProbeSettings(isEnabled: false, intervalHours: 48)
        try store.updateBalanceProbeSettings(settings)

        let restored = AccountStore(metadataStore: metadata, secretVault: BalanceProbeTestVault(), balanceProbeService: TestBalanceProbeService())
        XCTAssertEqual(restored.balanceProbeSettings, settings)
    }

    @MainActor
    func testConcurrentProbeIsRejectedAndReloadDropsPendingResult() async throws {
        let metadata = BalanceProbeTestMetadata()
        let service = SuspendedBalanceProbeService()
        let store = AccountStore(
            metadataStore: metadata,
            secretVault: BalanceProbeTestVault(),
            balanceProbeService: service
        )
        let providerID = try store.addProvider(
            name: "测试站点",
            baseURL: "https://api.example.test/v1",
            websiteURL: "https://portal.example.test"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "测试账号",
            loginUsername: nil,
            loginPassword: nil
        )

        let pendingProbe = Task { try await store.probeBalance(providerID: providerID, accountID: accountID) }
        await service.waitUntilStarted()
        do {
            _ = try await store.probeBalance(providerID: providerID, accountID: accountID)
            XCTFail("A second probe for the same account must be rejected")
        } catch AccountCheckInError.alreadyRunning {
        } catch {
            XCTFail("Unexpected error for the concurrent probe: \(error)")
        }

        store.reload()
        service.finish(with: SyncedBalance(value: "99.00", unit: "USD"))
        do {
            _ = try await pendingProbe.value
            XCTFail("The result from before reload must be discarded")
        } catch {}

        let account = try XCTUnwrap(store.providers.first?.accounts.first)
        XCTAssertNil(account.balance)
        XCTAssertEqual(account.balanceProbeRecord?.status, .inProgress)
        XCTAssertEqual(service.calls, 1)
    }
}

@MainActor
private final class TestBalanceProbeService: PortalBalanceProbing {
    var calls = 0
    var failure: Error?

    func fetchBalance(websiteURL: String, accountID: UUID, settings: PortalSyncSettings) async throws -> SyncedBalance {
        calls += 1
        if let failure { throw failure }
        return SyncedBalance(value: "12.75", unit: "USD")
    }
}

@MainActor
private final class SuspendedBalanceProbeService: PortalBalanceProbing {
    private var continuation: CheckedContinuation<SyncedBalance, Error>?
    private var startedWaiter: CheckedContinuation<Void, Never>?
    private(set) var calls = 0

    func fetchBalance(websiteURL: String, accountID: UUID, settings: PortalSyncSettings) async throws -> SyncedBalance {
        calls += 1
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
            startedWaiter?.resume()
            startedWaiter = nil
        }
    }

    func waitUntilStarted() async {
        if case .some = continuation { return }
        await withCheckedContinuation { continuation in startedWaiter = continuation }
    }

    func finish(with balance: SyncedBalance) {
        continuation?.resume(returning: balance)
        continuation = nil
    }
}

private final class BalanceProbeTestMetadata: ProviderMetadataStore {
    var providers: [RelayProvider] = []
    var settings = BalanceProbeSettings()

    func load() throws -> [RelayProvider] { providers }
    func save(_ providers: [RelayProvider]) throws { self.providers = providers }
    func loadBalanceProbeSettings() throws -> BalanceProbeSettings { settings }
    func saveBalanceProbeSettings(_ settings: BalanceProbeSettings) throws { self.settings = settings }
}

private struct BalanceProbeTestVault: SecretVault {
    func read(account: String) throws -> String? { nil }
    func save(_ secret: String, account: String) throws {}
    func remove(account: String) throws {}
}

private enum BalanceProbeTestError: Error {
    case unavailable
}
