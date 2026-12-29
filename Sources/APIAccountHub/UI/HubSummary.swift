import SwiftUI

struct HubSummary: View {
    let providers: [RelayProvider]
    var isDetail = false
    let showsPending: Bool
    let onTogglePending: () -> Void
    @State private var showsBalances = false

    var body: some View {
        let metrics = WorkbenchMetrics(providers: providers)
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) {
                counts(metrics).frame(minWidth: isDetail ? 170 : 240)
                keyStatus(metrics).frame(minWidth: 190)
                checkIns(metrics).frame(minWidth: 168)
                balance(metrics).frame(minWidth: 184)
            }
            VStack(spacing: HubTheme.Layout.cardSpacing) {
                HStack(spacing: HubTheme.Layout.cardSpacing) {
                    counts(metrics)
                    keyStatus(metrics)
                }
                HStack(spacing: HubTheme.Layout.cardSpacing) {
                    checkIns(metrics)
                    balance(metrics)
                }
            }
        }
        .monospacedDigit()
    }

    private func counts(_ metrics: WorkbenchMetrics) -> some View {
        HStack(spacing: HubTheme.Layout.controlSpacing) {
            if !isDetail {
                metric("中转站", symbol: "server.rack", value: metrics.providerCount)
                Divider().frame(height: 68).opacity(0.5)
            }
            metric("账号", symbol: "person.2.fill", value: metrics.accountCount)
            Divider().frame(height: 68).opacity(0.5)
            metric("模型", symbol: "square.stack.3d.up.fill", value: metrics.modelCount)
                .help("各站点同步的模型去重后合计，不包含仅在 Key 测试中发现的模型")
        }
        .summaryPanel()
    }

    private func metric(_ title: String, symbol: String, value: Int) -> some View {
        VStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(HubTheme.orange.gradient)
                .frame(height: 24)
            Text(value.formatted())
                .font(.system(size: 22, weight: .semibold, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.75)
            Text(title).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(title)
        .accessibilityValue(value.formatted())
    }

    private func keyStatus(_ metrics: WorkbenchMetrics) -> some View {
        HStack(spacing: HubTheme.Layout.cardSpacing) {
            ZStack {
                Circle().stroke(HubTheme.orange.opacity(0.12), lineWidth: 6)
                if let fraction = metrics.enabledFraction {
                    if fraction > 0 {
                        Circle().trim(from: 0, to: fraction)
                            .stroke(HubTheme.orange.gradient, style: StrokeStyle(lineWidth: 6, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                    }
                    Text(fraction.formatted(.percent.precision(.fractionLength(0))))
                        .font(.system(size: 17, weight: .semibold, design: .rounded))
                } else {
                    Text("—").foregroundStyle(.secondary)
                }
            }
            .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                Text("已启用 Key").font(.system(size: 13, weight: .medium)).lineLimit(1)
                ratio(metrics.enabledKeys, metrics.keyCount)
            }
        }
        .summaryPanel()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("API Key 启用比例")
        .accessibilityValue("共 \(metrics.keyCount) 个，已启用 \(metrics.enabledKeys) 个")
        .help("\(metrics.keyCount) 个 API Key，已启用 \(metrics.enabledKeys) 个")
    }

    private func checkIns(_ metrics: WorkbenchMetrics) -> some View {
        Button(action: onTogglePending) {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    caption("今日签到", symbol: "calendar.badge.checkmark")
                    Spacer(minLength: 0)
                    Image(systemName: showsPending ? "line.3.horizontal.decrease.circle.fill" : "chevron.right")
                        .foregroundStyle(showsPending ? HubTheme.accent : Color.secondary)
                }
                ratio(metrics.completedToday, metrics.checkInCount)
                ProgressView(value: Double(metrics.completedToday), total: Double(max(1, metrics.checkInCount)))
                    .progressViewStyle(HubProgressStyle())
                    .accessibilityHidden(true)
            }
            .summaryPanel(interactive: metrics.checkInCount > 0 || showsPending)
            .contentShape(RoundedRectangle(cornerRadius: HubTheme.Layout.panelRadius))
        }
        .buttonStyle(.plain)
        .disabled(metrics.checkInCount == 0 && !showsPending)
        .accessibilityAddTraits(showsPending ? .isSelected : [])
        .accessibilityLabel("今日签到")
        .accessibilityValue("已配置官网 \(metrics.checkInCount) 个账号，已签到 \(metrics.completedToday) 个")
        .accessibilityHint(showsPending ? "取消待签到筛选" : "筛选今日待签到账号")
        .help(showsPending ? "取消待签到筛选" : "仅统计已配置官网的账号，点击筛选今日待签到账号")
    }

    private func balance(_ metrics: WorkbenchMetrics) -> some View {
        Button { showsBalances = true } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 4) {
                    caption("余额合计", symbol: "wallet.bifold.fill")
                    Spacer(minLength: 0)
                    if metrics.balances.count > 2 {
                        Text("+\(metrics.balances.count - 2)").font(.caption).foregroundStyle(HubTheme.accent)
                    }
                    if !metrics.balances.isEmpty {
                        Image(systemName: "chevron.down").font(.caption).foregroundStyle(.secondary)
                    }
                }
                if metrics.balances.isEmpty {
                    Text("暂无余额数据").foregroundStyle(.secondary)
                } else {
                    ForEach(metrics.balances.prefix(2)) { total in
                        balanceLine(total, compact: true)
                    }
                }
            }
            .summaryPanel(interactive: !metrics.balances.isEmpty)
            .contentShape(RoundedRectangle(cornerRadius: HubTheme.Layout.panelRadius))
        }
        .buttonStyle(.plain)
        .disabled(metrics.balances.isEmpty)
        .help("\(metrics.balanceCount) 个账号，查看全部 \(metrics.balances.count) 种余额")
        .popover(isPresented: $showsBalances, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: HubTheme.Layout.cardSpacing) {
                Text("余额合计 · \(metrics.balanceCount) 个账号").font(.headline)
                Divider()
                ScrollView {
                    VStack(spacing: HubTheme.Layout.controlSpacing) {
                        ForEach(metrics.balances) { total in
                            balanceLine(total, compact: false)
                        }
                    }
                }
                .frame(maxHeight: 260)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
            }
            .padding(HubTheme.Layout.cardPadding)
            .frame(width: 280)
        }
    }

    private func balanceLine(_ total: BalanceTotal, compact: Bool) -> some View {
        HStack(spacing: 6) {
            Text(total.unit ?? "未标单位").font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 0)
            Text(compact ? total.formattedValue : NSDecimalNumber(decimal: total.value).stringValue)
                .font(.system(size: compact ? 17 : 15, weight: .semibold, design: .rounded))
                .foregroundStyle(HubTheme.accent)
        }
        .lineLimit(compact ? 1 : nil)
    }

    private func caption(_ title: String, symbol: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(HubTheme.orange.gradient)
                .frame(width: 24, height: 24)
            Text(title).foregroundStyle(.secondary).lineLimit(1)
        }
        .font(.system(size: 13, weight: .medium))
    }

    private func ratio(_ value: Int, _ total: Int) -> some View {
        HStack(alignment: .lastTextBaseline, spacing: 4) {
            Text(value.formatted()).font(.system(size: 22, weight: .semibold, design: .rounded))
            Text("/ \(total.formatted())").foregroundStyle(.secondary).font(.system(size: 13))
        }
        .lineLimit(1).minimumScaleFactor(0.75)
    }
}

private extension View {
    func summaryPanel(interactive: Bool = false) -> some View {
        padding(.horizontal, HubTheme.Layout.cardPadding)
            .padding(.vertical, HubTheme.Layout.cardPadding)
            .frame(maxWidth: .infinity, minHeight: 108)
            .hubPanel(interactive: interactive)
    }
}
