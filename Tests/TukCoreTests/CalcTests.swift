import XCTest
@testable import TukCore

final class CalcTests: XCTestCase {
    func a(_ s: String) -> String? { Answer.of(s)?.shown }
    func testSums() {
        XCTAssertEqual(a("128*1.1"), "140.8")
        XCTAssertEqual(a("0.1+0.2"), "0.3")
        XCTAssertEqual(a("2+3*4^2"), "50")
        XCTAssertEqual(a("-(3+4)×2"), "-14")
        XCTAssertEqual(a("(1+2"), "3")
        XCTAssertEqual(a("1,234,567 * 2"), "2,469,134"); XCTAssertEqual(Answer.of("1,234,567 * 2")?.copied, "2469134")
        XCTAssertEqual(a("1000+10%"), "1,100"); XCTAssertEqual(a("200*15%"), "30"); XCTAssertEqual(a("-2^2"), "-4"); XCTAssertEqual(a("10-2-3"), "5")
        XCTAssertEqual(a("10/3"), "3.33333333333")
        XCTAssertEqual(a("1-1"), "0")
    }
    func testNotSums() {
        for s in ["", "saf", "128", "-5", "1password", "7-zip", "3+", "1/0", "2048 게임", "1..2+1", "mp3", "()", "+", "k8s", "٣+٣"] { XCTAssertNil(Answer.of(s), s) }
        XCTAssertNil(Answer.of(String(repeating: "(", count: 190) + "1+1"))
        XCTAssertNotNil(Answer.of("99999999999999999999*9"))
    }
    func testUnits() {
        XCTAssertEqual(a("10km mi"), "6.21371 mi"); XCTAssertEqual(a("10 km to mi"), "6.21371 mi")
        XCTAssertEqual(a("72f"), "22.2222 °C"); XCTAssertEqual(a("-40c f"), "-40 °F")
        XCTAssertEqual(a("34평"), "112.397 ㎡"); XCTAssertEqual(a("90분"), "1.5 시간"); XCTAssertEqual(a("1gib mb"), "1,073.74 MB")
        XCTAssertNil(a("10km kg")); XCTAssertNil(a("10 foo"))
    }
    func testGlance() {
        XCTAssertEqual(Glance("#FF8418"), .color(0xFF8418)); XCTAssertEqual(Glance(" #f80\n"), .color(0xFF8800)); XCTAssertEqual(Glance("#제목"), .words); XCTAssertEqual(Glance("#12345"), .words)
        XCTAssertEqual(Glance("https://www.apple.com/kr?x=1"), .link("apple.com")); XCTAssertEqual(Glance("see https://a.b"), .words); XCTAssertEqual(Glance("hello"), .words)
    }
}
