import Foundation

/// Search only the names and addresses already shown in the workspace.
struct WorkbenchFilter {
    enum Scope: String, CaseIterable {
        case all = "全部"
        case pending = "今日待签到"
        case noEnabledKey = "无启用 Key"
    }

    let query: String
    let scope: Scope

    init(_ text: String, scope: Scope = .all) {
        query = text.trimmingCharacters(in: .whitespacesAndNewlines)
        self.scope = scope
    }

    func matches(_ value: String) -> Bool {
        query.isEmpty || value.localizedStandardContains(query)
    }

    func matchesSite(_ provider: RelayProvider) -> Bool {
        matches(provider.name) || matches(provider.baseURL) || matches(provider.websiteURL ?? "")
    }

    func matches(_ account: ProviderAccount) -> Bool {
        matches(account.name) || matches(account.loginUsername ?? "") || account.keys.contains { matches($0.name) }
    }

    func includes(_ account: ProviderAccount, in provider: RelayProvider) -> Bool {
        switch scope {
        case .all: true
        case .pending: provider.websiteURL != nil && account.checkInRecord?.completedToday() != true
        case .noEnabledKey: !account.keys.contains(where: \.isEnabled)
        }
    }

    func matches(_ provider: RelayProvider) -> Bool {
        let siteMatch = matchesSite(provider)
        if scope == .all && siteMatch { return true }
        if scope == .noEnabledKey && provider.accounts.isEmpty { return siteMatch }
        return provider.accounts.contains { account in
            includes(account, in: provider) && (siteMatch || matches(account))
        }
    }

    func matchingAccountIDs(in providers: [RelayProvider]) -> Set<UUID>? {
        guard !query.isEmpty || scope != .all else { return nil }
        return Set(providers.flatMap { provider in
            let siteMatch = matchesSite(provider)
            return provider.accounts.filter { account in
                includes(account, in: provider) && (siteMatch || matches(account))
            }.map(\.id)
        })
    }
}

struct WorkbenchMetrics {
    let providerCount: Int
    let accountCount: Int
    let modelCount: Int
    let keyCount: Int
    let enabledKeys: Int
    let checkInCount: Int
    let completedToday: Int
    let balanceCount: Int
    let balances: [BalanceTotal]

    var enabledFraction: Double? {
        keyCount == 0 ? nil : Double(enabledKeys) / Double(keyCount)
    }

    init(providers: [RelayProvider], now: Date = .now, calendar: Calendar = .current) {
        let accounts = providers.flatMap(\.accounts)
        let keys = accounts.flatMap(\.keys)
        let withWebsite = providers.filter { $0.websiteURL != nil }.flatMap(\.accounts)
        providerCount = providers.count
        accountCount = accounts.count
        modelCount = Set(accounts.flatMap(\.syncedModels)).count
        keyCount = keys.count
        enabledKeys = keys.filter(\.isEnabled).count
        checkInCount = withWebsite.count
        completedToday = withWebsite.filter {
            $0.checkInRecord?.completedToday(now: now, calendar: calendar) == true
        }.count
        let summary = BalanceSummary.aggregate(in: accounts)
        balanceCount = summary.accountCount
        balances = summary.totals
    }
}

struct CatalogModel: Identifiable {
    let name: String
    let providers: [RelayProvider]
    var id: String { name }

    static func collect(from providers: [RelayProvider]) -> [CatalogModel] {
        var sources: [String: [RelayProvider]] = [:]
        for provider in providers {
            for model in Set(provider.accounts.flatMap(\.syncedModels)) {
                sources[model, default: []].append(provider)
            }
        }
        return sources.map { CatalogModel(name: $0.key, providers: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
