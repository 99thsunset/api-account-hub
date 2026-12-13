import XCTest
@testable import APIAccountHub

final class BalanceSummaryTests: XCTestCase {
    func testTotalsSumMatchingUnitsWithoutMixingCurrencies() {
        let accounts = [
            ProviderAccount(name: "一", balance: "12.5", balanceUnit: "usd"),
            ProviderAccount(name: "二", balance: "7.25", balanceUnit: "USD"),
            ProviderAccount(name: "三", balance: "40", balanceUnit: "积分")
        ]

        XCTAssertEqual(
            BalanceSummary.totals(in: accounts),
            [
                BalanceTotal(unit: "USD", value: Decimal(string: "19.75")!),
                BalanceTotal(unit: "积分", value: Decimal(40))
            ]
        )
    }

    func testTotalsKeepUnlabelledBalancesSeparateAndSkipInvalidValues() {
        let accounts = [
            ProviderAccount(name: "一", balance: "3.25"),
            ProviderAccount(name: "二", balance: "2", balanceUnit: ""),
            ProviderAccount(name: "三", balance: "12 USD", balanceUnit: "USD"),
            ProviderAccount(name: "四", balance: "", balanceUnit: "USD")
        ]

        XCTAssertEqual(BalanceSummary.text(for: accounts), "5.25")
    }

    func testTextShowsEachUnitAndEmptyState() {
        XCTAssertEqual(
            BalanceSummary.text(for: [
                ProviderAccount(name: "一", balance: "10", balanceUnit: "USD"),
                ProviderAccount(name: "二", balance: "20", balanceUnit: "CNY")
            ]),
            "CNY 20 · USD 10"
        )
        XCTAssertEqual(BalanceSummary.text(for: []), "暂无余额数据")
    }
}
