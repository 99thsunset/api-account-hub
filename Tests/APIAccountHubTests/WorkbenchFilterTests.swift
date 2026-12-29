import Foundation
import XCTest
@testable import APIAccountHub

final class WorkbenchFilterTests: XCTestCase {
    func testSummaryUsesEnabledKeysAndOnlyCountsCheckInsForAccountsWithAWebsite() {
        let now = Date(timeIntervalSince1970: 1_750_000_000)
        let yesterday = now.addingTimeInterval(-86_400)
        let completed = ProviderAccount(
            name: "个人", keys: [APIKeyEntry(name: "Live", isEnabled: true)],
            balance: "0.4", balanceUnit: "USD", syncedModels: ["a", "b"],
            checkInRecord: AccountCheckInRecord(attemptedAt: now, completedAt: now, status: .alreadyCompleted)
        )
        let pending = ProviderAccount(
            name: "团队", keys: [APIKeyEntry(name: "Old", isEnabled: false, availableModels: ["key-only"])],
            balance: "0.4", balanceUnit: "usd", syncedModels: ["a"],
            checkInRecord: AccountCheckInRecord(attemptedAt: yesterday, completedAt: yesterday, status: .succeeded)
        )
        let site = RelayProvider(name: "工作站", baseURL: "https://api.example.test/v1",
                                 websiteURL: "https://portal.example.test", accounts: [completed, pending])
        let offline = RelayProvider(name: "本地", baseURL: "http://localhost", accounts: [
            ProviderAccount(name: "无官网", balance: "未同步"),
            ProviderAccount(name: "无官网二", balance: "42", balanceUnit: "CNY")
        ])
        let summary = WorkbenchMetrics(providers: [site, offline], now: now)
        XCTAssertEqual(summary.accountCount, 4)
        XCTAssertEqual(summary.enabledFraction, 0.5)
        XCTAssertEqual(summary.modelCount, 2)
        XCTAssertEqual(summary.checkInCount, 2)
        XCTAssertEqual(summary.completedToday, 1)
        XCTAssertEqual(summary.balanceCount, 3)
        XCTAssertEqual(summary.balances.map(\.unit), ["CNY", "USD"])
        XCTAssertEqual(summary.balances.last?.value, Decimal(string: "0.8"))
        XCTAssertNil(WorkbenchMetrics(providers: [offline]).enabledFraction)
        XCTAssertEqual(WorkbenchMetrics(providers: []).checkInCount, 0)
    }

    func testBatchSelectionDistinguishesNoFilterFromNoResults() {
        let ready = ProviderAccount(name: "团队", keys: [APIKeyEntry(name: "Live", isEnabled: true)])
        let archived = ProviderAccount(name: "归档")
        let site = RelayProvider(name: "工作站", baseURL: "https://api.example.test/v1",
                                 websiteURL: "https://portal.example.test", accounts: [ready, archived])
        XCTAssertNil(WorkbenchFilter("  ").matchingAccountIDs(in: [site]))
        XCTAssertEqual(WorkbenchFilter("不存在").matchingAccountIDs(in: [site]), [])
        XCTAssertEqual(WorkbenchFilter("live", scope: .pending).matchingAccountIDs(in: [site]), [ready.id])
        XCTAssertEqual(WorkbenchFilter("工作站", scope: .noEnabledKey).matchingAccountIDs(in: [site]), [archived.id])
    }

    func testSearchAndScopeMustMatchTheSameAccount() {
        let now = Date.now
        let ready = ProviderAccount(name: "开发", loginUsername: "DevUser",
                                    keys: [APIKeyEntry(name: "Staging", isEnabled: true)])
        let completed = ProviderAccount(
            name: "归档", keys: [APIKeyEntry(name: "Legacy", isEnabled: false)],
            checkInRecord: AccountCheckInRecord(attemptedAt: now, completedAt: now, status: .succeeded)
        )
        var site = RelayProvider(name: "测试站", baseURL: "https://api.example.test/v1",
                                 websiteURL: "https://portal.example.test", accounts: [ready, completed])
        XCTAssertTrue(WorkbenchFilter("  DEVuser ", scope: .pending).matches(site))
        XCTAssertTrue(WorkbenchFilter("staging", scope: .pending).matches(site))
        XCTAssertFalse(WorkbenchFilter("legacy", scope: .pending).matches(site))
        XCTAssertTrue(WorkbenchFilter("legacy", scope: .noEnabledKey).matches(site))
        XCTAssertFalse(WorkbenchFilter("开发", scope: .noEnabledKey).matches(site))
        XCTAssertTrue(WorkbenchFilter("portal.example").matches(site))
        XCTAssertTrue(WorkbenchFilter("API.EXAMPLE", scope: .pending).matches(site))
        site.websiteURL = nil
        XCTAssertFalse(WorkbenchFilter("", scope: .pending).matches(site))
        site.accounts = []
        XCTAssertTrue(WorkbenchFilter("  ").matches(site))
        XCTAssertTrue(WorkbenchFilter("测试", scope: .noEnabledKey).matches(site))
    }

    func testModelSourcesDeduplicateEachSiteAndExcludeKeyPermissions() {
        let account = ProviderAccount(name: "开发", keys: [
            APIKeyEntry(name: "Key", isEnabled: true, availableModels: ["key-only"])
        ], syncedModels: ["test-model", "test-model"])
        let first = RelayProvider(name: "A", baseURL: "https://a.example.test", accounts: [
            account, ProviderAccount(name: "个人", syncedModels: ["test-model"])
        ])
        let second = RelayProvider(name: "B", baseURL: "https://b.example.test", accounts: [
            ProviderAccount(name: "开发", syncedModels: ["test-model"])
        ])
        let models = CatalogModel.collect(from: [first, second])
        XCTAssertEqual(models.map(\.name), ["test-model"])
        XCTAssertEqual(models.first?.providers.map(\.id), [first.id, second.id])
        XCTAssertFalse(WorkbenchFilter("key-only").matches(first))
    }
}
