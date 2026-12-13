import Foundation

@MainActor
final class CommunitySiteCatalogService {
    struct Snapshot {
        let sites: [CommunitySite]
        let updatedAt: Date
    }

    static let documentURL = URL(
        string: "https://raw.githubusercontent.com/99thsunset/api-account-hub/main/community-sites.json"
    )!

    private static let dataKey = "CommunitySiteCatalog.cachedDocument"
    private static let updatedAtKey = "CommunitySiteCatalog.updatedAt"
    private static let maximumDocumentSize = 512_000

    private let session: URLSession
    private let defaults: UserDefaults

    init(session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.session = session
        self.defaults = defaults
    }

    func cachedSnapshot() -> Snapshot? {
        guard let data = defaults.data(forKey: Self.dataKey),
              let updatedAt = defaults.object(forKey: Self.updatedAtKey) as? Date,
              data.count <= Self.maximumDocumentSize,
              let document = try? JSONDecoder().decode(CommunitySiteCatalogDocument.self, from: data),
              let sites = try? document.validatedSites() else {
            return nil
        }
        return Snapshot(sites: sites, updatedAt: updatedAt)
    }

    func refresh() async throws -> Snapshot {
        var request = URLRequest(url: Self.documentURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")

        let (data, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse,
              (200..<300).contains(response.statusCode) else {
            throw CommunitySiteCatalogServiceError.invalidResponse
        }
        guard data.count <= Self.maximumDocumentSize else {
            throw CommunitySiteCatalogServiceError.documentTooLarge
        }

        let document = try JSONDecoder().decode(CommunitySiteCatalogDocument.self, from: data)
        let snapshot = Snapshot(sites: try document.validatedSites(), updatedAt: .now)
        defaults.set(data, forKey: Self.dataKey)
        defaults.set(snapshot.updatedAt, forKey: Self.updatedAtKey)
        return snapshot
    }
}

enum CommunitySiteCatalogServiceError: LocalizedError {
    case invalidResponse
    case documentTooLarge

    var errorDescription: String? {
        switch self {
        case .invalidResponse:
            "公益站目录服务器返回了无效响应。"
        case .documentTooLarge:
            "公益站目录文件超过大小限制。"
        }
    }
}
