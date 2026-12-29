import SwiftUI

struct WorkbenchSelection {
    enum Section: String, CaseIterable {
        case providers = "中转站"
        case announcements = "站点公告"
        case models = "模型目录"

        var symbol: String {
            switch self {
            case .providers: "server.rack"
            case .announcements: "megaphone.fill"
            case .models: "square.stack.3d.up.fill"
            }
        }

        var prompt: String {
            switch self {
            case .providers: "搜索站点、账号或 Key 名称"
            case .announcements: "搜索站点或公告"
            case .models: "搜索模型或站点"
            }
        }
    }

    var section = Section.providers
    var scope = WorkbenchFilter.Scope.all
    var queries: [Section: String] = [:]
}

struct WorkbenchDashboardView: View {
    @ObservedObject var store: AccountStore
    @Binding var selection: WorkbenchSelection
    let onSelectProvider: (UUID) -> Void
    let onOpenCommunitySites: () -> Void
    let onAddProvider: () -> Void
    let onBatchCheckIn: () -> Void
    let batchCheckInProgress: BatchCheckInProgress?
    let onBatchBalanceProbe: () -> Void
    let isBatchBalanceProbeRunning: Bool
    let batchBalanceProbeMessage: String?
    let batchBalanceProbeError: String?
    @AppStorage("workbench.providerList") private var usesList = false
    @State private var columnCount = 3

    private var showsPending: Bool { selection.section == .providers && selection.scope == .pending }

