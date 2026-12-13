import Foundation

struct CommunitySiteCatalogDocument: Decodable, Sendable {
    struct Entry: Decodable, Sendable {
        let id: UUID
        let name: String?
        let invitationURL: String
        let apiBaseURL: String
    }

    let version: Int
    let sites: [Entry]

    func validatedSites() throws -> [CommunitySite] {
        guard version == 1, !sites.isEmpty, sites.count <= 100 else {
            throw CommunitySiteCatalogDocumentError.invalidCatalog
        }

        var seenIDs = Set<UUID>()
        return try sites.map { entry in
            guard seenIDs.insert(entry.id).inserted else {
                throw CommunitySiteCatalogDocumentError.duplicateID
            }

            return CommunitySite(
                id: entry.id,
                invitationURL: try EndpointAddress.normalizedInvitationURL(entry.invitationURL),
                apiBaseURL: try EndpointAddress.normalizedBaseURL(entry.apiBaseURL),
                createdAt: Date(timeIntervalSince1970: 0),
                name: try normalizedName(entry.name)
            )
        }
    }

    private func normalizedName(_ value: String?) throws -> String? {
        guard let value else { return nil }
        let name = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty, name.count <= 100 else {
            throw CommunitySiteCatalogDocumentError.invalidName
        }
        return name
    }
}

enum CommunitySiteCatalogDocumentError: LocalizedError {
    case invalidCatalog
    case duplicateID
    case invalidName

    var errorDescription: String? {
        switch self {
        case .invalidCatalog:
            "公益站目录版本无效、为空或超过 100 项。"
        case .duplicateID:
            "公益站目录包含重复标识。"
        case .invalidName:
            "公益站名称不能为空且不能超过 100 个字符。"
        }
    }
}
