import XCTest
@testable import TukCore

final class SwipeTests: XCTestCase {
    func testWheelFollowsTheHandAndPicksTheNearestRow() {
        var w = Wheel(at: 0, row: 0), felt = 0
        for _ in 0..<90 { if w.turn(1, of: 10) == .row { felt += 1 } }   // 석 줄
        XCTAssertEqual(w.row, 3); XCTAssertEqual(felt, 3)
        XCTAssertEqual(w.shown(of: 10), 3, accuracy: 0.001)
    }
    func testATremblingHandAtTheBorderKeepsTheRow() {
        var w = Wheel(at: 0.49, row: 0)
        for i in 0..<20 { XCTAssertNil(w.turn(i % 2 == 0 ? 1 : -1, of: 5)) }
        XCTAssertEqual(w.row, 0)
    }
    func testTheEndIsFeltOnceAndGivesALittle() {
        var w = Wheel(at: 1, row: 1), ends = 0
        for _ in 0..<40 { if w.turn(5, of: 3) == .end { ends += 1 } }
        XCTAssertEqual(w.row, 2); XCTAssertEqual(ends, 1)
        XCTAssertGreaterThan(w.shown(of: 3), 2); XCTAssertLessThan(w.shown(of: 3), 2.5)
        for _ in 0..<40 { _ = w.turn(-5, of: 3) }
        XCTAssertEqual(w.row, 0)
    }
    func testCoastingStopsAtTheEndAndEmptyListsStayStill() {
        var w = Wheel(at: 0, row: 0)
        _ = w.turn(9_000, of: 4, coasting: true)
        XCTAssertEqual(w.shown(of: 4), 3); XCTAssertTrue(w.isAtEnd(of: 4)); XCTAssertEqual(w.row, 3)
        var none = Wheel(at: 0, row: 0)
        XCTAssertNil(none.turn(50, of: 0)); XCTAssertEqual(none.shown(of: 0), 0)
    }
    func testASwipeKeepsItsDirection() {
        var s = Swipe()
        XCTAssertEqual(s.move(dx: 1, dy: -3), 0)
        XCTAssertEqual(s.move(dx: 1, dy: -3), 6)      // 앞의 3점도 함께
        XCTAssertEqual(s.axis, .row)
        XCTAssertEqual(s.move(dx: -80, dy: -1), 1); XCTAssertEqual(s.axis, .row)
        var t = Swipe()
        for _ in 0..<10 { XCTAssertEqual(t.move(dx: -10, dy: 2), 0) }
        XCTAssertEqual(t.axis, .tab); XCTAssertEqual(t.across, 100)
    }
    func testPulsesKeepApart() {
        var p = Pulse()
        XCTAssertTrue(p.allows(0)); XCTAssertFalse(p.allows(0.03)); XCTAssertTrue(p.allows(0.03, strong: true)); XCTAssertTrue(p.allows(0.1))
        var q = Pulse()
        XCTAssertEqual((0..<200).filter { q.allows(Double($0) * 0.01) }.count, 24)
    }
}
