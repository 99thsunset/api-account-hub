import SwiftUI

struct WorkbenchDashboardView: View {
    let providers: [RelayProvider]
    let onSelectProvider: (UUID) -> Void
    let onAddProvider: () -> Void
    let onBatchCheckIn: () -> Void
    let batchCheckInProgress: BatchCheckInProgress?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                header
                summaryRibbon
                providersSection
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
                Spacer(minLength: 8)
                headerActions
            }
            .fixedSize(horizontal: true, vertical: false)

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
        HStack(spacing: 10) {
            Button(action: onBatchCheckIn) {
                if let progress = batchCheckInProgress, progress.isRunning {
                    Label("签到进度 \(progress.completedCount)/\(progress.items.count)", systemImage: "calendar.badge.clock")
                } else {
                    Label("批量签到", systemImage: "calendar.badge.checkmark")
                }
            }
            .disabled(providers.flatMap(\.accounts).isEmpty)
            addProviderButton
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
            columns: [GridItem(.adaptive(minimum: 108, maximum: 190), spacing: 18)],
            alignment: .leading,
            spacing: 16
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
                    columns: [GridItem(.adaptive(minimum: 310, maximum: 560), spacing: 14)],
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
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 15) {
                emptyProviderDescription
                Spacer(minLength: 4)
                emptyProviderButton
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 12) {
                emptyProviderDescription
                HStack {
                    Spacer(minLength: 0)
                    emptyProviderButton
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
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
                Text("添加官网和 API 请求地址，开始整理账号与密钥。")
                    .modifier(HubTheme.scaledFont(size: 11))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var emptyProviderButton: some View {
        Button("添加中转站", systemImage: "plus", action: onAddProvider)
            .buttonStyle(.borderedProminent)
            .tint(HubTheme.accent)
            .controlSize(.small)
    }

    private var metrics: [DashboardMetric] {
        let accounts = providers.reduce(0) { $0 + $1.accounts.count }
        let keys = providers.flatMap(\.accounts).flatMap(\.keys)
        let accountsWithBalance = providers.flatMap(\.accounts).filter { $0.balance != nil }
        let modelCount = Set(providers.flatMap(\.accounts).flatMap(\.syncedModels)).count

        return [
            DashboardMetric(title: "中转站", value: providers.count.formatted()),
            DashboardMetric(title: "账号", value: accounts.formatted()),
            DashboardMetric(title: "API Key", value: keys.count.formatted()),
            DashboardMetric(title: "已启用", value: keys.filter(\.isEnabled).count.formatted()),
            DashboardMetric(title: "余额数据", value: accountsWithBalance.count.formatted()),
            DashboardMetric(title: "站点模型", value: modelCount.formatted())
        ]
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
                .modifier(HubTheme.scaledFont(size: 23, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(HubTheme.accent)
                .contentTransition(.numericText())
                .lineLimit(1)
                .minimumScaleFactor(0.75)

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

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 11) {
                    Image(systemName: "server.rack")
                        .modifier(HubTheme.scaledFont(size: 16, weight: .medium))
                        .foregroundStyle(HubTheme.accent)
                        .frame(width: 40, height: 40)
                        .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .accessibilityHidden(true)

                    VStack(alignment: .leading, spacing: 3) {
                        Text(provider.name)
                            .modifier(HubTheme.scaledFont(size: 14, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)

                        Text(websiteLabel)
                            .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .modifier(HubTheme.scaledFont(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                Text(provider.baseURL)
                    .modifier(HubTheme.scaledFont(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)

                Divider()

                HStack(spacing: 16) {
                    overviewMetric(value: provider.accounts.count, label: "账号")
                    overviewMetric(value: allKeys.count, label: "API Key")
                    overviewMetric(value: enabledKeys.count, label: "已启用")
                    Spacer(minLength: 0)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .strokeBorder(HubTheme.separator.opacity(0.68), lineWidth: 1)
            }
            .shadow(color: HubTheme.accent.opacity(0.055), radius: 12, y: 4)
            .contentShape(RoundedRectangle(cornerRadius: 19, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开\(provider.name)，\(provider.accounts.count) 个账号，\(allKeys.count) 个 API Key")
    }

    private var allKeys: [APIKeyEntry] {
        provider.accounts.flatMap(\.keys)
    }

    private var enabledKeys: [APIKeyEntry] {
        allKeys.filter(\.isEnabled)
    }

    private var websiteLabel: String {
        guard let websiteURL = provider.websiteURL else { return "官网未填写" }
        return URL(string: websiteURL)?.host ?? websiteURL
    }

    private func overviewMetric(value: Int, label: String) -> some View {
        HStack(spacing: 4) {
            Text(value.formatted())
                .modifier(HubTheme.scaledFont(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.primary)

            Text(label)
                .modifier(HubTheme.scaledFont(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
        }
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityElement(children: .combine)
    }
}
