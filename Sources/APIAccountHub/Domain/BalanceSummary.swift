import Foundation

struct BalanceTotal: Equatable, Identifiable {
    let unit: String?
    let value: Decimal

    var id: String { unit ?? "" }

    var formattedValue: String {
        NSDecimalNumber(decimal: value).stringValue
    }
}

enum BalanceSummary {
    private static let numericPattern = #"^[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?$"#

    static func totals(in accounts: [ProviderAccount]) -> [BalanceTotal] {
        var totals: [String: (unit: String?, value: Decimal)] = [:]

        for account in accounts {
            guard let rawValue = account.balance?.trimmingCharacters(in: .whitespacesAndNewlines),
                  rawValue.range(of: numericPattern, options: .regularExpression) != nil,
                  let value = Decimal(string: rawValue, locale: Locale(identifier: "en_US_POSIX")),
                  !value.isNaN else {
                continue
            }

            let unit = normalizedUnit(account.balanceUnit)
            let key = unit ?? ""
            if let total = totals[key] {
                totals[key] = (unit: total.unit, value: total.value + value)
            } else {
                totals[key] = (unit: unit, value: value)
            }
        }

        return totals.values
            .map { BalanceTotal(unit: $0.unit, value: $0.value) }
            .sorted { lhs, rhs in
                switch (lhs.unit, rhs.unit) {
                case (nil, nil): false
                case (nil, _): true
                case (_, nil): false
                case let (left?, right?): left < right
                }
            }
    }

    static func text(for accounts: [ProviderAccount]) -> String {
        let totals = totals(in: accounts)
        guard !totals.isEmpty else { return "暂无余额数据" }
        return totals.map { total in
            if let unit = total.unit {
                return "\(unit) \(total.formattedValue)"
            }
            return total.formattedValue
        }
        .joined(separator: " · ")
    }

    private static func normalizedUnit(_ value: String?) -> String? {
        guard let value else { return nil }
        let unit = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !unit.isEmpty else { return nil }
        return unit.uppercased()
    }
}
