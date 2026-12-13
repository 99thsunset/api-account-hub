import CommonCrypto
import CryptoKit
import Foundation
import Security

struct BackupCredential: Codable, Equatable, Sendable {
    var account: String
    var value: String
}

struct AccountHubBackupSnapshot: Codable, Sendable {
    var version: Int
    var createdAt: Date
    var providers: [RelayProvider]
    var balanceProbeSettings: BalanceProbeSettings
    var communitySites: [CommunitySite]
    var credentials: [BackupCredential]

    init(
        version: Int,
        createdAt: Date,
        providers: [RelayProvider],
        balanceProbeSettings: BalanceProbeSettings = BalanceProbeSettings(),
        communitySites: [CommunitySite] = [],
        credentials: [BackupCredential]
    ) {
        self.version = version
        self.createdAt = createdAt
        self.providers = providers
        self.balanceProbeSettings = balanceProbeSettings
        self.communitySites = communitySites
        self.credentials = credentials
    }

    private enum CodingKeys: String, CodingKey {
        case version
        case createdAt
        case providers
        case balanceProbeSettings
        case communitySites
        case credentials
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decode(Int.self, forKey: .version)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        providers = try container.decode([RelayProvider].self, forKey: .providers)
        balanceProbeSettings = try container.decodeIfPresent(BalanceProbeSettings.self, forKey: .balanceProbeSettings)
            ?? BalanceProbeSettings()
        communitySites = try container.decodeIfPresent([CommunitySite].self, forKey: .communitySites) ?? []
        credentials = try container.decode([BackupCredential].self, forKey: .credentials)
    }
}

struct BackupSummary: Equatable, Sendable {
    var providerCount: Int
    var communitySiteCount: Int
    var accountCount: Int
    var keyCount: Int

    init(providers: [RelayProvider], communitySites: [CommunitySite] = []) {
        providerCount = providers.count
        communitySiteCount = communitySites.count
        accountCount = providers.reduce(0) { $0 + $1.accounts.count }
        keyCount = providers.reduce(0) { total, provider in
            total + provider.accounts.reduce(0) { $0 + $1.keys.count }
        }
    }
}

enum BackupArchive {
    private static let version = 1
    private static let iterations = 600_000
    private static let saltLength = 16
    private static let maximumEncryptedSize = 32_000_000
    private static let maximumPlaintextSize = 24_000_000
    private static let associatedData = Data("APIAccountHub encrypted backup v1".utf8)

