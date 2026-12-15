import AppKit
import SwiftUI

struct WorkbenchDashboardView: View {
    @ObservedObject var store: AccountStore
    let providers: [RelayProvider]
    let onSelectProvider: (UUID) -> Void
    let onOpenCommunitySites: () -> Void
    let onAddProvider: () -> Void
    let onBatchCheckIn: () -> Void
    let onBatchBalanceProbe: () -> Void
    let batchCheckInProgress: BatchCheckInProgress?
    let isBatchBalanceProbeRunning: Bool
    let hasActiveBalanceProbe: Bool
    let batchBalanceProbeMessage: String?
    let batchBalanceProbeError: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                summaryRibbon
                providersSection
                SiteAnnouncementsView(store: store, onSelectProvider: onSelectProvider)
                modelsSection
            }
            .padding(.horizontal, 24)
            .padding(.top, 28)
            .padding(.bottom, 34)
            .frame(maxWidth: 1120, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(HubTheme.canvas)
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                headerTitle
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 8)
                headerActions
                    .fixedSize(horizontal: true, vertical: false)
            }
            .frame(maxWidth: .infinity)

            VStack(alignment: .leading, spacing: 12) {
                headerTitle
                HStack {
                    Spacer(minLength: 0)
                    headerActions
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var headerActions: some View {
        VStack(alignment: .trailing, spacing: 6) {
            HStack(spacing: 8) {
                Button(action: onBatchCheckIn) {
                    if let progress = batchCheckInProgress, progress.isRunning {
                        Label("签到进度 \(progress.completedCount)/\(progress.items.count)", systemImage: "calendar.badge.clock")
                    } else {
                        Label("批量签到", systemImage: "calendar.badge.checkmark")
                    }
                }
                .buttonStyle(.bordered)
                .tint(HubTheme.accent)
                .controlSize(.regular)
                .disabled(providers.flatMap(\.accounts).isEmpty)

                Button(action: onBatchBalanceProbe) {
                    if isBatchBalanceProbeRunning {
                        ProgressView()
                            .controlSize(.small)
                        Text("正在探测余额")
                    } else {
                        Label("批量探测余额", systemImage: "arrow.clockwise.circle")
                    }
                }
                .buttonStyle(.bordered)
                .tint(HubTheme.accent)
                .controlSize(.regular)
                .disabled(isBatchBalanceProbeRunning || hasActiveBalanceProbe || !hasBalanceProbeAccounts)

                Button(action: onOpenCommunitySites) {
                    Label("公益站目录", systemImage: "heart.text.square")
                        .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .tint(HubTheme.accent)
                .controlSize(.regular)

                addProviderButton
            }
            .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))

            if let batchBalanceProbeError {
                Label(batchBalanceProbeMessage ?? batchBalanceProbeError, systemImage: "exclamationmark.circle.fill")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.red)
                    .lineLimit(1)
                    .help(batchBalanceProbeError)
            } else if let batchBalanceProbeMessage {
                Label(batchBalanceProbeMessage, systemImage: "checkmark.circle.fill")
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                    .foregroundStyle(.green)
                    .lineLimit(1)
                    .help(batchBalanceProbeMessage)
            }
        }
    }

    private var headerTitle: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("工作台")
                .modifier(HubTheme.scaledFont(size: 29, weight: .semibold, design: .rounded))
                .foregroundStyle(.primary)

            Text("中转站、账号与 API Key，一处管理。")
                .modifier(HubTheme.scaledFont(size: 12, weight: .medium))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var addProviderButton: some View {
        Button(action: onAddProvider) {
            Label("添加中转站", systemImage: "plus")
                .modifier(HubTheme.scaledFont(size: 12, weight: .semibold))
                .padding(.horizontal, 2)
        }
        .buttonStyle(.borderedProminent)
        .tint(HubTheme.accent)
        .controlSize(.regular)
    }

    private var summaryRibbon: some View {
        LazyVGrid(
            columns: Array(repeating: GridItem(.flexible(minimum: 70), spacing: 12), count: 5),
            alignment: .leading,
            spacing: 12
        ) {
            ForEach(metrics) { metric in
                DashboardMetricView(metric: metric)
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 20)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.68), lineWidth: 1)
        }
    }

    private var modelsSection: some View {
        let models = Array(Set(providers.flatMap(\.accounts).flatMap(\.syncedModels))).sorted()
        return VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 9) {
                Text("全站模型目录")
                    .modifier(HubTheme.scaledFont(size: 19, weight: .semibold, design: .rounded))
                Text(models.count.formatted())
                    .modifier(HubTheme.scaledFont(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(HubTheme.accent)
                Spacer()
            }

            if models.isEmpty {
                Text("登录账号并配置站点模型目录接口后，模型会汇总显示在这里。")
                    .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(17)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 150, maximum: 270), spacing: 9)],
                    alignment: .leading,
                    spacing: 9
                ) {
                    ForEach(models, id: \.self) { model in
                        Text(model)
                            .modifier(HubTheme.scaledFont(size: 10, weight: .medium, design: .monospaced))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(HubTheme.separator.opacity(0.52), lineWidth: 1)
                            }
                    }
                }
            }
        }
    }

    private var providersSection: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(alignment: .center, spacing: 12) {
                Text("中转站")
                    .modifier(HubTheme.scaledFont(size: 19, weight: .semibold, design: .rounded))

                Text(providers.count.formatted())
                    .modifier(HubTheme.scaledFont(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(HubTheme.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(HubTheme.accent.opacity(0.09), in: Capsule())

                Spacer(minLength: 8)
            }

            if providers.isEmpty {
                emptyProvidersState
            } else {
                LazyVGrid(
                    columns: [GridItem(.adaptive(minimum: 210, maximum: 320), spacing: 12)],
                    alignment: .leading,
                    spacing: 14
                ) {
                    ForEach(providers) { provider in
                        ProviderOverviewCard(provider: provider) {
                            onSelectProvider(provider.id)
                        }
                    }
                }
            }
        }
    }

    private var emptyProvidersState: some View {
        emptyProviderDescription
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 19, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.68), lineWidth: 1)
        }
    }

    private var emptyProviderDescription: some View {
        HStack(spacing: 15) {
            Image(systemName: "server.rack")
                .modifier(HubTheme.scaledFont(size: 21, weight: .medium))
                .foregroundStyle(HubTheme.accent)
                .frame(width: 48, height: 48)
                .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text("还没有中转站")
                    .modifier(HubTheme.scaledFont(size: 13, weight: .semibold))
                Text("使用工作台上方的“添加中转站”开始整理账号与密钥。")
                    .modifier(HubTheme.scaledFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var metrics: [DashboardMetric] {
        let keys = providers.flatMap(\.accounts).flatMap(\.keys)
        let accounts = providers.flatMap(\.accounts)

        return [
            DashboardMetric(title: "中转站", value: providers.count.formatted()),
            DashboardMetric(title: "账号", value: accounts.count.formatted()),
            DashboardMetric(title: "API Key", value: keys.count.formatted()),
            DashboardMetric(title: "已启用 Key", value: keys.filter(\.isEnabled).count.formatted()),
            DashboardMetric(title: "余额合计", value: BalanceSummary.text(for: accounts))
        ]
    }

    private var hasBalanceProbeAccounts: Bool {
        providers.contains { provider in
            provider.websiteURL != nil && !provider.accounts.isEmpty
        }
    }
}

private struct DashboardMetric: Identifiable {
    let title: String
    let value: String

    var id: String { title }
}

private struct DashboardMetricView: View {
    let metric: DashboardMetric

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(metric.value)
                .modifier(HubTheme.scaledFont(
                    size: metric.title == "余额合计" ? 13 : 23,
                    weight: .semibold,
                    design: .rounded
                ))
                .monospacedDigit()
                .foregroundStyle(HubTheme.accent)
                .contentTransition(.numericText())
                .lineLimit(1)
                .truncationMode(.tail)
                .minimumScaleFactor(metric.title == "余额合计" ? 0.55 : 0.75)
                .help(metric.value)

            Text(metric.title)
                .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 50, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

private struct ProviderOverviewCard: View {
    let provider: RelayProvider
    let action: () -> Void

    @State private var copiedAddressIdentifier: String?
    @State private var copyErrorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button(action: action) {
                HStack(spacing: 10) {
                    Image(systemName: "server.rack")
                        .modifier(HubTheme.scaledFont(size: 15, weight: .medium))
                        .foregroundStyle(HubTheme.accent)
                        .frame(width: 34, height: 34)
                        .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .accessibilityHidden(true)

                    Text(provider.name)
                        .modifier(HubTheme.scaledFont(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)

                    Spacer(minLength: 2)

                    Image(systemName: "chevron.right")
                        .modifier(HubTheme.scaledFont(size: 9, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开\(provider.name)")

            addressRow(title: "API", value: provider.baseURL, identifier: "api")
            addressRow(title: "官网", value: provider.websiteURL ?? "未填写", identifier: "website", isCopyable: provider.websiteURL != nil)

            Divider()

            HStack(spacing: 9) {
                overviewMetric(value: provider.accounts.count, label: "账号")
                overviewMetric(value: allKeys.count, label: "API Key")
                Spacer(minLength: 0)
            }

            Text(BalanceSummary.text(for: provider.accounts))
                .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .help(BalanceSummary.text(for: provider.accounts))
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.68), lineWidth: 1)
        }
        .shadow(color: HubTheme.accent.opacity(0.055), radius: 12, y: 4)
        .alert(
            "复制失败",
            isPresented: Binding(
                get: { copyErrorMessage != nil },
                set: { if !$0 { copyErrorMessage = nil } }
            )
        ) {
            Button("好", role: .cancel) { copyErrorMessage = nil }
        } message: {
            Text(copyErrorMessage ?? "请重试。")
        }
    }

    private func addressRow(title: String, value: String, identifier: String, isCopyable: Bool = true) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .modifier(HubTheme.scaledFont(size: 9, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 28, alignment: .leading)

            Text(value)
                .modifier(HubTheme.scaledFont(size: 9, weight: .medium, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
                .textSelection(.enabled)
                .help(value)
                .frame(maxWidth: .infinity, alignment: .leading)

            if isCopyable {
                Button(copiedAddressIdentifier == identifier ? "已复制" : "复制") {
                    NSPasteboard.general.clearContents()
                    guard NSPasteboard.general.setString(value, forType: .string) else {
                        copyErrorMessage = "无法复制\(title)地址。"
                        return
                    }
                    copiedAddressIdentifier = identifier
                }
                .buttonStyle(.plain)
                .modifier(HubTheme.scaledFont(size: 9, weight: .medium))
                .foregroundStyle(copiedAddressIdentifier == identifier ? Color.green : HubTheme.accent)
                .help("复制\(title)地址")
            }
        }
        .accessibilityElement(children: .combine)
    }

    private var allKeys: [APIKeyEntry] {
        provider.accounts.flatMap(\.keys)
    }

    private func overviewMetric(value: Int, label: String) -> some View {
        HStack(spacing: 4) {
            Text(value.formatted())
                .modifier(HubTheme.scaledFont(size: 10, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)

            Text(label)
                .modifier(HubTheme.scaledFont(size: 9, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}
