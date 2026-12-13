import AppKit
import SwiftUI

struct CommunitySiteDirectoryView: View {
    let sites: [CommunitySite]
    let onCreateProvider: (CommunitySite) -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                VStack(alignment: .leading, spacing: 7) {
                    Text("公益站目录")
                        .modifier(HubTheme.scaledFont(size: 27, weight: .semibold, design: .rounded))
                        .foregroundStyle(.primary)
                    Text("软件预置并维护公益站目录，可直接创建中转站。")
                        .modifier(HubTheme.scaledFont(size: 12))
                        .foregroundStyle(.secondary)
                }

                if sites.isEmpty {
                    ContentUnavailableView {
                        Label("当前没有可用公益站", systemImage: "heart.text.square")
                    } description: {
                        Text("公益站目录由软件维护更新，请稍后再试。")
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

            addressRow(title: "邀请链接", value: site.invitationURL, canOpen: true)
            addressRow(title: "API 调用地址", value: site.apiBaseURL, canOpen: false)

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

    private func addressRow(title: String, value: String, canOpen: Bool) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(title)
                .modifier(HubTheme.scaledFont(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 82, alignment: .leading)

            Text(value)
                .modifier(HubTheme.scaledFont(size: 11, weight: .regular, design: .monospaced))
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if canOpen, let url = URL(string: value) {
                Link(destination: url) {
                    Image(systemName: "arrow.up.right.square")
                }
                .help("打开邀请链接")
            }

            Button {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(value, forType: .string)
            } label: {
                Image(systemName: "doc.on.doc")
            }
            .buttonStyle(.plain)
            .foregroundStyle(HubTheme.accent)
            .help("复制\(title)")
        }
    }
}
