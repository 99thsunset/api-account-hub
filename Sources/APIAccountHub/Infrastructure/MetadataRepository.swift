import Foundation

protocol ProviderMetadataStore {
    func load() throws -> [RelayProvider]
    func save(_ providers: [RelayProvider]) throws
    func loadBalanceProbeSettings() throws -> BalanceProbeSettings
    func saveBalanceProbeSettings(_ settings: BalanceProbeSettings) throws
    func loadCommunitySites() throws -> [CommunitySite]
    func saveCommunitySites(_ sites: [CommunitySite]) throws
    func pendingRestore() throws -> BackupRestoreState?
    func prepareRestore(_ state: BackupRestoreState) throws
    func finishRestore() throws
}

extension ProviderMetadataStore {
    func loadBalanceProbeSettings() throws -> BalanceProbeSettings { BalanceProbeSettings() }
    func saveBalanceProbeSettings(_ settings: BalanceProbeSettings) throws {}
    func loadCommunitySites() throws -> [CommunitySite] { [] }
    func saveCommunitySites(_ sites: [CommunitySite]) throws {}
    func pendingRestore() throws -> BackupRestoreState? { nil }
    func prepareRestore(_ state: BackupRestoreState) throws {}
    func finishRestore() throws {}
}

struct BackupRestoreState: Codable, Equatable {
    var providers: [RelayProvider]
    var balanceProbeSettings: BalanceProbeSettings
    var communitySites: [CommunitySite]
    var credentials: [BackupCredential]
    var affectedAccounts: [String]

    init(
        providers: [RelayProvider],
        balanceProbeSettings: BalanceProbeSettings = BalanceProbeSettings(),
        communitySites: [CommunitySite] = [],
        credentials: [BackupCredential],
        affectedAccounts: [String]
    ) {
        self.providers = providers
        self.balanceProbeSettings = balanceProbeSettings
        self.communitySites = communitySites
        self.credentials = credentials
        self.affectedAccounts = affectedAccounts
    }

    private enum CodingKeys: String, CodingKey {
        case providers
        case balanceProbeSettings
        case communitySites
        case credentials
        case affectedAccounts
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        providers = try container.decode([RelayProvider].self, forKey: .providers)
        balanceProbeSettings = try container.decodeIfPresent(BalanceProbeSettings.self, forKey: .balanceProbeSettings)
            ?? BalanceProbeSettings()
        communitySites = try container.decodeIfPresent([CommunitySite].self, forKey: .communitySites) ?? []
        credentials = try container.decode([BackupCredential].self, forKey: .credentials)
        affectedAccounts = try container.decode([String].self, forKey: .affectedAccounts)
    }
}

final class MetadataRepository: ProviderMetadataStore {
    private let fileManager: FileManager
    private let directoryURL: URL

    init(
        fileManager: FileManager = .default,
        directoryURL: URL? = nil
    ) {
        self.fileManager = fileManager

        if let directoryURL {
            self.directoryURL = directoryURL
        } else {
            let applicationSupportURL = fileManager.urls(
                for: .applicationSupportDirectory,
                in: .userDomainMask
            )[0]
            self.directoryURL = applicationSupportURL.appendingPathComponent(
                "APIAccountHub",
                isDirectory: true
            )
        }
    }

    private var fileURL: URL {
        directoryURL.appendingPathComponent("providers.json")
    }

    private var communitySitesURL: URL {
        directoryURL.appendingPathComponent("community-sites.json")
    }

    private var balanceProbeSettingsURL: URL {
        directoryURL.appendingPathComponent("balance-probe-settings.json")
    }

    private var restoreDirectoryURL: URL {
        directoryURL.appendingPathComponent("BackupRestore", isDirectory: true)
    }

    private var restoreJournalURL: URL {
        restoreDirectoryURL.appendingPathComponent("pending.json")
    }

    func pendingRestore() throws -> BackupRestoreState? {
        guard fileManager.fileExists(atPath: restoreJournalURL.path) else { return nil }
        let data = try Data(contentsOf: restoreJournalURL)
        return try JSONDecoder().decode(BackupRestoreState.self, from: data)
    }

    func prepareRestore(_ state: BackupRestoreState) throws {
        try fileManager.createDirectory(
            at: restoreDirectoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: restoreDirectoryURL.path)
        let data = try JSONEncoder().encode(state)
        try data.write(to: restoreJournalURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: restoreJournalURL.path)
    }

    func finishRestore() throws {
        guard fileManager.fileExists(atPath: restoreJournalURL.path) else { return }
        try fileManager.removeItem(at: restoreJournalURL)
    }

    func load() throws -> [RelayProvider] {
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return []
        }

        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode([RelayProvider].self, from: data)
    }

    func save(_ providers: [RelayProvider]) throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(providers)
        try data.write(to: fileURL, options: .atomic)
    }

    func loadBalanceProbeSettings() throws -> BalanceProbeSettings {
        guard fileManager.fileExists(atPath: balanceProbeSettingsURL.path) else {
            return BalanceProbeSettings()
        }
        let data = try Data(contentsOf: balanceProbeSettingsURL)
        return try JSONDecoder().decode(BalanceProbeSettings.self, from: data).validated()
    }

    func saveBalanceProbeSettings(_ settings: BalanceProbeSettings) throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)

        let data = try JSONEncoder().encode(settings.validated())
        try data.write(to: balanceProbeSettingsURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: balanceProbeSettingsURL.path)
    }

    func loadCommunitySites() throws -> [CommunitySite] {
        guard fileManager.fileExists(atPath: communitySitesURL.path) else { return [] }
        let data = try Data(contentsOf: communitySitesURL)
        return try JSONDecoder().decode([CommunitySite].self, from: data)
    }

    func saveCommunitySites(_ sites: [CommunitySite]) throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directoryURL.path)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(sites)
        try data.write(to: communitySitesURL, options: .atomic)
        try fileManager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: communitySitesURL.path)
    }
}
