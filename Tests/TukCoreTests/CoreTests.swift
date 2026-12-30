import XCTest
@testable import TukCore

final class CoreTests: XCTestCase {
    func score(_ q: String, _ name: String) -> Int { Term(name).score(Query(q)) }

    func testKorean() {
        XCTAssertEqual(score("ㅅㅅㅌ", "시스템 설정"), 780)
        XCTAssertGreaterThan(score("ㅅㅈ", "시스템 설정"), 0)
        for partial in ["ㅋ", "크", "클", "크로", "크롬"] { XCTAssertGreaterThanOrEqual(score(partial, "크롬"), 780, partial) }
        // 파일 이름은 자모가 풀린(NFD) 채로 올 수 있다.
        XCTAssertEqual(score("메모", "메모".decomposedStringWithCanonicalMapping), 1000)
        XCTAssertEqual(score("ㅁㅁ", "크롬"), 0)
        XCTAssertEqual(score("ㅅㅅ", "battle"), 0)   // ㅅ 은 t 키지만 "tt" 로 보지 않는다
    }

    func testWrongInputMode() {
        XCTAssertGreaterThanOrEqual(score("초개ㅡㄷ", "Google Chrome"), 800)
        XCTAssertEqual(score("zmfha", "크롬"), 1000)
    }

    func testEnglish() {
        XCTAssertGreaterThan(score("saf", "Safari"), score("far", "Safari"))
        XCTAssertEqual(score("vsc", "Visual Studio Code"), 750)
        XCTAssertGreaterThanOrEqual(score("time", "QuickTime Player"), 800)
        XCTAssertEqual(score("xyz", "Safari"), 0)
        XCTAssertEqual(score("", "Safari"), 0)
    }

    func testSlips() {
        for (typed, name) in [("chorme", "Google Chrome"), ("safrai", "Safari"), ("slakc", "Slack"), ("terminla", "Terminal"), ("notoin", "Notion"), ("calander", "Calendar"), ("크로므", "크롬"), ("카카어톡", "카카오톡"), ("초개ㅡㄷ", "Google Chrome")] {
            XCTAssertGreaterThanOrEqual(score(typed, name), 300, typed)
        }
        XCTAssertEqual(score("mail", "Maps"), 0); XCTAssertEqual(score("note", "Nova"), 0); XCTAssertEqual(score("xcode", "Clock"), 0)
        XCTAssertGreaterThan(score("safari", "Safari"), score("safrai", "Safari"))
    }

    func testRank() {
        func r(_ match: Int, running: Bool = false, current: Bool = false, used: Double = 0, picked: Bool = false) -> Rank {
            Rank(match: match, running: running, current: current, used: used, picked: picked)
        }
        let idle = [r(1, used: 90), r(2, running: true, current: true, used: 100), r(3, running: true, used: 50),
                    r(4, used: 10), r(5, running: true, used: 80)]
        XCTAssertEqual(idle.sorted(by: Rank.idle).map(\.match), [5, 3, 2, 1, 4])
        // 앞부분이 맞으면 떠 있는 앱이 먼저, 듬성듬성 맞은 것은 떠 있어도 뒤.
        XCTAssertTrue(Rank.typed(r(800, running: true), r(1000, used: 99)))
        XCTAssertTrue(Rank.typed(r(800), r(300, running: true)))
        XCTAssertTrue(Rank.typed(r(800, running: true, used: 1, picked: true), r(900, running: true, used: 9)))
    }

    func testUsageMeasuresOneBusyCore() throws {
        let me = getpid()
        let sampler = UsageSampler(owner: { $0 })
        XCTAssertEqual(sampler.sample()[me]?.cpu.count, 0)   // 처음 한 번은 비교할 값이 없다
        let end = Date().addingTimeInterval(0.4)
        while Date() < end {}
        let u = try XCTUnwrap(sampler.sample()[me])
        XCTAssertGreaterThan(u.cpu[0], 50)
        XCTAssertLessThan(u.cpu[0], 150)
        XCTAssertGreaterThan(u.memory[0], 1_000_000)
    }

    func testUsageShape() {
        var u = Usage()
        for i in 0..<60 { u.add(cpu: 2, memory: i == 59 ? 1010 * 1_048_576 : 1000 * 1_048_576) }
        XCTAssertEqual(u.cpu.count, Usage.length)
        XCTAssertLessThan(u.cpuShape.max()!, 0.1)
        XCTAssertLessThan(u.memoryShape.max()! - u.memoryShape.min()!, 0.1)   // 1% 변화는 거의 평평
        XCTAssertEqual(u.memoryText, "1.0 GB")
        XCTAssertEqual(u.cpuText, "2%")
    }

