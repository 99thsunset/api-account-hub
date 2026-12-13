import AppKit
import SwiftUI

struct CommunitySiteDirectoryView: View {
    let sites: [CommunitySite]
    let updatedAt: Date?
    let isRefreshing: Bool
    let statusMessage: String?
    let onRefresh: () -> Void
    let onCreateProvider: (CommunitySite) -> Void

    @State private var copiedAddressTitle: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text("公益站目录")
                            .modifier(HubTheme.scaledFont(size: 27, weight: .semibold, design: .rounded))
                            .foregroundStyle(.primary)
                        Text("目录会自动更新。站点地址已隐藏，点击复制后粘贴即可查看。")
                            .modifier(HubTheme.scaledFont(size: 12))
                            .foregroundStyle(.secondary)
                        if let updatedAt {
                            Text("最近更新：\(updatedAt.formatted(date: .abbreviated, time: .shortened))")
                                .modifier(HubTheme.scaledFont(size: 11))
                                .foregroundStyle(.tertiary)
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
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Label("刷新目录", systemImage: "arrow.clockwise")
                        }
                    }
                    .disabled(isRefreshing)
                }

                if sites.isEmpty {
                    ContentUnavailableView {
                        Label("当前没有可用公益站", systemImage: "heart.text.square")
                    } description: {
                        Text("请检查网络连接后刷新目录。")
                    }
                    .frame(maxWidth: .infinity, minHeight: 340)
                    .background(HubTheme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                } else {
                    LazyVStack(spacing: 13) {
                        ForEach(sites) { site in
                            siteCard(site)
                        }
                    }
                }
            }
            .padding(.horizontal, 22)
            .padding(.top, 24)
            .padding(.bottom, 34)
            .frame(maxWidth: 1080, alignment: .leading)
            .frame(maxWidth: .infinity, alignment: .top)
        }
        .background(HubTheme.canvas)
    }

    private func siteCard(_ site: CommunitySite) -> some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 19, weight: .medium))
                    .foregroundStyle(HubTheme.accent)
                    .frame(width: 42, height: 42)
                    .background(HubTheme.accent.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))

                VStack(alignment: .leading, spacing: 3) {
                    Text(site.suggestedProviderName)
                        .modifier(HubTheme.scaledFont(size: 16, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text("公益站")
                        .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                        .foregroundStyle(.secondary)
                }

                Spacer(minLength: 5)
            }

            addressRow(title: "邀请链接", value: site.invitationURL)
            addressRow(title: "API 调用地址", value: site.apiBaseURL)

            HStack {
                Spacer()
                Button {
                    onCreateProvider(site)
                } label: {
                    Label("创建中转站", systemImage: "plus.app")
                }
                .buttonStyle(.borderedProminent)
                .tint(HubTheme.accent)
            }
        }
        .padding(18)
        .background(HubTheme.surface, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 17, style: .continuous)
                .strokeBorder(HubTheme.separator.opacity(0.7), lineWidth: 1)
        }
    }

    private func addressRow(title: String, value: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            Text("地址已隐藏 · 复制后粘贴查看")
                .modifier(HubTheme.scaledFont(size: 11))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                NSPasteboard.general.clearContents()
                copiedAddressTitle = NSPasteboard.general.setString(value, forType: .string) ? title : nil
            } label: {
                Label(copiedAddressTitle == title ? "已复制" : "复制", systemImage: copiedAddressTitle == title ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
            .foregroundStyle(HubTheme.accent)
            .help("复制后粘贴即可查看")
        }
    }
}
