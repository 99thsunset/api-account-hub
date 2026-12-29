import Foundation

struct BalanceTotal: Equatable, Identifiable {
    let unit: String?
    let value: Decimal

    var id: String { unit ?? "" }

    var formattedValue: String {
        BalanceSummary.formattedValue(value)
    }
}

enum BalanceSummary {
    private static let numericPattern = #"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$"#

    static func totals(in accounts: [ProviderAccount]) -> [BalanceTotal] {
        aggregate(in: accounts).totals
    }

    static func aggregate(in accounts: [ProviderAccount]) -> (totals: [BalanceTotal], accountCount: Int) {
        var totals: [String: (unit: String?, value: Decimal)] = [:]
        var accountCount = 0

        for account in accounts {
            guard let rawValue = account.balance,
                  let value = decimalValue(rawValue) else {
                continue
            }

            accountCount += 1
            let unit = normalizedUnit(account.balanceUnit)
            let key = unit ?? ""
            if let total = totals[key] {
                totals[key] = (unit: total.unit, value: total.value + value)
            } else {
                totals[key] = (unit: unit, value: value)
            }
        }

        let sortedTotals = totals.values
            .map { BalanceTotal(unit: $0.unit, value: $0.value) }
            .sorted { lhs, rhs in
                switch (lhs.unit, rhs.unit) {
                case (nil, nil): false
                case (nil, _): true
                case (_, nil): false
                case let (left?, right?): left < right
                }
            }
        return (sortedTotals, accountCount)
    }

    static func text(for accounts: [ProviderAccount]) -> String {
        text(totals: totals(in: accounts))
    }

    static func text(totals: [BalanceTotal]) -> String {
        guard !totals.isEmpty else { return "暂无余额数据" }
        return totals.map { total in
            if let unit = total.unit {
                return "\(unit) \(total.formattedValue)"
            }
            return total.formattedValue
        }
        .joined(separator: " · ")
    }

    static func formattedValue(_ rawValue: String) -> String {
        guard let value = decimalValue(rawValue) else { return rawValue }
        return formattedValue(value)
    }

    static func formattedValue(_ value: Decimal) -> String {
        var source = value
        var rounded = Decimal()
        NSDecimalRound(&rounded, &source, 0, .plain)
        return NSDecimalNumber(decimal: rounded).stringValue
    }

    private static func decimalValue(_ rawValue: String) -> Decimal? {
        let text = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.range(of: numericPattern, options: .regularExpression) != nil,
              let value = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
              !value.isNaN else { return nil }
        return value
    }

    private static func normalizedUnit(_ value: String?) -> String? {
        guard let value else { return nil }
        let unit = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unit.isEmpty else { return nil }
        return unit.uppercased()
    }
}
