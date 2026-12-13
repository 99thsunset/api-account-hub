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

        XCTAssertEqual(BalanceSummary.text(for: accounts), "5")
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

    func testDisplayRoundsToIntegersWithoutLosingStoredPrecision() {
        for (source, expected) in [
            ("8493.561124", "8494"), ("4196.3498799", "4196"),
            ("12.5", "13"), ("-12.5", "-13"), ("-0.1", "0"),
            ("9007199254740993.5", "9007199254740994"), ("1.25e2", "125"),
            ("未同步", "未同步")
        ] {
            XCTAssertEqual(BalanceSummary.formattedValue(source), expected, source)
        }
        let accounts = [ProviderAccount(name: "一", balance: "0.4"), ProviderAccount(name: "二", balance: "0.4")]
        XCTAssertEqual(BalanceSummary.totals(in: accounts).first?.value, Decimal(string: "0.8"))
        XCTAssertEqual(BalanceSummary.text(for: accounts), "1")
        XCTAssertEqual(accounts.first?.balance, "0.4")
    }
}
