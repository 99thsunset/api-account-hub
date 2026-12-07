import Foundation

struct LocalSecretVault: SecretVault {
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
            self.directoryURL = applicationSupportURL
                .appendingPathComponent("APIAccountHub", isDirectory: true)
                .appendingPathComponent("Credentials", isDirectory: true)
        }
    }

    func read(account: String) throws -> String? {
        let state = try loadState()
        return state.secrets[account]
    }

    func save(_ secret: String, account: String) throws {
        var state = try loadState()
        state.secrets[account] = secret
        try saveState(state)
    }

    func remove(account: String) throws {
        var state = try loadState()
        state.secrets.removeValue(forKey: account)
        try saveState(state)
    }

    private var fileURL: URL {
        directoryURL.appendingPathComponent("credentials.json")
    }

    private func loadState() throws -> VaultState {
        try prepareDirectory()
        guard fileManager.fileExists(atPath: fileURL.path) else {
            return VaultState()
        }

        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
        let data = try Data(contentsOf: fileURL)
        return try JSONDecoder().decode(VaultState.self, from: data)
    }

    private func saveState(_ state: VaultState) throws {
        try prepareDirectory()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(state)
        try data.write(to: fileURL, options: .atomic)
        try fileManager.setAttributes(
            [.posixPermissions: 0o600],
            ofItemAtPath: fileURL.path
        )
    }

    private func prepareDirectory() throws {
        try fileManager.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try fileManager.setAttributes(
            [.posixPermissions: 0o700],
            ofItemAtPath: directoryURL.path
        )
    }
}

private struct VaultState: Codable {
    var secrets: [String: String] = [:]
}
