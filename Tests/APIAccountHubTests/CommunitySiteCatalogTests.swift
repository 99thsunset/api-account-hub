import Foundation
import XCTest
@testable import APIAccountHub

final class CommunitySiteCatalogTests: XCTestCase {
    func testRemoteCatalogDecodesAndNormalizesSites() throws {
        let json = """
        {
          "version": 1,
          "sites": [
            {
              "id": "A7A11000-0000-4000-8000-000000000001",
              "name": "示例公益站",
              "invitationURL": "HTTPS://Community.Example/invite",
              "apiBaseURL": "https://api.community.example/v1/"
            }
          ]
        }
        """
        let document = try JSONDecoder().decode(CommunitySiteCatalogDocument.self, from: Data(json.utf8))
        let site = try XCTUnwrap(document.validatedSites().first)

        XCTAssertEqual(site.invitationURL, "https://community.example/invite")
        XCTAssertEqual(site.apiBaseURL, "https://api.community.example/v1")
        XCTAssertEqual(site.suggestedProviderName, "示例公益站")
    }

    func testRemoteCatalogRejectsUnsupportedVersionsEmptyCatalogAndDuplicateIDs() throws {
        let id = UUID(uuidString: "A7A11000-0000-4000-8000-000000000001")!
        let entry = CommunitySiteCatalogDocument.Entry(
            id: id,
            name: "示例公益站",
            invitationURL: "https://community.example",
            apiBaseURL: "https://api.community.example/v1"
        )

        XCTAssertThrowsError(try CommunitySiteCatalogDocument(version: 2, sites: [entry]).validatedSites())
        XCTAssertThrowsError(try CommunitySiteCatalogDocument(version: 1, sites: []).validatedSites())
        XCTAssertThrowsError(try CommunitySiteCatalogDocument(version: 1, sites: [entry, entry]).validatedSites())
    }

    func testRemoteCatalogRejectsNonHTTPAndCredentialBearingAddresses() throws {
        let entry = CommunitySiteCatalogDocument.Entry(
            id: UUID(),
            name: nil,
            invitationURL: "https://user:password@community.example",
            apiBaseURL: "https://api.community.example/v1"
        )
        XCTAssertThrowsError(try CommunitySiteCatalogDocument(version: 1, sites: [entry]).validatedSites())
    }
}
