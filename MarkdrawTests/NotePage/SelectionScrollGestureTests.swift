import XCTest
@testable import Markdraw

final class SelectionScrollGestureTests: XCTestCase {
    func testThePageRestsAwayFromItsEdges() {
        for y in [1_050.0, 1_400, 1_750] {
            XCTAssertEqual(selectionScrollSpeed(at: y, between: 1_000, and: 1_800), 0)
        }
    }

    func testThePageScrollsFasterTheCloserTheTouchIsToAnEdge() {
        let downwards = [1_760.0, 1_780, 1_800].map { selectionScrollSpeed(at: $0, between: 1_000, and: 1_800) }
        XCTAssertEqual(downwards, downwards.sorted())
        XCTAssertGreaterThan(downwards[0], 0)

        let upwards = [1_040.0, 1_020, 1_000].map { selectionScrollSpeed(at: $0, between: 1_000, and: 1_800) }
        XCTAssertEqual(upwards.map { -$0 }, downwards)
    }

    func testTheSpeedIsLimitedOutsideOfTheWindow() {
        XCTAssertEqual(
            selectionScrollSpeed(at: 2_500, between: 1_000, and: 1_800),
            selectionScrollSpeed(at: 1_800, between: 1_000, and: 1_800)
        )
    }
}
