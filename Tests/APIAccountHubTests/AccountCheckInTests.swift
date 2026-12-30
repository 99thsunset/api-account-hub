import Foundation
import WebKit
import XCTest
@testable import APIAccountHub

final class AccountCheckInTests: XCTestCase {
    func testOldAccountsDecodeWithAutomaticCheckInDisabled() throws {
        let json = """
        {"id":"\(UUID().uuidString)","name":"旧账号","keys":[],"createdAt":0}
        """
        let account = try JSONDecoder().decode(ProviderAccount.self, from: Data(json.utf8))
        XCTAssertNil(account.checkInSettings)
        XCTAssertNil(account.checkInRecord)
        XCTAssertNil(account.agentRouterGitHubSettings)
    }

    func testScheduleUsesCalendarDayAndCatchesMissedTime() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(identifier: "Asia/Shanghai"))
        let now = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-12-06T02:00:00Z"))
        var settings = AccountCheckInSettings()
        settings.isEnabled = true
        XCTAssertTrue(settings.isDue(record: nil, now: now, calendar: calendar))
        XCTAssertFalse(settings.isDue(record: nil, now: now.addingTimeInterval(-7200), calendar: calendar))
        let failed = AccountCheckInRecord(attemptedAt: now, status: .uncertain)
        XCTAssertFalse(settings.isDue(record: failed, now: now.addingTimeInterval(3600), calendar: calendar))
        XCTAssertTrue(settings.isDue(record: failed, now: now.addingTimeInterval(86400), calendar: calendar))
        settings.isEnabled = false
        XCTAssertFalse(settings.isDue(record: nil, now: now, calendar: calendar))
    }

    func testSettingsRejectCrossOriginPagesAndSecretQueries() {
        var settings = AccountCheckInSettings()
        for path in ["https://other.example/checkin", "//other.example/checkin", "/checkin?token=example"] {
            settings.pagePath = path
            XCTAssertThrowsError(try settings.validated())
        }
        settings.pagePath = "/console/personal"
        XCTAssertNoThrow(try settings.validated())
        settings.hour = 24
        XCTAssertThrowsError(try settings.validated())
    }

    func testCheckInStatusSeparatesDisabledSitesFromUnrecognizedProtocols() {
        XCTAssertEqual(AccountCheckInStatus.requiresRelogin.title, "需要重新登录领取额度")
        XCTAssertTrue(AccountCheckInStatus.requiresRelogin.guidance.contains("GitHub"))
        XCTAssertEqual(AccountCheckInStatus.creditNotClaimed.title, "额度未确认")
        XCTAssertFalse(AccountCheckInStatus.creditNotClaimed.isSuccessful)
        XCTAssertEqual(AccountCheckInStatus.balanceFull.title, "余额已满")
        XCTAssertFalse(AccountCheckInStatus.balanceFull.isSuccessful)
        XCTAssertEqual(AccountCheckInStatus.notEnabled.title, "站点未开放签到")
        XCTAssertEqual(AccountCheckInStatus.notEnabled.guidance, "该站点已识别签到接口，但当前没有开放签到活动。")
        XCTAssertEqual(AccountCheckInStatus.unsupported.title, "未识别签到方式")
        XCTAssertTrue(AccountCheckInStatus.unsupported.guidance.contains("按钮"))
    }

    @MainActor
    func testLoadFailuresKeepTheirCauseAndOnlyTransientOnesPermitRetry() throws {
        XCTAssertEqual(PortalBrowserSession.loadIssue(for: URLError(.timedOut)), .networkTimeout)
        XCTAssertEqual(PortalBrowserSession.loadIssue(for: URLError(.networkConnectionLost)), .networkFailure)
        XCTAssertEqual(PortalBrowserSession.loadIssue(for: URLError(.userAuthenticationRequired)), .needsLogin)
        XCTAssertEqual(PortalBrowserSession.loadIssue(for: URLError(.cancelled)), .pageLoadFailed)
        XCTAssertTrue(AccountCheckInIssue.networkTimeout.canRetryLoad)
        XCTAssertTrue(AccountCheckInIssue.browserTerminated.canRetryLoad)
        XCTAssertFalse(AccountCheckInIssue.browserInitialization.canRetryLoad)
        XCTAssertFalse(AccountCheckInIssue.needsLogin.canRetryLoad)
        XCTAssertTrue(AccountCheckInStatus.failed.title(for: .browserInitialization).contains("初始化失败"))
        XCTAssertTrue(AccountCheckInStatus.uncertain.title(for: .networkTimeout).contains("待确认"))
        let old = try JSONDecoder().decode(AccountCheckInRecord.self, from: Data(#"{"attemptedAt":0,"status":"uncertain"}"#.utf8))
        XCTAssertNil(old.issue)
        let now = Date.now
        let record = AccountCheckInRecord(attemptedAt: now, status: .uncertain, issue: .networkTimeout)
        let restored = try JSONDecoder().decode(AccountCheckInRecord.self, from: JSONEncoder().encode(record))
        XCTAssertEqual(restored, record)
        XCTAssertTrue(restored.requiresStatusCheck(now: now))
        let tomorrow = try XCTUnwrap(Calendar.current.date(byAdding: .day, value: 1, to: now))
        XCTAssertFalse(restored.requiresStatusCheck(now: tomorrow))
    }

    @MainActor
    func testUnconfirmedAttemptsStayReadOnlyAfterReloadUntilConfirmed() async throws {
        for initial in [AccountCheckInStatus.uncertain, .creditNotClaimed] {
            let metadata = CheckInMetadataStore()
            let service = TestCheckInService(status: initial)
            let store = AccountStore(metadataStore: metadata, secretVault: CheckInSecretVault(), checkInService: service)
            let provider = try store.addProvider(name: "站点", baseURL: "https://agentrouter.org/v1", websiteURL: "https://agentrouter.org")
            let id = try store.addAccount(providerID: provider, name: "账号", loginUsername: nil, loginPassword: nil)
            try await store.checkIn(providerID: provider, accountID: id)
            XCTAssertNotNil(service.lastGitHubCredentials)
            store.reload()
            service.status = .uncertain
            service.issue = .needsLogin
            try await store.checkIn(providerID: provider, accountID: id)
            XCTAssertNil(service.lastGitHubCredentials)
            XCTAssertEqual(metadata.providers[0].accounts[0].checkInRecord?.issue, .needsLogin)
            XCTAssertNil(metadata.providers[0].accounts[0].checkInRecord?.completedAt)
            service.status = .alreadyCompleted
            service.issue = nil
            try await store.checkIn(providerID: provider, accountID: id)
            try await store.checkIn(providerID: provider, accountID: id)
            XCTAssertEqual(service.verifications, [false, true, true])
            XCTAssertNil(metadata.providers[0].accounts[0].checkInRecord?.issue)
            XCTAssertTrue(metadata.providers[0].accounts[0].checkInRecord?.completedToday() == true)
        }
    }

    @MainActor
    func testAgentRouterAttemptsExistingGitHubSessionWhenCredentialAutofillIsDisabled() async throws {
        let service = TestCheckInService(status: .needsVerification)
        let store = AccountStore(
            metadataStore: CheckInMetadataStore(),
            secretVault: CheckInSecretVault(),
            checkInService: service
        )
        let providerID = try store.addProvider(
            name: "AgentRouter",
            baseURL: "https://agentrouter.org/v1",
            websiteURL: "https://agentrouter.org"
        )
        let accountID = try store.addAccount(
            providerID: providerID,
            name: "AgentRouter 账号",
            loginUsername: nil,
            loginPassword: nil,
            agentRouterGitHubSettings: AgentRouterGitHubSettings(isEnabled: false)
        )

        let result = try await store.checkIn(providerID: providerID, accountID: accountID)

        XCTAssertEqual(result.status, .needsVerification)
        XCTAssertEqual(
            service.lastGitHubCredentials,
            AgentRouterGitHubCredentials(username: nil, password: nil, totpSecret: nil)
        )
    }

    @MainActor
    func testOnlyExplicitAgentRouterRetryCanRestartAnUnconfirmedLogin() async throws {
        for websiteURL in [
            "https://agentrouter.org", "https://portal.ps.air-outer.com", "https://other.example",
            "https://agentrouter.org.other.example"
        ] {
            let service = TestCheckInService(status: .uncertain)
            let store = AccountStore(metadataStore: CheckInMetadataStore(), secretVault: CheckInSecretVault(), checkInService: service)
            let providerID = try store.addProvider(name: "站点", baseURL: websiteURL + "/v1", websiteURL: websiteURL)
            let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)
            try await store.checkIn(providerID: providerID, accountID: accountID)
            try await store.checkIn(providerID: providerID, accountID: accountID)
            service.status = .succeeded
            try await store.checkIn(providerID: providerID, accountID: accountID, retryUnconfirmed: true)
            let supported = websiteURL == "https://agentrouter.org" || websiteURL == "https://portal.ps.air-outer.com"
            XCTAssertEqual(service.verifications, [false, true, !supported])
            let duplicate = try await store.checkIn(providerID: providerID, accountID: accountID, retryUnconfirmed: true)
            XCTAssertEqual(duplicate.status, .alreadyCompleted)
            XCTAssertEqual(service.calls, 3)
        }
    }

    @MainActor
    func testSuccessfulCheckInPersistsBalanceAndSkipsDuplicate() async throws {
        let service = TestCheckInService(status: .succeeded)
        service.balance = SyncedBalance(value: "18.5", unit: "USD")
        let metadata = CheckInMetadataStore()
        let store = AccountStore(metadataStore: metadata, secretVault: CheckInSecretVault(), checkInService: service)
        let providerID = try store.addProvider(name: "站点", baseURL: "https://api.example/v1", websiteURL: "https://portal.example")
        let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)
        let result = try await store.checkIn(providerID: providerID, accountID: accountID)
        let account = try XCTUnwrap(store.providers.first?.accounts.first)
        XCTAssertEqual(result.status, .succeeded)
        XCTAssertEqual(account.balance, "18.5")
        XCTAssertTrue(account.checkInRecord?.completedToday() == true)
        let duplicate = try await store.checkIn(providerID: providerID, accountID: accountID)
        XCTAssertEqual(duplicate.status, .alreadyCompleted)
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(metadata.providers.first?.accounts.first?.checkInRecord, account.checkInRecord)
    }

    @MainActor
    func testFullDailyBalanceDoesNotMarkClaimedAndAllowsManualRetry() async throws {
        let service = TestCheckInService(status: .balanceFull)
        let store = AccountStore(
            metadataStore: CheckInMetadataStore(), secretVault: CheckInSecretVault(), checkInService: service
        )
        let providerID = try store.addProvider(
            name: "OpenMinds", baseURL: "https://openminds.one/v1", websiteURL: "https://openminds.one"
        )
        let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)

        let first = try await store.checkIn(providerID: providerID, accountID: accountID)
        XCTAssertEqual(first.status, .balanceFull)
        let account = try XCTUnwrap(store.providers.first?.accounts.first)
        XCTAssertNil(account.checkInRecord?.completedAt)
        XCTAssertFalse(account.checkInRecord?.completedToday() == true)
        let restored = try JSONDecoder().decode(ProviderAccount.self, from: JSONEncoder().encode(account))
        XCTAssertEqual(restored.checkInRecord?.status, .balanceFull)

        service.status = .succeeded
        service.balance = SyncedBalance(value: "20", unit: "USD")
        let second = try await store.checkIn(providerID: providerID, accountID: accountID)
        XCTAssertEqual(second.status, .succeeded)
        XCTAssertEqual(service.calls, 2)
        XCTAssertEqual(store.providers.first?.accounts.first?.balance, "20")
        XCTAssertTrue(store.providers.first?.accounts.first?.checkInRecord?.completedToday() == true)
    }

    @MainActor
    func testFailedPersistencePreventsNetworkAction() async throws {
        let metadata = CheckInMetadataStore()
        let service = TestCheckInService(status: .succeeded)
        let store = AccountStore(metadataStore: metadata, secretVault: CheckInSecretVault(), checkInService: service)
        let providerID = try store.addProvider(name: "站点", baseURL: "https://api.example/v1", websiteURL: "https://portal.example")
        let accountID = try store.addAccount(providerID: providerID, name: "账号", loginUsername: nil, loginPassword: nil)
        metadata.failSaves = true
        do {
            try await store.checkIn(providerID: providerID, accountID: accountID)
            XCTFail("Expected the persistence error")
        } catch {}
        XCTAssertEqual(service.calls, 0)
        XCTAssertNil(store.providers.first?.accounts.first?.checkInRecord)
    }

    @MainActor
    func testDailySchedulerRunsEnabledAccountsOnceIncludingFailures() async throws {
        let service = TestCheckInService(status: .needsLogin)
        let store = AccountStore(metadataStore: CheckInMetadataStore(), secretVault: CheckInSecretVault(), checkInService: service)
        let providerID = try store.addProvider(name: "站点", baseURL: "https://api.example/v1", websiteURL: "https://portal.example")
        let accountID = try store.addAccount(providerID: providerID, name: "自动签到", loginUsername: nil, loginPassword: nil)
        try store.addAccount(providerID: providerID, name: "关闭签到", loginUsername: nil, loginPassword: nil)
        var settings = AccountCheckInSettings()
        settings.isEnabled = true
        settings.hour = 0
        try store.updateCheckInSettings(providerID: providerID, accountID: accountID, settings: settings)
        await store.runDueCheckIns()
        await store.runDueCheckIns()
        XCTAssertEqual(service.calls, 1)
        XCTAssertEqual(store.providers.first?.accounts.first?.checkInRecord?.status, .needsLogin)
        XCTAssertNil(store.providers.first?.accounts.last?.checkInRecord)
    }
}

