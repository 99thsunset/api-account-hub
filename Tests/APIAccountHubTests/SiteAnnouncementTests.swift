import Foundation
import XCTest
@testable import APIAccountHub

final class SiteAnnouncementTests: XCTestCase {
    func testLatestPrecedesHistoryAndTiesKeepTheirSourceOrder() {
        let items = [
            SiteAnnouncement(id: "a", title: "置顶", content: "", publishedAt: nil),
            SiteAnnouncement(id: "b", title: "更新", content: "", publishedAt: "2026-12-29T10:00:00+08:00"),
            SiteAnnouncement(id: "c", title: "最新", content: "", publishedAt: "2026-12-29T02:00:00.500Z"),
            SiteAnnouncement(id: "d", title: "同一时刻", content: "", publishedAt: "2026-12-29T02:00:00Z"),
            SiteAnnouncement(id: "e", title: "没有时间", content: "", publishedAt: "invalid"),
        ]
        let feed = SiteAnnouncementFeed(providerID: UUID(), websiteURL: "https://example.test", items: items,
                                        attemptedAt: .now, status: .failed, message: "显示上次内容")
        XCTAssertEqual(feed.newestFirst.map(\.id), ["c", "b", "d", "a", "e"])
        XCTAssertEqual(feed.items, items)
    }

    func testSearchUsesBothTitleAndBody() {
        let item = SiteAnnouncement(id: "1", title: "模型更新", content: "API 已恢复", publishedAt: nil)
        XCTAssertTrue(item.matches(WorkbenchFilter("模型")))
        XCTAssertTrue(item.matches(WorkbenchFilter(" api ")))
        XCTAssertTrue(item.matches(WorkbenchFilter("   ")))
        XCTAssertFalse(item.matches(WorkbenchFilter("其他站点")))
    }
}
