import Foundation

protocol SecretVault {
    func read(account: String) throws -> String?
    func save(_ secret: String, account: String) throws
    func remove(account: String) throws
}
