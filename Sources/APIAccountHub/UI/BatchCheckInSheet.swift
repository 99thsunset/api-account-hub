import SwiftUI

struct BatchCheckInSheet: View {
    @ObservedObject var store: AccountStore
    var providerID: UUID?
    var initialAccountIDs: Set<UUID>?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedAccountIDs = Set<UUID>()
    @State private var retriesUnconfirmedAgentRouter = true
    @State private var search = ""
    @State private var showsResults = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HubSheetHeading(title: "批量签到", symbol: "calendar.badge.checkmark")
                .padding(.bottom, HubTheme.Layout.controlSpacing)

            if let progress = store.batchCheckInProgress, showsResults || progress.isRunning {
                progressContent(progress)
            } else {
                Text("按顺序执行所选账号，自动跳过今日已签到的账号。需要登录或验证的账号会显示处理提示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, HubTheme.Layout.sectionSpacing)
                    .padding(.bottom, HubTheme.Layout.sectionSpacing)
                selectionContent
            }

            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.circle")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 8)
            }
            Divider()
            footer
                .buttonStyle(HubButtonStyle())
                .padding(HubTheme.Layout.cardPadding)
        }
        .background { HubBackdrop() }
        .tint(HubTheme.accent)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 490, idealHeight: 660)
        .onAppear {
            selectedAccountIDs = defaultSelection
            showsResults = store.batchCheckInProgress.map { $0.isRunning || providerID == nil } ?? false
        }
        .onChange(of: eligibleAccountIDs) { _, eligible in
            selectedAccountIDs.formIntersection(eligible)
        }
    }

    private var scopedProviders: [RelayProvider] {
        store.providers.filter { providerID == nil || $0.id == providerID }
    }

    private var defaultSelection: Set<UUID> {
        let eligible = eligibleAccountIDs
        return initialAccountIDs?.intersection(eligible) ?? eligible
    }

    private var eligibleAccountIDs: Set<UUID> {
        Set(scopedProviders.filter { $0.websiteURL != nil }.flatMap(\.accounts).filter {
            $0.checkInRecord?.completedToday() != true
                && !store.checkingInAccountIDs.contains($0.id)
                && !store.probingBalanceAccountIDs.contains($0.id)
        }.map(\.id))
    }

    private var selectedAgentRouterRetryIDs: Set<UUID> {
        let pending = scopedProviders.filter(\.supportsAgentRouterCheckIn).flatMap(\.accounts).filter {
            $0.checkInRecord?.requiresStatusCheck() == true
        }
        return Set(pending.map(\.id)).intersection(selectedAccountIDs).intersection(eligibleAccountIDs)
    }

    private var selectionContent: some View {
        let filter = WorkbenchFilter(search)
        let groups = scopedProviders.compactMap { provider -> RelayProvider? in
            var group = provider
            if !filter.matches(provider.name) {
                group.accounts = provider.accounts.filter(filter.matches)
            }
            return group.accounts.isEmpty ? nil : group
        }
        let eligible = eligibleAccountIDs
        let visible = Set(groups.flatMap(\.accounts).map(\.id)).intersection(eligible)
        let hidden = selectedAccountIDs.subtracting(visible).count
        return VStack(alignment: .leading, spacing: 0) {
            HubSearchField(prompt: "搜索站点、账号或 Key 名称", text: $search)
                .padding(.horizontal, 20).padding(.bottom, 12)
            HStack(spacing: HubTheme.Layout.controlSpacing) {
                Button(filter.query.isEmpty ? "全选待签到" : "只选搜索结果") { selectedAccountIDs = visible }
                    .disabled(visible.isEmpty)
                Button("清空") { selectedAccountIDs = [] }
                    .disabled(selectedAccountIDs.isEmpty)
                Spacer()
                if hidden > 0 {
                    Button("另有 \(hidden) 个已选，显示全部") { search = "" }
                }
                Text("已选 \(selectedAccountIDs.count) 个账号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(HubButtonStyle())
            .padding(.horizontal, HubTheme.Layout.sectionSpacing)
            .padding(.bottom, HubTheme.Layout.cardSpacing)

            if scopedProviders.flatMap(\.accounts).isEmpty {
                ContentUnavailableView("还没有账号", systemImage: "person.crop.circle", description: Text("添加账号并登录官网后即可批量签到。"))
            } else if groups.isEmpty {
                HubNoMatches { search = "" }
            } else {
                List {
                    ForEach(groups) { provider in
                        Section(provider.name) {
                            ForEach(provider.accounts) { account in
                                accountChoice(account, provider: provider, enabled: eligible.contains(account.id))
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .hubPanel()
                .padding(.horizontal, HubTheme.Layout.sectionSpacing)
                .padding(.bottom, HubTheme.Layout.cardSpacing)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func accountChoice(_ account: ProviderAccount, provider: RelayProvider, enabled: Bool) -> some View {
        Toggle(isOn: Binding(
            get: { selectedAccountIDs.contains(account.id) },
            set: { selected in
                if selected { selectedAccountIDs.insert(account.id) }
                else { selectedAccountIDs.remove(account.id) }
            }
        )) {
            HStack(spacing: 12) {
                Text(account.name)
                    .lineLimit(1)
                Spacer()
                Label(selectionStatus(account, provider: provider), systemImage: account.checkInRecord?.completedToday() == true
                      ? "checkmark.circle.fill" : enabled ? "calendar" : "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: HubTheme.Layout.controlHeight)
        }
        .toggleStyle(.checkbox)
        .disabled(!enabled)
    }

    private func selectionStatus(_ account: ProviderAccount, provider: RelayProvider) -> String {
        if account.checkInRecord?.completedToday() == true { return "今日已签到" }
        if store.checkingInAccountIDs.contains(account.id) { return "正在签到" }
        if store.probingBalanceAccountIDs.contains(account.id) { return "正在探测余额" }
        if provider.websiteURL == nil { return "请补充官网地址" }
        if account.checkInRecord?.requiresStatusCheck() == true {
            return provider.supportsAgentRouterCheckIn && retriesUnconfirmedAgentRouter
                ? "待确认 · 重新登录" : "待确认 · 仅核验"
        }
        return "待签到"
    }

    private func progressContent(_ progress: BatchCheckInProgress) -> some View {
        let runningItem = progress.items.first(where: { $0.state == .running })
        let visibleItems = progress.items.filter { $0.state != .pending }

        return VStack(alignment: .leading, spacing: 12) {
            if progress.isRunning {
                BatchCheckInAnimation()
                    .frame(height: 156)
                    .padding(.horizontal, HubTheme.Layout.sectionSpacing)
            }

            VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                HStack {
                    Text(progressTitle(progress)).font(.headline)
                    Text("成功 \(progress.successfulCount) 个")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Text("已完成 \(progress.completedCount) / \(progress.items.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(progress.completedCount), total: Double(max(1, progress.items.count)))
                    .progressViewStyle(HubProgressStyle())
                    .accessibilityLabel("批量签到进度")
                if let runningItem {
                    HStack(alignment: .firstTextBaseline, spacing: HubTheme.Layout.controlSpacing) {
                        Text("当前账号").foregroundStyle(.secondary).fixedSize()
                        Text("\(runningItem.providerName) / \(runningItem.accountName)")
                            .lineLimit(2)
                            .help("\(runningItem.providerName) / \(runningItem.accountName)")
                    }
                    .font(.callout)
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.horizontal, HubTheme.Layout.sectionSpacing)
            .padding(.top, progress.isRunning ? 0 : HubTheme.Layout.cardPadding)

            ScrollViewReader { proxy in
                List(visibleItems) { item in
                    HStack(alignment: .top, spacing: 12) {
                        if item.state == .running {
                            ProgressView().controlSize(.small)
                        } else {
                            Image(systemName: resultSymbol(item.state))
                                .foregroundStyle(resultColor(item.state))
                        }
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.accountName)
                                .fontWeight(.medium)
                            Text(item.providerName)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Text(resultDescription(item))
                                .font(.caption)
                                .foregroundStyle(resultColor(item.state))
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .padding(.vertical, 5)
                    .id(item.id)
                    .listRowBackground(item.state == .running ? HubTheme.accent.opacity(0.07) : Color.clear)
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.2), value: visibleItems)
                .onAppear {
                    if let runningItem { proxy.scrollTo(runningItem.id, anchor: .center) }
                }
                .onChange(of: runningItem?.id) { _, accountID in
                    guard let accountID else { return }
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.2)) {
                        proxy.scrollTo(accountID, anchor: .center)
                    }
                }
            }
        }
        .frame(maxHeight: .infinity)
    }

    private var footer: some View {
        let retryIDs = selectedAgentRouterRetryIDs
        let shouldRetry = retriesUnconfirmedAgentRouter && !retryIDs.isEmpty
        return VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
            if !showsResults, store.batchCheckInProgress?.isRunning != true, !retryIDs.isEmpty {
                Toggle("为 \(retryIDs.count) 个待确认的 AgentRouter 账号重新登录领取", isOn: $retriesUnconfirmedAgentRouter)
                    .toggleStyle(.checkbox)
                Text("会先退出这些账号的官网会话，再重新登录。取消勾选可只核验结果。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            footerActions(retryIDs: shouldRetry ? retryIDs : [])
        }
    }

    private func footerActions(retryIDs: Set<UUID>) -> some View {
        HStack(spacing: 12) {
            if let progress = store.batchCheckInProgress, showsResults || progress.isRunning {
                if progress.isRunning {
                    Button(progress.isCancelling ? "正在停止" : "停止签到", action: store.cancelBatchCheckIn)
                        .disabled(progress.isCancelling)
                } else {
                    Button("重新选择账号") {
                        selectedAccountIDs = defaultSelection
                        retriesUnconfirmedAgentRouter = true
                        search = ""
                        showsResults = false
                        errorMessage = nil
                    }
                }
                Spacer()
                Button("关闭") { dismiss() }
                    .keyboardShortcut(.cancelAction)
            } else {
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(retryIDs.isEmpty ? "签到所选账号（\(selectedAccountIDs.count)）" : "签到并重登（\(selectedAccountIDs.count)）") {
                    do {
                        try store.startBatchCheckIn(
                            accountIDs: selectedAccountIDs.intersection(eligibleAccountIDs), retryUnconfirmedAccountIDs: retryIDs
                        )
                        showsResults = true
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(HubButtonStyle(primary: true))
                .keyboardShortcut(.defaultAction)
                .disabled(selectedAccountIDs.isEmpty || store.startupError != nil)
            }
        }
    }

    private func progressTitle(_ progress: BatchCheckInProgress) -> String {
        if progress.isCancelling { return progress.isRunning ? "正在停止" : "任务已停止" }
        return progress.isRunning ? "正在签到" : "签到已结束"
    }

    private func resultDescription(_ item: BatchCheckInItem) -> String {
        switch item.state {
        case .pending: "等待签到"
        case .running: "正在签到"
        case let .completed(status):
            status.isSuccessful ? status.title : "\(status.title(for: item.issue))。\(status.guidance(for: item.issue))"
        case let .failed(message), let .skipped(message): message
        }
    }

    private func resultSymbol(_ state: BatchCheckInItem.State) -> String {
        switch state {
        case .pending, .running: "clock"
        case let .completed(status): status.isSuccessful ? "checkmark.circle.fill" : "exclamationmark.circle"
        case .failed: "exclamationmark.circle"
        case .skipped: "minus.circle"
        }
    }

    private func resultColor(_ state: BatchCheckInItem.State) -> Color {
        switch state {
        case let .completed(status): status.isSuccessful ? .green : .orange
        case .failed: .orange
        case .pending, .running, .skipped: .secondary
        }
    }
}
