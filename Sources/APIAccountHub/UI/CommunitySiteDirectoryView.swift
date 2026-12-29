import AppKit
import SwiftUI

struct CommunitySiteDirectoryView: View {
    let sites: [CommunitySite]
    let updatedAt: Date?
    let isRefreshing: Bool
    let statusMessage: String?
    let onRefresh: () -> Void
    let onCreateProvider: (CommunitySite) -> Void

    @State private var search = ""
    @State private var showsNetworkSettingsError = false

    var body: some View {
        let filter = WorkbenchFilter(search)
        let results = sites.filter { filter.matches($0.suggestedProviderName) }
        return ScrollView {
            VStack(alignment: .leading, spacing: HubTheme.Layout.sectionSpacing) {
                HStack(alignment: .top, spacing: HubTheme.Layout.cardPadding) {
                    VStack(alignment: .leading, spacing: 7) {
                        HubPageTitle(title: "公益站目录")
                        Label("站点地址已隐藏，复制后可粘贴查看。", systemImage: "eye.slash")
                            .modifier(HubTheme.scaledFont(size: 12))
                            .foregroundStyle(.secondary)
                        if let updatedAt {
                            Label("更新于 \(updatedAt.formatted(date: .abbreviated, time: .shortened))", systemImage: "clock")
                                .modifier(HubTheme.scaledFont(size: 11))
                                .foregroundStyle(.secondary)
                        }
                        if let statusMessage {
                            Text(statusMessage)
                                .modifier(HubTheme.scaledFont(size: 11))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Spacer(minLength: 8)

                    Button(action: onRefresh) {
                        if isRefreshing {
                            HStack { ProgressView().controlSize(.small); Text("刷新中…") }
                        } else {
                            Label("刷新目录", systemImage: "arrow.clockwise")
                        }
                    }
                    .buttonStyle(HubButtonStyle())
                    .disabled(isRefreshing)
                }

                HubSearchField(prompt: "搜索公益站名称", text: $search)
                if sites.isEmpty {
                    ContentUnavailableView {
                        Label("当前没有可用公益站", systemImage: "heart.text.square")
                    } description: {
                        Text("请检查网络连接后刷新目录。")
                    }
                    .frame(maxWidth: .infinity, minHeight: 340)
                    .hubPanel()
                } else if results.isEmpty {
                    HubNoMatches { search = "" }
                } else {
                    let spacing = HubTheme.Layout.cardSpacing
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: spacing)], spacing: spacing) {
                        ForEach(results) { site in siteCard(site) }
                    }
                    if let site = results.first(where: isOpenMinds) {
                        HStack(spacing: HubTheme.Layout.cardSpacing) {
                            Label("\(site.suggestedProviderName) 提示同一网络领取账号过多时，可断开 VPN 后重新打开邀请链接。", systemImage: "info.circle")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                            Button("打开 VPN 设置", systemImage: "network", action: openVPNSettings)
                                .buttonStyle(HubButtonStyle())
                                .fixedSize()
                        }
                    }
                }
            }
            .hubPage()
        }
        .alert("无法打开网络设置", isPresented: $showsNetworkSettingsError) {
            Button("好", role: .cancel) {}
        } message: {
            Text("请在系统设置或 VPN 客户端中手动断开 VPN。")
        }
    }

    private func siteCard(_ site: CommunitySite) -> some View {
        VStack(spacing: HubTheme.Layout.controlSpacing) {
            HStack(spacing: HubTheme.Layout.controlSpacing) {
                Image(systemName: "heart.fill").hubGlassIcon(size: 36)
                Text(site.suggestedProviderName).font(.system(size: 16, weight: .semibold))
                    .lineLimit(1).help(site.suggestedProviderName)
                Spacer(minLength: 0)
                Button("创建中转站", systemImage: "plus") { onCreateProvider(site) }
                    .buttonStyle(HubButtonStyle()).fixedSize()
            }
            Divider()
            HStack(spacing: HubTheme.Layout.cardSpacing) {
                HubCopyButton(title: "复制邀请链接", value: site.invitationURL)
                Spacer(minLength: 0)
                HubCopyButton(title: "复制 API 地址", value: site.apiBaseURL)
            }
        }
        .padding(.vertical, 22)
        .padding(.horizontal, HubTheme.Layout.cardPadding)
        .hubPanel(interactive: true)
    }

    private func isOpenMinds(_ site: CommunitySite) -> Bool {
        guard let host = URLComponents(string: site.invitationURL)?.host?.lowercased() else { return false }
        return host == "openminds.one" || host.hasSuffix(".openminds.one")
    }

    private func openVPNSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension"),
              NSWorkspace.shared.open(url)
        else {
            showsNetworkSettingsError = true
            return
        }
    }
}
