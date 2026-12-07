import Foundation
import XCTest

@testable import APIAccountHub

final class GitHubTOTPTests: XCTestCase {
    func testRFC6238SHA1Vectors() throws {
        let secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
        XCTAssertEqual(try GitHubTOTP.code(secret: secret, at: Date(timeIntervalSince1970: 59)), "287082")
        XCTAssertEqual(try GitHubTOTP.code(secret: secret, at: Date(timeIntervalSince1970: 1_111_111_109)), "081804")
    }

    func testBase32SecretCanContainFormattingWhitespaceAndPadding() throws {
        XCTAssertEqual(try GitHubTOTP.normalizedSecret("JBSW Y3DP-EHPK3PXP===="), "JBSWY3DPEHPK3PXP")
        XCTAssertThrowsError(try GitHubTOTP.normalizedSecret("not a base32 secret!"))
    }
}