    func testSessions() {
        let lines = """
        {"id":"20","label":"down","cwd":"/a/bloomery","exit":null,"status":{"state":"working","message":null,"blocked_kind":null}}
        {"id":"59","label":"qa","cwd":"/a/review","exit":null,"status":{"state":"done","message":"승인 대기","blocked_kind":null}}
        {"id":"60","label":null,"cwd":"/a/tuk","exit":null,"status":{"state":"working","message":null,"blocked_kind":"permission"}}
        {"id":"61","label":"old","cwd":"/a/b","exit":{"code":0},"status":null}
        깨진 줄
        """
        let s = Session.parse(Data(lines.utf8))
        XCTAssertEqual(s.map(\.id), [60, 59, 20])   // 묻는 것 → 끝난 것 → 일하는 것, 종료된 것은 뺀다
        XCTAssertEqual(s[0].name, "tuk")
        XCTAssertEqual(s[1].link.absoluteString, "battle://session/59")
    }

    func store(_ items: Int = 1000, _ bytes: Int = 1000) throws -> ClipStore {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return try ClipStore(directory: dir, maxItems: items, maxImageBytes: bytes)
    }
    func at(_ n: Double) -> Date { Date(timeIntervalSince1970: n) }

    func testDuplicateMovesToTop() throws {
        let s = try store()
        try s.add(.text, text: "하나", app: "a", at: at(1))
        try s.add(.text, text: "둘", app: "a", at: at(2))
        try s.add(.text, text: "하나", app: "a", at: at(3))
        XCTAssertEqual(try s.list().map(\.preview), ["하나", "둘"])
    }

    func testSearchTreatsWildcardsLiterally() throws {
        let s = try store()
        try s.add(.text, text: "100% 완료", app: "a")
        try s.add(.text, text: "1000 완료", app: "a")
        XCTAssertEqual(try s.list(matching: "0%").map(\.preview), ["100% 완료"])
        XCTAssertEqual(try s.list(matching: "완료").count, 2)
    }

    func testLimits() throws {
        let s = try store(3)
        for i in 1...5 { try s.add(.text, text: "\(i)", app: "a", at: at(Double(i))) }
        XCTAssertEqual(try s.list().map(\.preview), ["5", "4", "3"])
        let t = try store()
        for i in 1...3 { try t.add(.image, text: "\(i)", data: Data(repeating: UInt8(i), count: 400), app: "a", at: at(Double(i))) }
        XCTAssertEqual(try t.list().map(\.preview), ["3", "2"])
    }

    func testFullContentAndDelete() throws {
        let s = try store()
        let long = String(repeating: "가\u{0}나", count: 5000)
        try s.add(.text, text: long, app: "a")
        let id = try XCTUnwrap(s.list().first?.id)
        XCTAssertEqual(try s.content(id)?.text, long)
        try s.delete(id)
        XCTAssertTrue(try s.list().isEmpty)
    }

    func testLoadIsARatio() {
        let l = Load(cpu: 0.5)
        XCTAssertTrue((0.01...1).contains(l.memory), "\(l.memory)")
        XCTAssertTrue([1, 2, 4].contains(l.pressure), "\(l.pressure)")
    }

    func testVitals() {
        let s = VitalsSampler()
        _ = s.sample()
        usleep(200_000)
        let v = s.sample()
        XCTAssertEqual(v.cores.count, ProcessInfo.processInfo.processorCount)
        XCTAssertTrue(v.cores.allSatisfy { (0...1).contains($0) })
        XCTAssertGreaterThan(v.app, 0)
        XCTAssertLessThanOrEqual(v.app + v.wired + v.packed, v.memory * 1.05)
        XCTAssertGreaterThan(v.diskSize, v.diskFree)
        XCTAssertGreaterThan(v.uptime, 0)
        XCTAssertEqual(Vitals.size(999), "999 B")
        XCTAssertEqual(Vitals.size(999_600), "1.0 MB")
        XCTAssertEqual(Vitals.size(412_300_000_000), "412 GB")
        XCTAssertEqual(Vitals.gigs(51_539_607_552), "48")
        XCTAssertEqual(Vitals.since(90_000), "1일")
    }
}
