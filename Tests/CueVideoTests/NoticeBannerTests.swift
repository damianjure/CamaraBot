import XCTest
@testable import CueVideo

/// The red notice lists each problem on its own line, shows at most a few, and says how many it left out.
final class NoticeBannerTests: XCTestCase {
    func testFewerThanTheCapShowsEverythingAndNothingRemains() {
        let c = NoticeLines.collapse(["a", "b"], maxLines: 3)
        XCTAssertEqual(c.visible, ["a", "b"])
        XCTAssertEqual(c.more, 0)
    }

    func testExactlyTheCapShowsEverythingAndNothingRemains() {
        let c = NoticeLines.collapse(["a", "b", "c"], maxLines: 3)
        XCTAssertEqual(c.visible, ["a", "b", "c"])
        XCTAssertEqual(c.more, 0)
    }

    func testPastTheCapKeepsTheFirstOnesInOrderAndCountsTheRest() {
        let c = NoticeLines.collapse(["a", "b", "c", "d", "e"], maxLines: 3)
        XCTAssertEqual(c.visible, ["a", "b", "c"])
        XCTAssertEqual(c.more, 2)
    }

    func testNoMessagesShowsNothing() {
        let c = NoticeLines.collapse([], maxLines: 3)
        XCTAssertEqual(c.visible, [])
        XCTAssertEqual(c.more, 0)
    }

    func testACapOfZeroOrLessHidesEverythingButStillCountsIt() {
        XCTAssertEqual(NoticeLines.collapse(["a", "b"], maxLines: 0).visible, [])
        XCTAssertEqual(NoticeLines.collapse(["a", "b"], maxLines: 0).more, 2)
        XCTAssertEqual(NoticeLines.collapse(["a", "b"], maxLines: -1).more, 2)
    }
}
