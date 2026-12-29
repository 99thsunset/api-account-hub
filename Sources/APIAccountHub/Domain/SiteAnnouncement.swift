import Foundation

struct SiteAnnouncement: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let content: String
    let publishedAt: String?

    var publicationDate: Date? {
        guard let publishedAt else { return nil }
        let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
        return (try? fractional.parse(publishedAt)) ?? (try? Date.ISO8601FormatStyle().parse(publishedAt))
    }

    func matches(_ filter: WorkbenchFilter) -> Bool {
        filter.matches(title) || filter.matches(content)
    }
}

enum SiteAnnouncementStatus: String, Codable, Sendable {
    case succeeded, needsLogin, unsupported, failed
}

struct PortalAnnouncementReply: Decodable, Sendable {
    let status: SiteAnnouncementStatus
    let items: [SiteAnnouncement]
    let message: String
}

struct SiteAnnouncementFeed: Codable, Equatable, Identifiable, Sendable {
    var id: UUID { providerID }
    let providerID: UUID
    let websiteURL: String
    var accountID: UUID?
    var items: [SiteAnnouncement]
    var fetchedAt: Date?
    var attemptedAt: Date
    var status: SiteAnnouncementStatus
    var message: String

    var newestFirst: [SiteAnnouncement] {
        // Existing caches may be unsorted. Keep the source order for ties and undated notices.
        items.map { (item: $0, date: $0.publicationDate ?? .distantPast) }
            .sorted { $0.date > $1.date }
            .map(\.item)
    }

    func belongs(to provider: RelayProvider) -> Bool {
        guard providerID == provider.id, websiteURL == provider.websiteURL else { return false }
        guard let accountID else { return true }
        return provider.accounts.contains { $0.id == accountID }
    }
}