@MainActor
private final class TestCheckInService: PortalCheckInPerforming {
    var calls = 0
    var verifications: [Bool] = []
    var issue: AccountCheckInIssue?
    var lastGitHubCredentials: AgentRouterGitHubCredentials?
    var status: AccountCheckInStatus
    var balance: SyncedBalance?
    init(status: AccountCheckInStatus) { self.status = status }
    func perform(
        websiteURL: String,
        accountID: UUID,
        settings: AccountCheckInSettings,
        githubCredentials: AgentRouterGitHubCredentials?,
        verifyOnly: Bool,
        using webView: WKWebView?
    ) async throws -> AccountCheckInResult {
        calls += 1
        verifications.append(verifyOnly)
        lastGitHubCredentials = githubCredentials
        return AccountCheckInResult(status: status, balance: balance, issue: issue)
    }
}

private final class CheckInMetadataStore: ProviderMetadataStore {
    var providers: [RelayProvider] = []
    var failSaves = false
    func load() throws -> [RelayProvider] { providers }
    func save(_ providers: [RelayProvider]) throws {
        if failSaves { throw AccountCheckInError.sessionUnavailable }
        self.providers = providers
    }
}

private struct CheckInSecretVault: SecretVault {
    func read(account: String) throws -> String? { nil }
    func save(_ secret: String, account: String) throws {}
    func remove(account: String) throws {}
}
