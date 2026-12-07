import Foundation

protocol ProviderMetadataStore {
    func load() throws -> [RelayProvider]
    func save(_ providers: [RelayProvider]) throws
    func pendingRestore() throws -> BackupRestoreState?
    func prepareRestore(_ state: BackupRestoreState) throws
    func finishRestore() throws
}

extension ProviderMetadataStore {
    func pendingRestore() throws -> BackupRestoreState? { nil }
    func prepareRestore(_ state: BackupRestoreState) throws {}
    func finishRestore() throws {}
}

struct BackupRestoreState: Codable, Equatable {
    var providers: [RelayProvider]
    var credentials: [BackupCredential]
    var affectedAccounts: [String]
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
}