    static func read(from url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.fileSizeKey])
        guard let fileSize = values.fileSize,
              fileSize > 0,
              fileSize <= maximumEncryptedSize else {
            throw BackupArchiveError.archiveTooLarge
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumEncryptedSize else {
            throw BackupArchiveError.archiveTooLarge
        }
        return data
    }

    static func encrypt(_ snapshot: AccountHubBackupSnapshot, password: String) throws -> Data {
        guard password.count >= 12, password.utf8.count <= 1024 else {
            throw BackupArchiveError.passwordRequirements
        }
        try validate(snapshot)

        let plaintext = try JSONEncoder.backupEncoder.encode(snapshot)
        guard plaintext.count <= maximumPlaintextSize else {
            throw BackupArchiveError.archiveTooLarge
        }

        var salt = Data(count: saltLength)
        let randomStatus = salt.withUnsafeMutableBytes { buffer -> OSStatus in
            guard let baseAddress = buffer.baseAddress else { return errSecParam }
            return SecRandomCopyBytes(kSecRandomDefault, saltLength, baseAddress)
        }
        guard randomStatus == errSecSuccess else {
            throw BackupArchiveError.randomGenerationFailed
        }

        let key = try deriveKey(password: password, salt: salt, iterations: iterations)
        let sealedBox = try AES.GCM.seal(plaintext, using: key, authenticating: associatedData)
        guard let combined = sealedBox.combined else {
            throw BackupArchiveError.encryptionFailed
        }

        let envelope = EncryptedBackupEnvelope(
            version: version,
            iterations: iterations,
            salt: salt,
            sealedData: combined
        )
        let encrypted = try JSONEncoder.backupEncoder.encode(envelope)
        guard encrypted.count <= maximumEncryptedSize else {
            throw BackupArchiveError.archiveTooLarge
        }
        return encrypted
    }

    static func decrypt(_ encryptedData: Data, password: String) throws -> AccountHubBackupSnapshot {
        guard !password.isEmpty, password.utf8.count <= 1024 else {
            throw BackupArchiveError.incorrectPasswordOrDamaged
        }
        guard !encryptedData.isEmpty, encryptedData.count <= maximumEncryptedSize else {
            throw BackupArchiveError.archiveTooLarge
        }

        let envelope: EncryptedBackupEnvelope
        do {
            envelope = try JSONDecoder().decode(EncryptedBackupEnvelope.self, from: encryptedData)
        } catch {
            throw BackupArchiveError.invalidFormat
        }
        guard envelope.version == version else {
            throw BackupArchiveError.unsupportedVersion
        }
        guard envelope.iterations == iterations, envelope.salt.count == saltLength else {
            throw BackupArchiveError.invalidFormat
        }

        let key = try deriveKey(password: password, salt: envelope.salt, iterations: envelope.iterations)
        let plaintext: Data
        do {
            let sealedBox = try AES.GCM.SealedBox(combined: envelope.sealedData)
            plaintext = try AES.GCM.open(sealedBox, using: key, authenticating: associatedData)
        } catch {
            throw BackupArchiveError.incorrectPasswordOrDamaged
        }
        guard plaintext.count <= maximumPlaintextSize else {
            throw BackupArchiveError.archiveTooLarge
        }

        let snapshot: AccountHubBackupSnapshot
        do {
            snapshot = try JSONDecoder().decode(AccountHubBackupSnapshot.self, from: plaintext)
        } catch {
            throw BackupArchiveError.invalidFormat
        }
        try validate(snapshot)
        return snapshot
    }

    private static func validate(_ snapshot: AccountHubBackupSnapshot) throws {
        guard snapshot.version == version else {
            throw BackupArchiveError.unsupportedVersion
        }
        guard (try? snapshot.balanceProbeSettings.validated()) != nil else {
            throw BackupArchiveError.invalidContents
        }
        guard snapshot.providers.count <= 1_000 else {
            throw BackupArchiveError.invalidContents
        }
        guard snapshot.communitySites.count <= 10_000 else {
            throw BackupArchiveError.invalidContents
        }

        var providerIDs = Set<UUID>()
        var accountIDs = Set<UUID>()
        var keyIDs = Set<UUID>()
        var communitySiteIDs = Set<UUID>()
        var credentialAccounts = Set<String>()

        for site in snapshot.communitySites {
            guard communitySiteIDs.insert(site.id).inserted,
                  (try? EndpointAddress.normalizedInvitationURL(site.invitationURL)) != nil,
                  (try? EndpointAddress.normalizedBaseURL(site.apiBaseURL)) != nil else {
                throw BackupArchiveError.invalidContents
            }
        }

        for provider in snapshot.providers {
            guard providerIDs.insert(provider.id).inserted,
                  !provider.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  (try? EndpointAddress.normalizedBaseURL(provider.baseURL)) != nil,
                  provider.accounts.count <= 2_000 else {
                throw BackupArchiveError.invalidContents
            }
            if let websiteURL = provider.websiteURL,
               (try? EndpointAddress.normalizedWebsiteURL(websiteURL)) == nil {
                throw BackupArchiveError.invalidContents
            }

            for account in provider.accounts {
                guard accountIDs.insert(account.id).inserted,
                      !account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                      account.keys.count <= 10_000 else {
                    throw BackupArchiveError.invalidContents
                }
                credentialAccounts.insert(account.loginPasswordKeychainAccount)
                credentialAccounts.insert(account.agentRouterGitHubPasswordVaultAccount)
                credentialAccounts.insert(account.agentRouterGitHubTOTPVaultAccount)

                for key in account.keys {
                    guard keyIDs.insert(key.id).inserted,
                          !key.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                        throw BackupArchiveError.invalidContents
                    }
                    credentialAccounts.insert(key.keychainAccount)
                }
            }
        }

        guard snapshot.credentials.count <= credentialAccounts.count,
              snapshot.credentials.count <= 20_000 else {
            throw BackupArchiveError.invalidContents
        }
        var importedCredentialAccounts = Set<String>()
        for credential in snapshot.credentials {
            guard credentialAccounts.contains(credential.account),
                  importedCredentialAccounts.insert(credential.account).inserted,
                  !credential.value.isEmpty,
                  credential.value.utf8.count <= 65_536 else {
                throw BackupArchiveError.invalidContents
            }
        }
    }

    static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        guard let rounds = UInt32(exactly: iterations), rounds > 0 else {
            throw BackupArchiveError.keyDerivationFailed
        }
        let passwordBytes = Data(password.utf8)
        var derivedBytes = Data(count: 32)
        let status = derivedBytes.withUnsafeMutableBytes { output in
            passwordBytes.withUnsafeBytes { passwordBuffer in
                salt.withUnsafeBytes { saltBuffer in
                    CCKeyDerivationPBKDF(
                        CCPBKDFAlgorithm(kCCPBKDF2),
                        passwordBytes.isEmpty ? nil : passwordBuffer.bindMemory(to: Int8.self).baseAddress,
                        passwordBytes.count,
                        salt.isEmpty ? nil : saltBuffer.bindMemory(to: UInt8.self).baseAddress,
                        salt.count,
                        CCPseudoRandomAlgorithm(kCCPRFHmacAlgSHA256),
                        rounds,
                        output.count == 0 ? nil : output.bindMemory(to: UInt8.self).baseAddress,
                        32
                    )
                }
            }
        }
        guard status == kCCSuccess else { throw BackupArchiveError.keyDerivationFailed }
        return SymmetricKey(data: derivedBytes)
    }
}

private struct EncryptedBackupEnvelope: Codable {
    var version: Int
    var iterations: Int
    var salt: Data
    var sealedData: Data
}

private extension JSONEncoder {
    static var backupEncoder: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }
}

enum BackupArchiveError: LocalizedError {
    case passwordRequirements
    case archiveTooLarge
    case randomGenerationFailed
    case encryptionFailed
    case keyDerivationFailed
    case invalidFormat
    case unsupportedVersion
    case incorrectPasswordOrDamaged
    case invalidContents

    var errorDescription: String? {
        switch self {
        case .passwordRequirements:
            "备份密码至少需要 12 个字符，且不能超过 1024 字节。"
        case .archiveTooLarge:
            "备份文件超过允许大小。"
        case .randomGenerationFailed:
            "无法生成安全随机数，未创建备份。"
        case .encryptionFailed:
            "无法加密备份数据。"
        case .keyDerivationFailed:
            "无法生成备份加密密钥。"
        case .invalidFormat:
            "文件不是有效的 API 账号聚合加密备份。"
        case .unsupportedVersion:
            "备份文件版本不受支持。"
        case .incorrectPasswordOrDamaged:
            "备份密码错误，或文件内容已损坏。"
        case .invalidContents:
            "备份中的账号、站点或凭据数据不完整或无效。"
        }
    }
}
