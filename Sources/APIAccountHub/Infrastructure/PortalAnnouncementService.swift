import Foundation
import WebKit

@MainActor
protocol PortalAnnouncementFetching {
    func fetch(websiteURL: String, accountID: UUID?) async throws -> PortalAnnouncementReply
}

@MainActor
struct PortalAnnouncementService: PortalAnnouncementFetching {
    func fetch(websiteURL: String, accountID: UUID?) async throws -> PortalAnnouncementReply {
        guard let address = URLComponents(string: websiteURL), address.scheme?.lowercased() == "https",
              address.user == nil, address.password == nil else {
            return PortalAnnouncementReply(status: .failed, items: [], message: "官网使用未加密或无效地址，已停止公告请求以保护网页登录会话。")
        }
        let origin = try EndpointAddress.normalizedOrigin(websiteURL)
        guard let url = URL(string: websiteURL),
              let resource = Bundle.main.url(forResource: "PortalAnnouncements", withExtension: "js")
                ?? Bundle.module.url(forResource: "PortalAnnouncements", withExtension: "js") else {
            throw PortalAnnouncementError.unavailable
        }
        let source = try String(contentsOf: resource, encoding: .utf8)
        let session = PortalBrowserSession(accountID: accountID, origin: origin, script: "")
        defer { session.close() }
        try await session.load(url)
        try Task.checkCancellation()
        guard let value = try await session.webView.callAsyncJavaScript(
            source + "\nreturn await fetchPortalAnnouncements(origin, websiteURL);",
            arguments: ["origin": origin, "websiteURL": websiteURL],
            in: nil, contentWorld: .page
        ) as? String, value.utf8.count <= 512_000 else {
            throw PortalAnnouncementError.unavailable
        }
        try Task.checkCancellation()
        return try JSONDecoder().decode(PortalAnnouncementReply.self, from: Data(value.utf8))
    }
}

@MainActor
final class SiteAnnouncementCache {
    private let defaults: UserDefaults
    private let key = "SiteAnnouncements.cachedFeeds"
    private let maximumSize = 2_000_000

    init(defaults: UserDefaults = .standard) { self.defaults = defaults }

    func load(for providers: [RelayProvider]) -> [SiteAnnouncementFeed] {
        guard let data = defaults.data(forKey: key), data.count <= maximumSize,
              let feeds = try? JSONDecoder().decode([SiteAnnouncementFeed].self, from: data) else { return [] }
        var seen = Set<UUID>()
        return feeds.filter { feed in
            feed.items.count <= 20 && providers.contains { feed.belongs(to: $0) }
                && seen.insert(feed.providerID).inserted
        }
    }

    func save(_ feeds: [SiteAnnouncementFeed]) throws {
        let data = try JSONEncoder().encode(feeds)
        guard data.count <= maximumSize else { throw PortalAnnouncementError.cacheTooLarge }
        defaults.set(data, forKey: key)
    }
}

enum PortalAnnouncementError: LocalizedError {
    case unavailable, cacheTooLarge

    var errorDescription: String? {
        switch self {
        case .unavailable: "公告读取失败，请检查网络或重新登录后刷新。"
        case .cacheTooLarge: "公告缓存超过 2 MB，本次内容仅在软件运行期间保留。"
        }
    }
}