    private var query: Binding<String> {
        let section = selection.section
        return Binding(
            get: { selection.queries[section, default: ""] },
            set: { selection.queries[section] = $0 }
        )
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: HubTheme.Layout.sectionSpacing) {
                header
                if let error = batchBalanceProbeError {
                    Label(batchBalanceProbeMessage ?? error, systemImage: "exclamationmark.circle.fill")
                        .foregroundStyle(.red)
                        .help(error)
                } else if let message = batchBalanceProbeMessage {
                    Label(message, systemImage: "checkmark.circle.fill").foregroundStyle(.secondary)
                }
                if !store.providers.isEmpty {
                    HubSummary(providers: store.providers, showsPending: showsPending) {
                        let scope: WorkbenchFilter.Scope = showsPending ? .all : .pending
                        selection.section = .providers
                        selection.scope = scope
                    }
                }
                VStack(alignment: .leading, spacing: HubTheme.Layout.cardSpacing) {
                    sectionControls
                    switch selection.section {
                    case .providers:
                        providersSection
                    case .announcements:
                        SiteAnnouncementsView(store: store, search: query, onSelectProvider: onSelectProvider)
                    case .models:
                        modelsSection
                    }
                }
            }
            .hubPage()
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                heading
                Spacer(minLength: 0)
                actions.fixedSize()
            }
            VStack(alignment: .leading, spacing: 12) {
                heading
                actions
            }
        }
    }

    private var heading: some View {
        HubPageTitle(title: "工作台").fixedSize()
    }

    private var actions: some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            Button(action: onBatchBalanceProbe) {
                if isBatchBalanceProbeRunning {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text("正在探测余额")
                    }
                } else {
                    Label("批量探测余额", systemImage: "arrow.clockwise.circle")
                }
            }
            .disabled(isBatchBalanceProbeRunning || !store.probingBalanceAccountIDs.isEmpty
                      || !store.providers.contains { $0.websiteURL != nil && !$0.accounts.isEmpty })
            .help("探测所有已配置官网的账号余额")
            Button(action: onBatchCheckIn) {
                if let progress = batchCheckInProgress, progress.isRunning {
                    Label("签到进度 \(progress.completedCount)/\(progress.items.count)", systemImage: "calendar.badge.clock")
                } else {
                    Label("批量签到", systemImage: "calendar.badge.checkmark")
                }
            }
            .disabled(!store.providers.contains { !$0.accounts.isEmpty })
            .help("默认勾选中转站筛选结果中可签到的账号")
            Button(action: onAddProvider) {
                Label("添加中转站", systemImage: "plus")
            }
            .buttonStyle(HubButtonStyle(primary: true))
        }
        .buttonStyle(HubButtonStyle())
    }

    private var sectionControls: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 14) {
                sections
                Spacer(minLength: 0)
                filters.frame(minWidth: 340, maxWidth: 430)
            }
            VStack(alignment: .leading, spacing: 12) {
                sections
                filters
            }
        }
    }

    private var sections: some View {
        HStack(spacing: 8) {
            ForEach(WorkbenchSelection.Section.allCases, id: \.self) { section in
                Button(section.rawValue) { selection.section = section }
                    .buttonStyle(HubButtonStyle(primary: selection.section == section))
                    .accessibilityAddTraits(selection.section == section ? .isSelected : [])
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("工作台内容")
        .fixedSize()
        .frame(minHeight: HubTheme.Layout.controlHeight)
    }

    private var filters: some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            HubSearchField(prompt: selection.section.prompt, text: query)
                .onSubmit {
                    guard selection.section == .providers else { return }
                    let filter = WorkbenchFilter(query.wrappedValue, scope: selection.scope)
                    if !filter.query.isEmpty, let first = store.providers.first(where: filter.matches) {
                        onSelectProvider(first.id)
                    }
                }
            if selection.section == .providers {
                Menu {
                    Picker("账号状态", selection: $selection.scope) {
                        ForEach(WorkbenchFilter.Scope.allCases, id: \.self) { scope in
                            Text(scope.rawValue).tag(scope)
                        }
                    }
                } label: {
                    Label(selection.scope.rawValue, systemImage: selection.scope == .all
                          ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                }
                .menuStyle(.borderlessButton)
                .fixedSize()
                .frame(minHeight: HubTheme.Layout.controlHeight)
                .help("按账号状态筛选中转站")
                Button { usesList.toggle() } label: {
                    Image(systemName: usesList ? "square.grid.2x2" : "list.bullet")
                }
                .buttonStyle(HubButtonStyle(iconOnly: true))
                .accessibilityLabel(usesList ? "切换为卡片视图" : "切换为列表视图")
                .help(usesList ? "切换为卡片视图" : "切换为列表视图")
            }
        }
    }

    @ViewBuilder
    private var providersSection: some View {
        let filter = WorkbenchFilter(query.wrappedValue, scope: selection.scope)
        let providers = store.providers.filter(filter.matches)
        if store.providers.isEmpty {
            ContentUnavailableView {
                Label("添加第一个中转站", systemImage: "server.rack")
            } description: {
                Text("填写官网和 API 地址，或从公益站目录中选择站点。")
            } actions: {
                Button("浏览公益站目录", action: onOpenCommunitySites)
                    .buttonStyle(HubButtonStyle())
            }
            .frame(maxWidth: .infinity, minHeight: 250)
            .hubPanel()
        } else if providers.isEmpty {
            HubNoMatches {
                query.wrappedValue = ""
                selection.scope = .all
            }
        } else {
            let spacing: CGFloat = 24
            let column = GridItem(.flexible(), spacing: spacing, alignment: .top)
            LazyVGrid(columns: Array(repeating: column, count: usesList ? 1 : columnCount), spacing: spacing) {
                ForEach(providers) { provider in
                    ProviderOverviewRow(provider: provider, usesList: usesList) { onSelectProvider(provider.id) }
                }
            }
            .onGeometryChange(for: Int.self) { geometry in
                min(3, max(1, Int((geometry.size.width + spacing) / (360 + spacing))))
            } action: { columnCount = $0 }
        }
    }

    @ViewBuilder
    private var modelsSection: some View {
        let filter = WorkbenchFilter(query.wrappedValue)
        let catalog = CatalogModel.collect(from: store.providers)
        let results = catalog.filter { filter.matches($0.name) || $0.providers.contains { filter.matches($0.name) } }
        if catalog.isEmpty {
            ContentUnavailableView("暂无站点模型", systemImage: "square.stack.3d.up",
                                   description: Text("网页登录后同步站点模型目录，即可按模型查找中转站。"))
        } else if results.isEmpty {
            HubNoMatches { query.wrappedValue = "" }
        } else {
            Label("\(results.count) 个站点模型 · 各 Key 的可用模型见账号详情", systemImage: "square.stack.3d.up.fill")
                .font(.callout).foregroundStyle(.secondary)
            LazyVStack(spacing: 0) {
                ForEach(results) { model in
                    if model.id != results.first?.id { Divider() }
                    HStack(spacing: 12) {
                        Text(model.name)
                            .font(.system(.body, design: .monospaced))
                            .textSelection(.enabled)
                            .lineLimit(2)
                            .truncationMode(.middle)
                            .help(model.name)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        HubCopyButton(title: "复制模型名称", value: model.name, iconOnly: true)
                        Menu {
                            ForEach(model.providers) { provider in
                                Button(provider.name) { onSelectProvider(provider.id) }
                            }
                        } label: {
                            Label("\(model.providers.count) 个站点", systemImage: "server.rack")
                        }
                        .fixedSize()
                    }
                    .padding(.vertical, 9)
                }
            }
            .padding(.horizontal, HubTheme.Layout.cardPadding)
            .hubPanel()
        }
    }
}

