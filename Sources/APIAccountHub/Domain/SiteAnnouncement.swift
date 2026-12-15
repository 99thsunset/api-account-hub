import Foundation

struct SiteAnnouncement: Codable, Equatable, Identifiable, Sendable {
    let id: String
    let title: String
    let content: String
    let publishedAt: String?

    var publicationDate: Date? {
        guard let publishedAt else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: publishedAt) ?? ISO8601DateFormatter().date(from: publishedAt)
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

    func belongs(to provider: RelayProvider) -> Bool {
        guard providerID == provider.id, websiteURL == provider.websiteURL else { return false }
        guard let accountID else { return true }
        return provider.accounts.contains { $0.id == accountID }
    }
}
