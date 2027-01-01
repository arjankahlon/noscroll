import XCTest
@testable import FollowingCore

final class ScrubTests: XCTestCase {
    func testSlideFromOffset() {
        XCTAssertEqual(slideAt(offset: 0, width: 390, count: 4), 0)
        XCTAssertEqual(slideAt(offset: 194, width: 390, count: 4), 0)
        XCTAssertEqual(slideAt(offset: 196, width: 390, count: 4), 1)
        XCTAssertEqual(slideAt(offset: -50, width: 390, count: 4), 0)      // pulled past the ends
        XCTAssertEqual(slideAt(offset: 1300, width: 390, count: 4), 3)
        XCTAssertEqual(slideAt(offset: 390, width: 0, count: 4), 0)
    }
    func testOneSlidePerStepBothWays() {
        var s = Scrub(count: 4, slide: 1, x: 100)
        XCTAssertFalse(s.move(to: 100 + s.step * 0.9))
        XCTAssertTrue(s.move(to: 100 + s.step)); XCTAssertEqual(s.slide, 2)
        XCTAssertFalse(s.move(to: 100 + s.step * 0.1))       // needs a whole step back
        XCTAssertTrue(s.move(to: 100)); XCTAssertEqual(s.slide, 1)
        XCTAssertTrue(s.move(to: 100 + s.step * 2)); XCTAssertEqual(s.slide, 3)   // a quick move skips
    }
    func testTurningRoundAtTheEndsWorksAtOnce() {
        var s = Scrub(count: 3, slide: 2, x: 100)
        XCTAssertFalse(s.move(to: 300))
        XCTAssertTrue(s.move(to: 300 - s.step)); XCTAssertEqual(s.slide, 1)
        s = Scrub(count: 3, slide: 0, x: 100)
        XCTAssertFalse(s.move(to: 20))
        XCTAssertTrue(s.move(to: 20 + s.step)); XCTAssertEqual(s.slide, 1)
    }
    func testTwentySlidesInOneSweep() {
        var s = Scrub(count: 20, slide: 0, x: 60)
        _ = s.move(to: 60 + 220)
        XCTAssertEqual(s.slide, 19)
    }
}
