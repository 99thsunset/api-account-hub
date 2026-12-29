import SwiftUI

struct SiteAnnouncementsView: View {
    @ObservedObject var store: AccountStore
    @Binding var search: String
    let onSelectProvider: (UUID) -> Void

    var body: some View {
        let filter = WorkbenchFilter(search)
        let feeds = store.visibleAnnouncementFeeds
        let providers = store.providers.filter { provider in
            filter.matches(provider.name) || feeds.first(where: { $0.providerID == provider.id })?.items.contains {
                $0.matches(filter)
            } == true
        }
        return LazyVStack(alignment: .leading, spacing: HubTheme.Layout.cardSpacing) {
            HStack {
                Label("每 30 分钟刷新一次", systemImage: "clock.arrow.circlepath")
                    .font(.callout).foregroundStyle(.secondary)
                    .help("需登录的公告沿用账号网页登录状态。")
                    .fixedSize(horizontal: false, vertical: true)
                Spacer()
                Button { Task { await store.refreshAnnouncements() } } label: {
                    if store.isRefreshingAnnouncements {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("刷新公告", systemImage: "arrow.clockwise")
                    }
                }
                .buttonStyle(HubButtonStyle())
                .disabled(store.isRefreshingAnnouncements)
            }
            if let error = store.announcementCacheError {
                Text(error).foregroundStyle(.secondary).font(.caption)
            }
            if store.providers.isEmpty {
                Text("添加中转站后，这里会汇总站点公告。")
                    .foregroundStyle(.secondary).font(.callout)
            } else if providers.isEmpty {
                HubNoMatches { search = "" }
            }
            ForEach(providers) { provider in
                let feed = feeds.first { $0.providerID == provider.id }
                VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                    HStack {
                        Image(systemName: "megaphone.fill").hubGlassIcon(size: 36)
                        Text(provider.name).font(.system(size: 16, weight: .semibold))
                            .lineLimit(1).help(provider.name)
                        if provider.websiteURL == nil || feed?.status != .succeeded || feed?.items.isEmpty == true {
                            Text(provider.websiteURL == nil ? "未配置官网" : statusText(feed))
                                .font(.caption).foregroundStyle(.secondary).fixedSize()
                        }
                        Spacer()
                        Button("查看账号", systemImage: "person.2") { onSelectProvider(provider.id) }
                            .buttonStyle(HubButtonStyle()).fixedSize()
                    }
                    .help(feed?.fetchedAt.map { "最近成功拉取：\($0.formatted(date: .abbreviated, time: .shortened))" } ?? "")
                    if let feed {
                        if !feed.message.isEmpty {
                            Text(feed.message).font(.caption).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        if feed.status != .succeeded, let fetchedAt = feed.fetchedAt {
                            Text("显示上次内容 · \(fetchedAt.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        let items = feed.newestFirst
                        if let latest = items.first {
                            AnnouncementItemView(item: latest)
                        }
                        if items.count > 1 {
                            let history = items.dropFirst()
                            let matchesHistory = !filter.matches(provider.name) && history.contains { $0.matches(filter) }
                            AnnouncementHistory(items: history, suggestedSearch: matchesHistory ? filter.query : "")
                        }
                    }
                }
                .padding(HubTheme.Layout.cardPadding)
                .frame(maxWidth: .infinity, minHeight: 70, alignment: .leading)
                .hubPanel(interactive: true)
            }
        }
    }

    private func statusText(_ feed: SiteAnnouncementFeed?) -> String {
        guard let feed else { return store.isRefreshingAnnouncements ? "正在拉取" : "等待拉取" }
        switch feed.status {
        case .succeeded: return "暂无公告"
        case .needsLogin: return "需要登录"
        case .unsupported: return "接口暂不支持"
        case .failed: return "拉取失败"
        }
    }
}

private struct AnnouncementItemView: View {
    let item: SiteAnnouncement

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 12) {
                Text(verbatim: item.title)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let date = item.publicationDate {
                    Text(date.formatted(.dateTime.month().day().locale(Locale(identifier: "zh_CN"))))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize()
                        .help(date.formatted(date: .complete, time: .shortened))
                }
            }
            if !item.content.isEmpty {
                Text(verbatim: item.content)
                    .font(.system(size: 14)).lineSpacing(5)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .textSelection(.enabled)
        .padding(.vertical, 4)
    }
}

private struct AnnouncementHistory: View {
    let items: ArraySlice<SiteAnnouncement>
    let suggestedSearch: String
    @State private var isExpanded = false
    @State private var search = ""

    var body: some View {
        VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
            Divider()
            Button { isExpanded.toggle() } label: {
                HStack(spacing: 6) {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption.weight(.bold))
                        .frame(width: 12)
                    Text("历史公告（\(items.count)）")
                        .font(.callout.weight(.medium))
                }
                .foregroundStyle(HubTheme.accent)
                .frame(maxWidth: .infinity, minHeight: HubTheme.Layout.controlHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityValue(isExpanded ? "已展开" : "已收起")
            if isExpanded {
                let filter = WorkbenchFilter(search)
                let matches = items.filter { $0.matches(filter) }
                VStack(alignment: .leading, spacing: HubTheme.Layout.controlSpacing) {
                    HubSearchField(prompt: "搜索历史公告标题或正文", text: $search, isPrimary: false)
                        .frame(maxWidth: 360)
                    if matches.isEmpty {
                        Text("没有匹配的历史公告").font(.callout).foregroundStyle(.secondary)
                    }
                    ForEach(matches) { item in
                        if item.id != matches.first?.id { Divider() }
                        AnnouncementItemView(item: item)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, HubTheme.Layout.controlSpacing)
            }
        }
        .onChange(of: suggestedSearch, initial: true) { _, value in
            search = value
            isExpanded = !value.isEmpty
        }
    }
}
