import SwiftUI

struct BatchCheckInSheet: View {
    @ObservedObject var store: AccountStore
    var providerID: UUID?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedAccountIDs = Set<UUID>()
    @State private var showsResults = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text("批量签到")
                    .font(.title2.weight(.semibold))
                Text("按顺序执行所选账号，自动跳过今日已签到的账号。需要登录或验证的账号会显示处理提示。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(20)

            if let progress = store.batchCheckInProgress, showsResults || progress.isRunning {
                progressContent(progress)
            } else {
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
                .padding(16)
        }
        .background(HubTheme.canvas)
        .tint(HubTheme.accent)
        .frame(minWidth: 520, idealWidth: 620, minHeight: 580, idealHeight: 700)
        .onAppear {
            selectedAccountIDs = eligibleAccountIDs
            showsResults = store.batchCheckInProgress.map { $0.isRunning || providerID == nil } ?? false
        }
        .onChange(of: store.providers) { _, _ in
            selectedAccountIDs.formIntersection(eligibleAccountIDs)
        }
    }

    private var scopedProviders: [RelayProvider] {
        store.providers.filter { providerID == nil || $0.id == providerID }
    }

    private var eligibleAccountIDs: Set<UUID> {
        Set(scopedProviders.filter { $0.websiteURL != nil }.flatMap(\.accounts).filter {
            $0.checkInRecord?.completedToday() != true && !store.checkingInAccountIDs.contains($0.id)
        }.map(\.id))
    }

    private var selectionContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Button("全选待签到") { selectedAccountIDs = eligibleAccountIDs }
                    .disabled(eligibleAccountIDs.isEmpty)
                Button("清空") { selectedAccountIDs = [] }
                    .disabled(selectedAccountIDs.isEmpty)
                Spacer()
                Text("已选 \(selectedAccountIDs.count) 个账号")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 12)

            if scopedProviders.flatMap(\.accounts).isEmpty {
                ContentUnavailableView("还没有账号", systemImage: "person.crop.circle", description: Text("添加账号并登录官网后即可批量签到。"))
            } else {
                List {
                    ForEach(scopedProviders.filter { !$0.accounts.isEmpty }) { provider in
                        Section(provider.name) {
                            ForEach(provider.accounts) { account in
                                accountChoice(account, provider: provider)
                            }
                        }
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
            }
        }
        .frame(maxHeight: .infinity)
    }

    private func accountChoice(_ account: ProviderAccount, provider: RelayProvider) -> some View {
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
                Text(selectionStatus(account, provider: provider))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .disabled(!eligibleAccountIDs.contains(account.id))
        .padding(.vertical, 4)
    }

    private func selectionStatus(_ account: ProviderAccount, provider: RelayProvider) -> String {
        if account.checkInRecord?.completedToday() == true { return "今日已签到" }
        if store.checkingInAccountIDs.contains(account.id) { return "正在签到" }
        if provider.websiteURL == nil { return "请补充官网地址" }
        return "待签到"
    }

    private func progressContent(_ progress: BatchCheckInProgress) -> some View {
        let runningItem = progress.items.first(where: { $0.state == .running })
        let visibleItems = progress.items.filter { $0.state != .pending }

        return VStack(alignment: .leading, spacing: 12) {
            if progress.isRunning {
                CheckInLoadingAnimationView(
                    videoResourceName: "api-queue-checkin",
                    posterResourceName: "api-queue-checkin-poster",
                    title: "YOUNG API DAY",
                    status: "正在依次签到…",
                    accessibilityLabel: "批量签到队列动画，账号正在依次签到"
                )
                .aspectRatio(16.0 / 9.0, contentMode: .fit)
                .padding(.horizontal, 20)
            }

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(progress.isCancelling ? (progress.isRunning ? "正在停止" : "任务已停止") : progress.isRunning ? "正在签到" : "签到已结束")
                        .font(.headline)
                    Spacer()
                    Text("\(progress.completedCount) / \(progress.items.count)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                ProgressView(value: Double(progress.completedCount), total: Double(max(1, progress.items.count)))
                Text("成功 \(progress.successfulCount) 个，逐项结果见下方。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 20)

            if let runningItem {
                VStack(alignment: .leading, spacing: 5) {
                    Text("当前账号 · \(progress.completedCount + 1)/\(progress.items.count)")
                        .font(.subheadline.weight(.medium))
                    Text("\(runningItem.providerName) / \(runningItem.accountName)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                .accessibilityElement(children: .combine)
                .padding(.horizontal, 20)
            }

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
                            Text(resultDescription(item.state))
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
        HStack(spacing: 12) {
            if let progress = store.batchCheckInProgress, showsResults || progress.isRunning {
                if progress.isRunning {
                    Button(progress.isCancelling ? "正在停止" : "停止签到", action: store.cancelBatchCheckIn)
                        .disabled(progress.isCancelling)
                } else {
                    Button("重新选择账号") {
                        selectedAccountIDs = eligibleAccountIDs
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
                Button("签到所选账号（\(selectedAccountIDs.count)）") {
                    do {
                        try store.startBatchCheckIn(accountIDs: selectedAccountIDs)
                        showsResults = true
                        errorMessage = nil
                    } catch {
                        errorMessage = error.localizedDescription
                    }
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(selectedAccountIDs.isEmpty || store.startupError != nil)
            }
        }
    }

    private func resultDescription(_ state: BatchCheckInItem.State) -> String {
        switch state {
        case .pending: "等待签到"
        case .running: "正在签到"
        case let .completed(status): status.isSuccessful ? status.title : "\(status.title)。\(status.guidance)"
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
