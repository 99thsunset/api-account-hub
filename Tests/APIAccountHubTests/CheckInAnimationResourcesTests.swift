import Foundation
import XCTest
@testable import APIAccountHub

final class CheckInAnimationResourcesTests: XCTestCase {
    func testFindsBatchVideoAndPosterInInstalledAppResourceBundle() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let resourceBundle = root.appendingPathComponent(
            "APIAccountHub_APIAccountHub.bundle", isDirectory: true
        )
        try FileManager.default.createDirectory(at: resourceBundle, withIntermediateDirectories: true)
        let videoURL = resourceBundle.appendingPathComponent("api-queue-checkin.mp4")
        let posterURL = resourceBundle.appendingPathComponent("api-queue-checkin-poster.jpg")
        try Data([0x01]).write(to: videoURL)
        try Data([0x02]).write(to: posterURL)

        XCTAssertEqual(
            CheckInAnimationResources.url(
                forResource: "api-queue-checkin", withExtension: "mp4", searchRoots: [root]
            ),
            videoURL
        )
        XCTAssertEqual(
            CheckInAnimationResources.url(
                forResource: "api-queue-checkin-poster", withExtension: "jpg", searchRoots: [root]
            ),
            posterURL
        )
    }

    func testMissingAnimationResourceReturnsNilForFallbackUI() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)

        XCTAssertNil(
            CheckInAnimationResources.url(
                forResource: "missing-queue", withExtension: "mp4", searchRoots: [root]
            )
        )
    }
}