private struct ProviderOverviewRow: View {
    let provider: RelayProvider
    let usesList: Bool
    let action: () -> Void

    var body: some View {
        let balances = BalanceSummary.totals(in: provider.accounts)
        Button(action: action) {
            if usesList {
                HStack(spacing: 12) {
                    Image(systemName: "server.rack").hubGlassIcon(size: 34)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(provider.name).font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).help(provider.name)
                        counts
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    balanceLabel(balances).frame(maxWidth: 240, alignment: .trailing)
                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Layout.providerRowHeight, alignment: .leading)
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        Image(systemName: "server.rack").hubGlassIcon(size: 34)
                        Text(provider.name).font(.system(size: 16, weight: .semibold))
                            .lineLimit(1).help(provider.name)
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(.secondary)
                    }
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) {
                            counts.fixedSize()
                            Spacer(minLength: 6)
                            balanceLabel(balances).fixedSize(horizontal: true, vertical: true)
                        }
                        VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                            counts
                            balanceLabel(balances)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: HubTheme.Layout.panelRadius))
        .buttonStyle(.plain)
        .accessibilityHint("打开中转站")
        .hubPanel(interactive: true)
    }

    private var counts: some View {
        HStack(spacing: usesList ? 14 : 10) {
            Label(provider.accounts.count.formatted(), systemImage: "person.2.fill")
                .accessibilityLabel("\(provider.accounts.count) 个账号")
                .help("账号数量")
            let keys = provider.accounts.flatMap(\.keys)
            Label("\(keys.filter(\.isEnabled).count)/\(keys.count)", systemImage: "key.horizontal.fill")
                .accessibilityLabel("\(keys.count) 个 Key，已启用 \(keys.filter(\.isEnabled).count) 个")
                .help("已启用 / 全部 Key")
            if provider.websiteURL != nil {
                let completed = provider.accounts.filter { $0.checkInRecord?.completedToday() == true }.count
                Label("\(completed)/\(provider.accounts.count)", systemImage: "calendar.badge.checkmark")
                    .accessibilityLabel("今日已签到 \(completed) 个账号")
                    .help("今日签到 / 全部账号")
            }
        }
        .font(.system(size: 13))
        .lineLimit(1)
        .minimumScaleFactor(usesList ? 0.85 : 0.82)
        .monospacedDigit()
        .foregroundStyle(.secondary)
    }

    private func balanceLabel(_ totals: [BalanceTotal]) -> some View {
        let value = BalanceSummary.text(totals: totals)
        return HubBalanceBadge(value: value, isEmpty: totals.isEmpty, prominent: !usesList)
    }
}
