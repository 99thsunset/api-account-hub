import Foundation
import XCTest
@testable import APIAccountHub

final class SecretVaultTests: XCTestCase {
    func testLocalVaultPersistsReplacementsAndRemovals() throws {
        let directoryURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let account = "provider.test.login-password"
        let vault = LocalSecretVault(directoryURL: directoryURL)
        try vault.save("first-value", account: account)

        let reopenedVault = LocalSecretVault(directoryURL: directoryURL)
        XCTAssertEqual(try reopenedVault.read(account: account), "first-value")

        try reopenedVault.save("replacement-value", account: account)
        XCTAssertEqual(try vault.read(account: account), "replacement-value")

        try vault.remove(account: account)
        XCTAssertNil(try reopenedVault.read(account: account))
    }

    func testExistingLocalVaultKeepsSecretsFromPreviousSchema() throws {
        let directoryURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directoryURL) }
        try FileManager.default.createDirectory(
            at: directoryURL,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )

        let legacyState = """
        {"secrets":{"provider.test.key":"previously-migrated-secret"},"accountsRequiringReentry":["provider.other.key"]}
        """
        let credentialsURL = directoryURL.appendingPathComponent("credentials.json")
        try Data(legacyState.utf8).write(to: credentialsURL)

        let vault = LocalSecretVault(directoryURL: directoryURL)
        XCTAssertEqual(
            try vault.read(account: "provider.test.key"),
            "previously-migrated-secret"
        )
    }

    func testCredentialFilesHaveOwnerOnlyPermissions() throws {
        let directoryURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directoryURL) }

        let vault = LocalSecretVault(directoryURL: directoryURL)
        try vault.save("test-value", account: "provider.test.key")

        let credentialsURL = directoryURL.appendingPathComponent("credentials.json")
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: credentialsURL.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: directoryURL.path)
        XCTAssertEqual((fileAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)
    }

    func testBackupRestoreJournalUsesOwnerOnlyPermissionsAndCanBeCleared() throws {
        let directoryURL = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directoryURL) }
        let repository = MetadataRepository(directoryURL: directoryURL)
        let restoreState = BackupRestoreState(
            providers: [],
            credentials: [BackupCredential(account: "account-id", value: "credential-value")],
            affectedAccounts: ["account-id"]
        )

        try repository.prepareRestore(restoreState)

        let journalURL = directoryURL
            .appendingPathComponent("BackupRestore", isDirectory: true)
            .appendingPathComponent("pending.json")
        let fileAttributes = try FileManager.default.attributesOfItem(atPath: journalURL.path)
        let directoryAttributes = try FileManager.default.attributesOfItem(atPath: journalURL.deletingLastPathComponent().path)
        XCTAssertEqual(try repository.pendingRestore(), restoreState)
        XCTAssertEqual((fileAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
        XCTAssertEqual((directoryAttributes[.posixPermissions] as? NSNumber)?.intValue, 0o700)

        try repository.finishRestore()
        XCTAssertNil(try repository.pendingRestore())
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("APIAccountHubSecretVaultTests-\(UUID().uuidString)", isDirectory: true)
    }
}
