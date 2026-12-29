import XCTest
@testable import APIAccountHub

final class CheckInLoadingTests: XCTestCase {
    func testPhrasesAreVerbatimAndNeverRepeatConsecutively() {
        XCTAssertEqual(CheckInPhrase.allCases.map(\.rawValue), [
            "领鸡蛋啦～",
            "一代人有一代人的鸡蛋要领",
            "中转在手，天下我有",
            "等着吧，等我签完到，天才就降临了",
            "Token 在手，我将亲赴中州",
            "中州没去成，我将亲临帝关之战",
        ])
        for previous in CheckInPhrase.allCases {
            XCTAssertEqual(String(previous.lines.joined()), previous.rawValue)
            XCTAssertTrue(previous.lines.allSatisfy { !$0.isEmpty && $0.count <= 12 })
            for _ in 0..<20 {
                XCTAssertFalse(CheckInPhrase.random(excluding: previous) == previous)
            }
        }
    }
}
