import SwiftUI

struct SiteAnnouncementsView: View {
    @ObservedObject var store: AccountStore
    let onSelectProvider: (UUID) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack {
                Text("站点公告")
                    .modifier(HubTheme.scaledFont(size: 19, weight: .semibold, design: .rounded))
                Spacer()
                Button { Task { await store.refreshAnnouncements() } } label: {
                    if store.isRefreshingAnnouncements {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新公告", systemImage: "arrow.clockwise")
                    }
                }
                .disabled(store.isRefreshingAnnouncements)
            }
            Text("启动时拉取，运行期间每 30 分钟刷新。需登录的公告沿用账号网页登录状态。")
                .modifier(HubTheme.scaledFont(size: 11))
                .foregroundStyle(.secondary)
            if let error = store.announcementCacheError {
                Text(error).foregroundStyle(.secondary).font(.caption)
            }
            if store.providers.isEmpty {
                Text("添加中转站后，这里会汇总站点公告。")
                    .foregroundStyle(.secondary).font(.callout)
            }
            ForEach(store.providers) { provider in
                let feed = store.visibleAnnouncementFeeds.first { $0.providerID == provider.id }
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(provider.name).font(.headline)
                        Text(provider.websiteURL == nil ? "未配置官网" : statusText(feed))
                            .font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        Button("查看账号") { onSelectProvider(provider.id) }
                            .buttonStyle(.borderless)
                    }
                    if let feed {
                        if !feed.message.isEmpty {
                            Text(feed.message).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if let fetchedAt = feed.fetchedAt {
                            Text("最近成功拉取：\(fetchedAt.formatted(date: .abbreviated, time: .shortened))\(feed.status == .succeeded ? "" : " · 显示上次内容")")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                        ForEach(feed.items) { item in
                            DisclosureGroup {
                                Text(verbatim: item.content)
                                    .font(.callout).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.vertical, 6)
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(verbatim: item.title).font(.callout).fontWeight(.medium)
                                    if let date = item.publicationDate {
                                        Text(date.formatted(date: .abbreviated, time: .shortened))
                                            .font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                    }
                }
                .padding(16)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 17, style: .continuous))
            }
        }
    }

    private func statusText(_ feed: SiteAnnouncementFeed?) -> String {
        guard let feed else { return store.isRefreshingAnnouncements ? "正在拉取" : "等待拉取" }
        switch feed.status {
        case .succeeded: return feed.items.isEmpty ? "暂无公告" : "\(feed.items.count) 条"
        case .needsLogin: return "需要登录"
        case .unsupported: return "接口暂不支持"
        case .failed: return "拉取失败"
        }
    }
}
