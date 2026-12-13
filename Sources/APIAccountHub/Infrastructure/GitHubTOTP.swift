import CryptoKit
import Foundation

enum GitHubTOTPError: LocalizedError {
    case invalidSecret

    var errorDescription: String? {
        "Google Authenticator 密钥无效，请填写 Base32 格式的 TOTP 密钥。"
    }
}

enum GitHubTOTP {
    static func normalizedSecret(_ secret: String) throws -> String {
        let normalized =
            secret
            .uppercased()
            .filter { !$0.isWhitespace && $0 != "=" && $0 != "-" }
        guard !normalized.isEmpty,
            normalized.allSatisfy({ character in
                character.isASCII
                    && (("A"..."Z").contains(character) || ("2"..."7").contains(character))
            }),
            !decodeBase32(normalized).isEmpty
        else {
            throw GitHubTOTPError.invalidSecret
        }
        return normalized
    }

    static func code(secret: String, at date: Date = .now) throws -> String {
        let normalized = try normalizedSecret(secret)
        let keyBytes = decodeBase32(normalized)
        let counter = UInt64(max(0, floor(date.timeIntervalSince1970 / 30)))
        var bigEndianCounter = counter.bigEndian
        let message = withUnsafeBytes(of: &bigEndianCounter) { Data($0) }
        let key = SymmetricKey(data: Data(keyBytes))
        let digest = Array(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key))
        let offset = Int(digest[digest.count - 1] & 0x0f)
        let binary =
            (UInt32(digest[offset] & 0x7f) << 24)
            | (UInt32(digest[offset + 1]) << 16)
            | (UInt32(digest[offset + 2]) << 8)
            | UInt32(digest[offset + 3])
        return String(format: "%06u", binary % 1_000_000)
    }

    static func secondsRemaining(at date: Date = .now) -> Int {
        30 - Int(date.timeIntervalSince1970) % 30
    }

    private static func decodeBase32(_ value: String) -> [UInt8] {
        var decoded: [UInt8] = []
        var buffer: UInt32 = 0
        var bitCount = 0

        for character in value {
            guard let scalar = character.unicodeScalars.first?.value else { return [] }
            let digit: UInt32
            switch scalar {
            case 65...90: digit = scalar - 65
            case 50...55: digit = scalar - 50 + 26
            default: return []
            }
            buffer = (buffer << 5) | digit
            bitCount += 5
            if bitCount >= 8 {
                bitCount -= 8
                decoded.append(UInt8((buffer >> bitCount) & 0xff))
            }
        }

        return decoded
    }
}
