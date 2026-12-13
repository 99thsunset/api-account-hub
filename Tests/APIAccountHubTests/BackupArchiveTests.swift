import CryptoKit
import Foundation
import XCTest
@testable import APIAccountHub

final class BackupArchiveTests: XCTestCase {
    func testPBKDF2MatchesKnownSHA256Vector() throws {
        let derived = try BackupArchive.deriveKey(
            password: "password",
            salt: Data("salt".utf8),
            iterations: 1
        )
        let bytes = derived.withUnsafeBytes { Data($0) }
        let hexadecimal = bytes.map { String(format: "%02x", $0) }.joined()

        XCTAssertEqual(hexadecimal, "120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b")
    }

    func testEncryptedBackupPreservesMetadataAndSecretsWithoutPlaintext() throws {
        let account = ProviderAccount(
            name: "主账号",
            loginUsername: "local-user",
            keys: [APIKeyEntry(name: "测试 Key")]
        )
        let provider = RelayProvider(
            name: "示例中转站",
            baseURL: "https://relay.example.com/v1",
            websiteURL: "https://portal.example.com",
            accounts: [account]
        )
        let communitySite = CommunitySite(
            invitationURL: "https://community.example/invite?code=fixture",
            apiBaseURL: "https://api.community.example/v1"
        )
        let secret = "backup-api-secret-fixture"
        let snapshot = AccountHubBackupSnapshot(
            version: 1,
            createdAt: .now,
            providers: [provider],
            communitySites: [communitySite],
            credentials: [
                BackupCredential(account: account.loginPasswordKeychainAccount, value: "backup-login-fixture"),
                BackupCredential(account: account.keys[0].keychainAccount, value: secret)
            ]
        )
        let password = "long backup password"

        let encrypted = try BackupArchive.encrypt(snapshot, password: password)

        XCTAssertFalse(String(decoding: encrypted, as: UTF8.self).contains(secret))
        let restored = try BackupArchive.decrypt(encrypted, password: password)
        XCTAssertEqual(restored.providers, [provider])
        XCTAssertEqual(restored.communitySites, [communitySite])
        XCTAssertEqual(restored.credentials, snapshot.credentials)
    }

    func testWrongPasswordAndTamperingAreRejected() throws {
        let snapshot = AccountHubBackupSnapshot(version: 1, createdAt: .now, providers: [], credentials: [])
        let encrypted = try BackupArchive.encrypt(snapshot, password: "long backup password")

        XCTAssertThrowsError(try BackupArchive.decrypt(encrypted, password: "a different password"))
        var tampered = encrypted
        tampered[tampered.index(before: tampered.endIndex)] ^= 1
        XCTAssertThrowsError(try BackupArchive.decrypt(tampered, password: "long backup password"))
    }

    func testBackupRejectsCredentialsThatDoNotBelongToAnAccount() {
        let snapshot = AccountHubBackupSnapshot(
            version: 1,
            createdAt: .now,
            providers: [],
            credentials: [BackupCredential(account: "unrelated", value: "secret")]
        )

        XCTAssertThrowsError(try BackupArchive.encrypt(snapshot, password: "long backup password"))
    }
}
