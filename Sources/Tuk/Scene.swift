import AppKit
import TukCore

/// 목록 한 줄에 보이는 것.
struct Row {
    var title = "", note = "", trail = ""
    var icon: NSImage?, usage: Usage?
    var awake = true            // 떠 있는 앱
    var state: String?          // battle 세션
    var picture: CGImage?, shape = CGSize(width: 4, height: 3)   // 창
}

/// 다이얼 가운데에 크게 보이는, 지금 고른 것.
struct Core {
    enum Face { case none, icon(NSImage), picture(NSImage), color(NSColor), words(String) }
    var face = Face.none, title = "", note = "", alarm = false
}

/// 화면에 그리는 모든 것. 왼쪽 위가 원점이고 크기는 늘 `size` 다. 휨과 번짐은 `Beam` 이 나중에 입힌다.
@MainActor final class Scene {
    static let size = CGSize(width: 1480, height: 780)
    static let dial = CGPoint(x: 400, y: 390)
    static let dialRect = CGRect(x: 20, y: 40, width: 760, height: 700), listRect = CGRect(x: 560, y: 30, width: 900, height: 720), sideRect = CGRect(x: 1136, y: 60, width: 330, height: 660)
    /// 터미널이 놓이는 자리.
    static let screen = CGRect(x: 740, y: 150, width: 660, height: 450)
    /// 터미널이 옆 판들처럼 기운 정도. 오른쪽으로 갈수록 내려간다.
    static let tilt: CGFloat = 0.035
    private static let paper = CGRect(x: 1136, y: 214, width: 296, height: 330)
    static let names: [Mode: String] = [.apps: "앱", .places: "세션·탭", .clips: "클립보드", .windows: "창", .terminal: "터미널"]
    /// 지금 있는 탭. battle 이 없으면 세션이, 켜지 않았으면 창이 빠진다.
    var modes: [Mode] = [.apps, .places, .clips, .terminal]
    /// 탭이 고리 왼쪽에 놓이는 각도. 몇 개든 가운데를 맞춘다.
    func angle(_ m: Mode) -> CGFloat { 3.085 + 0.31 * (CGFloat(modes.count - 1) / 2 - CGFloat(modes.firstIndex(of: m) ?? 0)) }

    var mode = Mode.apps
    // 가운데
    var query = "", caret = 0, marked = NSRange(location: NSNotFound, length: 0), picked = NSRange(location: 0, length: 0), caretOn = true
    // 다이얼
    var load = Load(), vitals: [Vitals] = [], shares: [(share: Double, mine: Bool)] = [], grow: CGFloat = 1
    /// 가운데에 보이는 것, 고리 둘이 가리키는 값과 그 이름. 앱을 고르면 그 앱의 것이다.
    var core = Core(), aim = (cpu: 0.0, memory: 0.0), gauge = "", answer: String?
    var cpu: CGFloat = 0, memory: CGFloat = 0, tabAt: CGFloat = 3.55   // 고리와 탭 표시가 지금 보이는 자리
    // 목록
    var count = 0, focus: CGFloat = 0, row: (Int) -> Row = { _ in Row() }, empty = ""
    var hints: [(String, String)] = [], notice: (symbol: String, text: String, urgent: Bool)?, unfold: CGFloat = 1   // unfold: 알림이 펼쳐진 정도
    // 클립보드
    var preview = "", picture: NSImage?, previewTop: CGFloat = 0
    var terminalTitle = ""

    private(set) var rowRects: [(Int, CGRect)] = []
    private(set) var tabRects: [(Mode, CGRect)] = []
    private struct Prints { let source: NSImage, real: CGImage, ink: CGImage }
    private var inks: [ObjectIdentifier: Prints] = [:]
    private final class Line {
        let line: CTLine, width: CGFloat
        init(_ l: CTLine) { line = l; width = CTLineGetTypographicBounds(l, nil, nil, nil) }
    }
    private let lines: NSCache<NSString, Line> = { let c = NSCache<NSString, Line>(); c.countLimit = 400; return c }()
    private var c: CGContext!
    private var previewHeight: CGFloat = 0

    // MARK: 붓

    private func O(_ a: CGFloat) -> CGColor { Look.orange.withAlphaComponent(a).cgColor }
    private func R(_ a: CGFloat) -> CGColor { Look.ember.withAlphaComponent(a).cgColor }
    private func Y(_ a: CGFloat) -> CGColor { Look.warm.withAlphaComponent(a).cgColor }
    private enum Side { case left, center, right }

    @discardableResult
    private func text(_ s: String, _ x: CGFloat, _ y: CGFloat, _ size: CGFloat, _ color: CGColor, _ side: Side = .left, bold: Bool = false, room: CGFloat = .infinity) -> CGFloat {
        guard !s.isEmpty else { return 0 }
        let size = (size * 2).rounded() / 2   // 바퀴가 도는 동안 글꼴을 끝없이 만들지 않게
        let key = "\(s)|\(size)|\(bold)|\(room)|\(color.components ?? [])" as NSString
        let set = lines.object(forKey: key) ?? {
            let paint = NSColor(cgColor: color) ?? .white, font = Look.font(size, bold: bold)
            var line = CTLineCreateWithAttributedString(Look.text(s, font, paint))
            if CTLineGetTypographicBounds(line, nil, nil, nil) > room {
                line = CTLineCreateTruncatedLine(line, room, .end, CTLineCreateWithAttributedString(Look.text("…", font, paint))) ?? line
            }
            let made = Line(line)
            lines.setObject(made, forKey: key)
            return made
        }()
        let line = set.line, w = set.width
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        c.textPosition = CGPoint(x: side == .left ? x : side == .center ? x - w / 2 : x - w, y: y)
        CTLineDraw(line, c)
        return w
    }
    private func line(_ p: [CGPoint], _ w: CGFloat, _ color: CGColor, close: Bool = false) {
        c.beginPath()
        c.addLines(between: p)
        if close { c.closePath() }
        c.setLineWidth(w)
        c.setStrokeColor(color)
        c.strokePath()
    }
    private func box(_ r: CGRect, _ color: CGColor) { c.setFillColor(color); c.fill(r) }
    /// 가로로 식어 가는 빛. 한 줄만 만들어 두고 늘여 쓴다.
    private static func heat(_ colors: [(CGFloat, Int, CGFloat)]) -> CGImage {
        let space = CGColorSpace(name: CGColorSpace.sRGB)!, n = 256
        let k = CGContext(data: nil, width: n, height: 1, bitsPerComponent: 8, bytesPerRow: n * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let g = CGGradient(colorsSpace: space, colors: colors.map { Look.rgb($0.1).withAlphaComponent($0.2).cgColor } as CFArray, locations: colors.map(\.0))!
        k.drawLinearGradient(g, start: .zero, end: CGPoint(x: n, y: 0), options: [])
        return k.makeImage()!
    }
    private static let burning = heat([(0, 0xFFB850, 1), (0.10, 0xEC7410, 0.98), (0.21, 0xB43806, 0.96), (0.6, 0x962804, 0.94), (1, 0x561202, 0.9)])

    // MARK: 비스듬히 선 다이얼 (왼쪽이 가깝다)

    private static let turn = (cos: CGFloat(cos(0.52)), sin: CGFloat(sin(0.52))), tip = (cos: CGFloat(cos(-0.16)), sin: CGFloat(sin(-0.16)))
    private func P(_ r: CGFloat, _ a: CGFloat, _ z: CGFloat = 0) -> CGPoint {
        let x = r * cos(a), y = r * sin(a), t = Self.turn, u = Self.tip
        let X = x * t.cos + z * t.sin, d = x * t.sin + z * t.cos
        let k = 1150 / (1150 + y * u.sin + d * u.cos)
        return CGPoint(x: Self.dial.x + X * k * 1.08, y: Self.dial.y + (y * u.cos - d * u.sin) * k)
    }
    private func band(_ r0: CGFloat, _ r1: CGFloat, _ a: CGFloat, _ b: CGFloat, _ color: CGColor, _ z: CGFloat = 0) {
        guard b > a else { return }
        let n = max(2, Int((b - a) * 14))
        c.beginPath()
        c.addLines(between: (0...n).map { P(r1, a + (b - a) * CGFloat($0) / CGFloat(n), z) } + (0...n).reversed().map { P(r0, a + (b - a) * CGFloat($0) / CGFloat(n), z) })
        c.closePath()
        c.setFillColor(color)
        c.fillPath()
    }
    private func arc(_ r: CGFloat, _ a: CGFloat, _ b: CGFloat, _ w: CGFloat, _ color: CGColor, _ z: CGFloat = 0) { band(r - w / 2, r + w / 2, a, b, color, z) }
    private func octagon(_ r: CGFloat, _ z: CGFloat, _ w: CGFloat, _ color: CGColor, turn: CGFloat = 0) { line((0..<8).map { P(r, CGFloat($0) * .pi / 4 + .pi / 8 + turn, z) }, w, color, close: true) }

    func drawDial(_ context: CGContext) {
        c = context
        let round = CGFloat.pi * 2, rest = 1 - grow   // rest: 열리는 동안 층마다 다른 쪽에서 돌아 들어온다
        // 뒤 화면이 비치지 않게 받치는 원판
        c.beginPath(); c.addLines(between: (0..<72).map { P(230, CGFloat($0) / 72 * round) }); c.closePath(); c.setFillColor(Look.rgb(0x0C0502).withAlphaComponent(0.66).cgColor); c.fillPath()
        // 가장 먼 층
        octagon(300 * (1 + 0.16 * rest), 190, 1.6, R(0.6), turn: -1.1 * rest); octagon(312 * (1 + 0.28 * rest), 190, 1, R(0.25), turn: 0.8 * rest)
        arc(262, -1.9 + 2 * rest, 2.6 + 2 * rest, 3, R(0.5), 130); arc(272, -0.4 - 2.4 * rest, 1.1 - 2.4 * rest, 8, R(0.3), 130)
        // 눈금
        for i in 0..<Int(180 * grow) {
            let a = CGFloat(i) / 180 * round, long = i % 15 == 0
            line([P(232, a), P(long ? 246 : 237, a)], 1, long ? Y(0.95) : O(0.45))
        }
        arc(230, 0, round, 1, O(0.5))
        // 바깥 막대: 최근 CPU. 흰 쪽이 지금이다.
        let n = Apps.vitalsLength, from = -CGFloat.pi * 0.95, span = CGFloat.pi * 1.45
        arc(203, from, from + span, 1, O(0.7))
        for i in 0..<n {
            let k = vitals.count - n + i, v = k >= 0 ? CGFloat(vitals[k].cpu) : 0, a = from + CGFloat(i) / CGFloat(n) * span
            band(204, 204 + 2 + 20 * v * grow, a, a + span / CGFloat(n) * 0.66, i > n - 4 ? Look.hot.cgColor : O(0.3 + 0.6 * CGFloat(i) / CGFloat(n)))
        }
        // 토막 난 고리: 떠 있는 앱들이 메모리를 나눠 쓰는 몫. 고른 앱이 희다.
        var a = CGFloat.pi * 0.62 - 1.2 * rest
        for (i, s) in shares.enumerated() {
            let w = CGFloat(s.share) * .pi * 1.62 * grow
            band(174, 194, a, a + w, s.mine ? Look.hot.cgColor : O(max(0.25, 0.72 - 0.06 * CGFloat(i))), -26)
            a += w + 0.04
        }
        arc(168, 0, round, 1, O(0.35), -26)
        // 굵은 고리 = 전체 CPU, 가는 고리 = 전체 메모리
        let s0 = CGFloat.pi * 0.64, full = CGFloat.pi * 1.72, cpu = min(max(self.cpu, 0), 1) * grow, mem = min(max(memory, 0), 1) * grow
        arc(148, s0, s0 + full, 15, R(0.2), -58)
        for i in 0..<30 where cpu > 0.004 {
            let t = CGFloat(i) / 30, g = Look.rgb(Int(95 + 138 * t) << 8 | 0xFF0000 | Int(14 + 120 * t))
            arc(148, s0 + full * cpu * t, s0 + full * cpu * (t + 0.036), 15, g.withAlphaComponent(0.95).cgColor, -58)
        }
        arc(148, s0, s0 + full * cpu, 3.5, Look.hot.cgColor, -58)
        line([P(134, s0 + full * cpu, -58), P(166, s0 + full * cpu, -58)], 3, Look.ink.cgColor)
        arc(131, s0, s0 + full, 4, R(0.25), -58)
        arc(131, s0, s0 + full * mem, 4, load.pressure >= 4 && mode != .apps ? Look.alarm.cgColor : Y(0.95), -58)
        octagon(112, -84, 1.3, Y(0.7), turn: 0.8 * rest); octagon(118, -84, 1, O(0.3), turn: -0.8 * rest)
        drawCenter()
        // 탭
        tabRects = []
        for m in modes {
            let name = Self.names[m]!, at = angle(m)
            let on = m == mode, p = P(276, at)
            band(254, 259, at - 0.12, at + 0.12, O(0.6))
            let room = Look.text(name, Look.font(on ? 15 : 13), .white).size().width
            box(CGRect(x: p.x - room - 8, y: p.y - 12, width: room + 14, height: 24), Look.rgb(0x1A0902).withAlphaComponent(0.62).cgColor)
            let w = text(name, p.x, p.y + 5, on ? 15 : 13, on ? Look.hot.cgColor : Y(0.95), .right)
            tabRects.append((m, CGRect(x: p.x - w - 14, y: p.y - 22, width: w + 50, height: 44)))
        }
        if mode != .setup { band(250, 264, tabAt - 0.12, tabAt + 0.12, Look.hot.cgColor) }
    }

    private func drawCenter() {
        c.saveGState()
        let o = P(0, 0, -84)
        c.concatenate(CGAffineTransform(a: 0.95, b: 0.03, c: 0, d: 1, tx: o.x, ty: o.y))
        if !query.isEmpty, mode != .terminal, mode != .setup {
            if let answer {
                drawQuery(largest: 22, at: -34)
                var size: CGFloat = 46
                let wide = Look.text(answer, Look.font(size), .white).size().width
                if wide > 172 { size = max(15, size * 172 / wide) }
                text(answer, 0, 8 + size * 0.3, size, Look.ink.cgColor, .center, room: 180)
                text("↩ 복사", 0, 52, 12, Y(1), .center)
            } else {
                text(count > 0 ? "\(Int(focus.rounded()) + 1) / \(count)" : "찾기", 0, -56, 12, Y(1), .center)
                drawQuery(largest: 58, at: -8)
                // 바로 아래에 ↩ 를 누르면 열릴 것.
                if count == 0 { text(empty, 0, 42, 13, Y(1), .center) }
                else {
                    let r = row(min(max(Int(focus.rounded()), 0), count - 1)), wide = min(140, Look.text(r.title, Look.font(14), .white).size().width), x = -(wide + 24) / 2
                    if let i = r.icon { put(i, CGRect(x: x, y: 27, width: 19, height: 19)) }
                    text(r.title, x + 24, 42, 14, Look.ink.cgColor, room: 140)
                }
            }
        } else { drawCore() }
        text(gauge, 0, 66, 11, O(1), .center, room: 160)
        c.restoreGState()
    }
    private func percent(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 100).rounded()) }

    private func drawCore() {
        // 치기 전에도 여기가 입력하는 자리임이 보이게 한다. 치면 글자가 가운데로 커진다.
        if mode != .terminal && mode != .setup {
            let w = Look.text("이름을 치세요", Look.font(13), .white).size().width
            box(CGRect(x: -w / 2 - 7, y: -78, width: 2, height: 15), Look.ink.cgColor)
            text("이름을 치세요", 2, -66, 13, Y(1), .center)
            line([CGPoint(x: -62, y: -58), CGPoint(x: 62, y: -58)], 1, O(0.6))
        }
        let spot = CGRect(x: -62, y: -50, width: 124, height: 62)
        func fit(_ i: NSImage, _ most: CGSize) { let k = min(most.width / max(1, i.size.width), most.height / max(1, i.size.height)), w = i.size.width * k, h = i.size.height * k; put(i, CGRect(x: -w / 2, y: spot.midY - h / 2, width: w, height: h)) }
        switch core.face {
        case .none: break
        case .icon(let i) where i.isTemplate || i.size.height > 40: put(i, CGRect(x: -i.size.width / 2, y: spot.midY - i.size.height / 2, width: i.size.width, height: i.size.height))
        case .icon(let i): fit(i, CGSize(width: 62, height: 62))
        case .picture(let i): fit(i, spot.size)
        case .color(let p):
            box(CGRect(x: -33, y: spot.minY, width: 66, height: 60), p.cgColor)
            c.setStrokeColor(Look.hot.cgColor); c.setLineWidth(1.2); c.stroke(CGRect(x: -33, y: spot.minY, width: 66, height: 60))
        case .words(let s):
            let style = NSMutableParagraphStyle()
            (style.alignment, style.lineSpacing) = (.center, 1)
            NSAttributedString(string: s, attributes: [.font: Look.font(s.count < 16 ? 21 : 14.5), .foregroundColor: Look.hot, .paragraphStyle: style])
                .draw(with: CGRect(x: -80, y: -48, width: 160, height: core.title.isEmpty ? 84 : 60), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        if core.alarm, caretOn {
            let corners = (0..<8).map { i -> CGPoint in let a = CGFloat(i) * .pi / 4 + .pi / 8; return CGPoint(x: 104 * cos(a), y: 104 * sin(a)) }
            line(corners, 3, Look.alarm.cgColor, close: true)
        }
        text(core.title, 0, 33, 15.5, Look.ink.cgColor, .center, room: 172)
        text(core.note, 0, 50, 11.5, core.alarm ? Look.alarm.cgColor : Y(1), .center, room: 172)
    }

    /// 입력 칸은 보이지 않게 따로 있고(한글 조합을 맡는다), 글자와 커서는 여기서 그린다.
    private func drawQuery(largest: CGFloat, at middle: CGFloat) {
        let room: CGFloat = 176, s = query as NSString
        var size = largest
        var l = CTLineCreateWithAttributedString(Look.text(query, Look.font(size), Look.hot))
        let wide = CTLineGetTypographicBounds(l, nil, nil, nil)
        if wide > room { size = max(min(18, largest), size * room / wide); l = CTLineCreateWithAttributedString(Look.text(query, Look.font(size), Look.hot)) }
        let w = CTLineGetTypographicBounds(l, nil, nil, nil), base = size * 0.3
        let at = { (i: Int) in CGFloat(CTLineGetOffsetForStringIndex(l, min(max(i, 0), s.length), nil)) }
        // 아주 길면 커서가 있는 쪽을 보인다.
        let x = w <= room ? -w / 2 : min(-room / 2, max(room / 2 - w, -at(caret)))
        c.saveGState()
        defer { c.restoreGState() }
        c.translateBy(x: 0, y: middle)
        c.clip(to: CGRect(x: -room / 2 - 6, y: -48, width: room + 12, height: 74))
        if picked.length > 0 { box(CGRect(x: x + at(picked.location), y: base - size * 0.85, width: at(picked.upperBound) - at(picked.location), height: size * 1.1), O(0.55)) }
        c.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        c.textPosition = CGPoint(x: x, y: base)
        CTLineDraw(l, c)
        if marked.location != NSNotFound, marked.length > 0 { box(CGRect(x: x + at(marked.location), y: base + size * 0.16, width: at(marked.upperBound) - at(marked.location), height: 2), Y(1)) }
        if caretOn, picked.length == 0 { box(CGRect(x: x + at(caret) + 1.5, y: base - size * 0.72, width: max(2, size * 0.055), height: size * 0.82), Look.ink.cgColor) }
    }

    // MARK: 다이얼을 따라 도는 목록

    /// 고른 줄이 셋째 아래면 가운데 멈추고 목록이 돈다. 처음에는 위쪽에 걸려 아홉 줄이 다 보인다.
    private func slot(_ i: Int) -> CGFloat { CGFloat(i) - focus + min(0, focus - 3) }

    func drawList(_ context: CGContext) {
        c = context
        rowRects = []
        if mode == .terminal { drawTerminal() }
        else if count == 0 {
            box(CGRect(x: Self.dial.x + 318, y: Self.dial.y - 16, width: Look.text(empty, Look.font(16), .white).size().width + 24, height: 32), Look.rgb(0x1A0902).withAlphaComponent(0.7).cgColor)
            text(empty, Self.dial.x + 330, Self.dial.y + 5, 16, Look.pale.cgColor)
        }
        else if mode == .windows { drawPanes() }
        else {
            let near = Int(focus.rounded())
            for i in (max(0, near - 7)..<min(count, near + 10)).sorted(by: { abs(CGFloat($0) - focus) > abs(CGFloat($1) - focus) }) where abs(slot(i)) < 5.9 { drawRow(i) }
            if mode == .clips && !preview.isEmpty || picture != nil || mode == .setup { drawPaper() }
        }
        if let notice { drawNotice(notice.symbol, notice.text, notice.urgent) }
        var x: CGFloat = 700
        for (key, label) in hints {
            let w = max(24, Look.text(key, Look.font(12), .white).size().width + 13)
            box(CGRect(x: x, y: 664, width: w, height: 21), Look.rgb(0x1A0902).withAlphaComponent(0.8).cgColor)
            c.setStrokeColor(O(0.8)); c.setLineWidth(1)
            c.stroke(CGRect(x: x, y: 664, width: w, height: 21))
            text(key, x + w / 2, 679, 12, Look.hot.cgColor, .center)
            let room = Look.text(label, Look.font(12), .white).size().width
            box(CGRect(x: x + w, y: 664, width: room + 13, height: 21), Look.rgb(0x1A0902).withAlphaComponent(0.62).cgColor)
            x += w + 7 + text(label, x + w + 7, 679, 12, Y(1)) + 17
        }
    }

    private func plate(_ w: CGFloat, _ h: CGFloat) {
        c.beginPath()
        c.addLines(between: [CGPoint(x: 0, y: -h / 2), CGPoint(x: w - 10, y: -h / 2), CGPoint(x: w, y: -h / 2 + 10), CGPoint(x: w, y: h / 2), CGPoint(x: 0, y: h / 2)])
        c.closePath()
    }

    private func drawRow(_ i: Int) {
        let r = row(i), clips = mode == .clips || mode == .setup, d = CGFloat(i) - focus, away = abs(d), e = max(0, 1 - away), at = slot(i)
        func mix(_ a: CGFloat, _ b: CGFloat) -> CGFloat { a + (b - a) * e }
        let y = at * 43.5 + max(-1, min(1, d)) * 18, phi = asin(max(-0.95, min(0.95, y / 352)))
        let x = Self.dial.x + 345 * cos(phi) - 38 - 14 * e, cy = Self.dial.y + y
        let w = mix(clips ? 326 : 332, clips ? 380 : 420), h = mix(36, 62), far = 1 - 0.045 * min(away, 6)
        c.saveGState()
        c.interpolationQuality = .low
        c.setAlpha(max(0.7, 1 - 0.06 * away) * min(1, max(0, (5.9 - abs(at)) / 0.9)))
        // 다이얼에서 뻗는 선
        let q = P(243, phi * 0.92 - 0.1)
        line([q, CGPoint(x: x - 16, y: cy), CGPoint(x: x, y: cy)], mix(1, 2.5), e > 0.5 ? Look.hot.cgColor : O(0.6))
        box(CGRect(x: q.x - 2.5, y: q.y - 2.5, width: 5, height: 5), e > 0.5 ? Look.ink.cgColor : Y(0.9))
        c.concatenate(CGAffineTransform(a: far, b: at * 0.013 * (1 - 0.7 * e), c: 0, d: far, tx: x, ty: cy))
        rowRects.append((i, CGRect(x: x, y: cy - h / 2 - 2, width: w * far, height: h + 4)))
        if e > 0.3 { for k in [2, 1] as [CGFloat] { c.setStrokeColor(R(0.5 / k * e)); c.setLineWidth(1); c.stroke(CGRect(x: k * 8, y: -h / 2 - k * 6, width: w, height: h)) } }
        plate(w, h); c.setFillColor(Look.rgb(0x6A2202).withAlphaComponent(0.86).cgColor); c.fillPath()
        let face = CGRect(x: 0, y: -h / 2, width: w, height: h)
        if e > 0 { c.saveGState(); plate(w, h); c.clip(); c.setAlpha(e); c.interpolationQuality = .none; c.draw(Self.burning, in: face); c.restoreGState() }
        plate(w, h)
        c.setLineWidth(mix(1, 1.8)); c.setStrokeColor(e > 0.5 ? Look.hot.cgColor : O(0.62)); c.strokePath()
        if e < 0.5 { box(CGRect(x: 0, y: -h / 2, width: 3, height: h), O(r.awake ? 0.95 : 0.45)) }

        let on = e > 0.5, s = mix(25, 42), icon = CGRect(x: 12, y: -s / 2, width: s, height: s), tx = 12 + s + mix(11, 14)
        if let state = r.state { mark(state, icon, on) }
        else if let image = r.icon { if image.isTemplate { put(image, icon) } else if let p = prints(image) { c.saveGState(); c.translateBy(x: 0, y: icon.midY * 2); c.scaleBy(x: 1, y: -1); c.draw(on ? p.real : p.ink, in: icon); c.restoreGState() } }
        let edge = w - 11 - (i < 9 ? 32 : 0)
        if i < 9 { text("⌘\(i + 1)", w - 11, on ? 5 : 4.5, on ? 14 : 12, on ? Look.ink.cgColor : Y(0.95), .right) }
        var right = edge - 6
        if let u = r.usage {
            if on {
                text("CPU \(u.cpuText)", edge - 68, -5, 12, Look.ink.cgColor); text(u.memoryText, edge - 68, 19, 12, Look.ink.cgColor)
                spark(u.cpuShape, CGRect(x: edge - 146, y: -24, width: 70, height: 21), true); spark(u.memoryShape, CGRect(x: edge - 146, y: 5, width: 70, height: 16), true)
                right = edge - 154
            } else {
                text(u.memoryText, edge - 4, 4.5, 12, Y(0.95), .right); spark(u.cpuShape, CGRect(x: edge - 112, y: -7, width: 46, height: 14), false)
                right = edge - 118
            }
        } else if !r.trail.isEmpty {
            let color = r.state == "묻는 중" ? Look.ink.cgColor : on ? Look.ink.cgColor : Look.rgb(0xFFA850).cgColor
            right = edge - 12 - text(r.trail, edge - 4, 4.5, 12, color, .right)
        }
        let two = !r.note.isEmpty && (on || r.usage == nil && r.state != nil || clips), room = max(20, right - tx)
        let color = on ? Look.ink.cgColor : r.awake ? Look.pale.cgColor : Look.pale.withAlphaComponent(0.82).cgColor
        text(r.title, tx, two ? mix(-2, -4) : mix(5, 7), two ? mix(14, 18) : mix(15, 20), color, room: room)
        if two { text(r.note, tx, mix(13, 17), mix(11, 12), on ? Look.hot.cgColor : Y(0.88), room: room) }
        c.restoreGState()
    }

    // MARK: 펼친 창들

    private static let wall = CGRect(x: 712, y: 118, width: 720, height: 524)
    /// 창이 많을수록 작게. 한 번에 석 줄까지 보이고 나머지는 굴러 올라온다.
    var columns: Int { count <= 1 ? 1 : count <= 4 ? 2 : count <= 9 ? 3 : 4 }

    private func drawPanes() {
        let n = columns, rows = (count + n - 1) / n, seen = min(rows, 3), wall = Self.wall
        let w = wall.width / CGFloat(n), h = min(wall.height / CGFloat(seen), w * 0.78), top0 = wall.midY - h * CGFloat(seen) / 2
        let low = floor(focus), at = CGFloat(Int(low) / n) + (CGFloat(Int(low + 1) / n) - CGFloat(Int(low) / n)) * (focus - low)
        let top = min(max(at - 1, 0), CGFloat(rows - seen))
        func centre(_ i: Int) -> CGPoint {
            // 덜 찬 마지막 줄은 가운데로 모은다.
            let r = i / n, inRow = min(n, count - r * n), x = wall.midX + (CGFloat(i % n) - CGFloat(inRow - 1) / 2) * w
            return CGPoint(x: x, y: top0 + (CGFloat(r) - top + 0.5) * h + (x - wall.midX) * Self.tilt)
        }
        let chosen = centre(min(max(Int(focus.rounded()), 0), count - 1))
        line([P(243, (chosen.y - Self.dial.y) / 700), CGPoint(x: wall.minX - 18, y: chosen.y), chosen], 2, Look.hot.cgColor)
        for i in (0..<count).filter({ abs(CGFloat($0 / n) - top - CGFloat(seen - 1) / 2) < CGFloat(seen + 1) / 2 }).sorted(by: { abs(CGFloat($0) - focus) > abs(CGFloat($1) - focus) }) {
            let r = row(i), e = max(0, 1 - abs(CGFloat(i) - focus)), o = centre(i), on = e > 0.5
            let out = max(0, max(top - CGFloat(i / n), CGFloat(i / n) - top - CGFloat(seen - 1)))   // 화면 밖으로 나간 정도
            let k = min((w - 20) / r.shape.width, (h - 42) / r.shape.height), size = CGSize(width: max(70, r.shape.width * k), height: max(44, r.shape.height * k))
            c.saveGState()
            c.setAlpha((0.86 + 0.14 * e) * (1 - min(1, out)))
            c.concatenate(CGAffineTransform(a: 1 + 0.07 * e, b: Self.tilt, c: 0, d: 1 + 0.07 * e, tx: o.x, ty: o.y - 10))
            let face = CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height)
            if on { for j in [2, 1] as [CGFloat] { c.setStrokeColor(R(0.5 / j * e)); c.setLineWidth(1); c.stroke(face.offsetBy(dx: j * 6, dy: -j * 5)) } }
            box(face, Look.rgb(0x1A0902).cgColor)
            if let p = r.picture {
                c.saveGState()
                c.interpolationQuality = .low
                c.scaleBy(x: 1, y: -1)
                c.draw(p, in: face)
                c.restoreGState()
                // 고르지 않은 창은 주황 유리 너머로 본다.
                if e < 1 { c.saveGState(); c.setBlendMode(.multiply); box(face, Look.rgb(0xC47A40).withAlphaComponent(0.85 * (1 - e)).cgColor); c.restoreGState() }
            } else if let icon = r.icon { let s = min(56, size.height * 0.5); put(icon, CGRect(x: -s / 2, y: -s / 2, width: s, height: s)) }
            c.setStrokeColor(on ? Look.hot.cgColor : O(0.7)); c.setLineWidth(on ? 2.2 : 1); c.stroke(face)
            // 이름표
            let number = i < 9 ? "⌘\(i + 1)" : "", side = number.isEmpty ? 0 : CGFloat(30), room = max(60, w - 58 - side)
            let wide = min(room, Look.text(r.title, Look.font(12.5), .white).size().width), full = 24 + wide + 8 + side, y = face.maxY + 5
            box(CGRect(x: -full / 2, y: y, width: full, height: 20), on ? Look.rgb(0xB43806).cgColor : Look.rgb(0x1A0902).withAlphaComponent(0.72).cgColor)
            if let icon = r.icon { put(icon, CGRect(x: -full / 2 + 4, y: y + 2.5, width: 15, height: 15)) }
            text(r.title, -full / 2 + 24, y + 14.5, 12.5, on ? Look.ink.cgColor : Look.pale.cgColor, room: room)
            text(number, full / 2 - 6, y + 14, 11, on ? Look.ink.cgColor : Y(0.9), .right)
            c.restoreGState()
            if out < 0.5 { rowRects.append((i, CGRect(x: o.x - size.width / 2, y: o.y - 10 - size.height / 2, width: size.width, height: size.height + 26))) }
        }
    }

    private func spark(_ v: [Double], _ r: CGRect, _ on: Bool) {
        guard v.count > 1 else { return }
        let step = r.width / CGFloat(Usage.length - 1)
        let p = v.enumerated().map { CGPoint(x: r.maxX - CGFloat(v.count - 1 - $0.offset) * step, y: r.maxY - CGFloat(min(max($0.element, 0), 1)) * r.height) }
        if on {
            c.beginPath(); c.addLines(between: [CGPoint(x: p[0].x, y: r.maxY)] + p + [CGPoint(x: r.maxX, y: r.maxY)]); c.closePath()
            c.setFillColor(Look.hot.withAlphaComponent(0.25).cgColor); c.fillPath()
        }
        line(p, 1.2, on ? Look.ink.cgColor : Y(0.9))
    }

    /// 세션 상태: 색, 그림, 글자로 함께 알린다.
    private func mark(_ state: String, _ r: CGRect, _ on: Bool) {
        let (color, name): (NSColor, String) = switch state {
        case "묻는 중": (Look.alarm, "exclamationmark")
        case "끝남": (Look.hot, "checkmark")
        case "작업 중": (Look.orange, "waveform.path.ecg")
        default: (Look.warm, "pause.fill")
        }
        box(r, on ? Look.rgb(0x3A1000).cgColor : color.withAlphaComponent(0.2).cgColor)
        if let i = Look.symbol(name, r.height * 0.45, color, .bold) { put(i, CGRect(x: r.midX - i.size.width / 2, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height)) }
    }
    private func put(_ image: NSImage, _ r: CGRect) { image.draw(in: r, from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil) }

    /// 고르지 않은 앱의 아이콘은 주황 한 색으로 옮긴다.
    private func prints(_ image: NSImage) -> Prints? {
        if let i = inks[ObjectIdentifier(image)] { return i }
        let n = 96
        guard let k = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: k, flipped: false)
        image.draw(in: NSRect(x: 0, y: 0, width: n, height: n))
        NSGraphicsContext.restoreGraphicsState()
        guard let real = k.makeImage() else { return nil }
        let p = k.data!.bindMemory(to: UInt8.self, capacity: n * n * 4)
        for i in stride(from: 0, to: n * n * 4, by: 4) where p[i + 3] > 0 {
            let a = Double(p[i + 3]) / 255, l = pow(min(1, (0.3 * Double(p[i]) + 0.59 * Double(p[i + 1]) + 0.11 * Double(p[i + 2])) / 255 / a), 0.7)
            p[i] = UInt8((165 + 90 * l) * a); p[i + 1] = UInt8((58 + 165 * l) * a); p[i + 2] = UInt8((10 + 130 * l * l) * a)
        }
        guard let ink = k.makeImage() else { return nil }
        let made = Prints(source: image, real: real, ink: ink)
        inks[ObjectIdentifier(image)] = made
        return made
    }

    // MARK: 오른쪽 판들

    private func drawPaper() {
        let r = Self.paper, w = r.width, h = r.height
        if let sel = rowRects.last?.1 { line([CGPoint(x: sel.maxX, y: sel.midY), CGPoint(x: r.minX - 22, y: sel.midY), CGPoint(x: r.minX - 22, y: r.minY + 60), CGPoint(x: r.minX, y: r.minY + 60)], 1.6, Look.hot.cgColor) }
        c.saveGState()
        c.concatenate(CGAffineTransform(a: 0.98, b: 0.035, c: 0, d: 1, tx: r.minX, ty: r.minY))
        for k in [2, 1] as [CGFloat] { c.setStrokeColor(R(0.4 / k)); c.setLineWidth(1); c.stroke(CGRect(x: k * 7, y: -k * 7, width: w, height: h)) }
        box(CGRect(x: 0, y: 0, width: w, height: h), Look.rgb(0x1A0902).withAlphaComponent(0.92).cgColor)
        box(CGRect(x: 0, y: 0, width: w, height: 24), O(0.95))
        let dark = Look.rgb(0x2A0C00).cgColor
        text(mode == .setup ? "안내" : picture == nil ? "내용" : "그림", 10, 17, 13, dark, bold: true)
        if mode != .setup { text(picture.map { "\(Int($0.size.width)) × \(Int($0.size.height))" } ?? "\(preview.split(separator: "\n", omittingEmptySubsequences: false).count)줄 · \(preview.count)자", w - 10, 17, 12, dark, .right, bold: true) }
        c.saveGState()
        let inner = CGRect(x: 12, y: 32, width: w - 24, height: h - 40)
        c.clip(to: inner)
        if let picture, picture.size.width > 0 {
            let k = min(inner.width / picture.size.width, inner.height / picture.size.height, 1), s = CGSize(width: picture.size.width * k, height: picture.size.height * k)
            put(picture, CGRect(x: inner.midX - s.width / 2, y: inner.midY - s.height / 2, width: s.width, height: s.height))
        } else {
            let style = NSMutableParagraphStyle()
            style.lineSpacing = 3
            // 코드의 괄호와 0/O 가 헷갈리지 않게 내용은 고정폭 글꼴로 보인다.
            let t = NSAttributedString(string: String(preview.prefix(5_000)), attributes: [.font: mode == .setup ? Look.font(14) : NSFont.monospacedSystemFont(ofSize: 12.5, weight: .regular), .foregroundColor: Look.rgb(0xFFE9C4), .paragraphStyle: style])
            previewHeight = ceil(t.boundingRect(with: CGSize(width: inner.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin]).height)
            previewTop = min(max(0, previewTop), max(0, previewHeight - inner.height))
            t.draw(with: CGRect(x: inner.minX, y: inner.minY - previewTop, width: inner.width, height: previewHeight + 20), options: [.usesLineFragmentOrigin])
        }
        c.restoreGState()
        if picture == nil, previewHeight > inner.height { box(CGRect(x: w - 5, y: inner.minY + (inner.height - 40) * previewTop / (previewHeight - inner.height), width: 2.5, height: 40), Y(0.9)) }
        c.setStrokeColor(O(0.85)); c.setLineWidth(1.2); c.stroke(CGRect(x: 0, y: 0, width: w, height: h))
        c.restoreGState()
    }
    var paperOverflows: Bool { picture == nil && !preview.isEmpty && previewHeight > Self.paper.height - 40 }
    func overPaper(_ p: CGPoint) -> Bool { (mode == .clips || mode == .setup) && Self.paper.insetBy(dx: -8, dy: -12).contains(p) }

    /// 터미널로 가는 선과 이름표. 화면은 틀 없이 `Beam` 이 휜 유리로 비춘다.
    private func drawTerminal() {
        let r = Self.screen, t = Self.tilt, at = CGPoint(x: r.minX, y: r.midY - t * r.width / 2)
        line([P(243, -0.1), CGPoint(x: at.x - 18, y: at.y), at], 2.5, Look.hot.cgColor)
        c.saveGState()
        c.concatenate(CGAffineTransform(a: 1, b: t, c: 0, d: 1, tx: 0, ty: -t * r.midX))
        let w = min(r.width - 80, Look.text(terminalTitle, Look.font(13), .white).size().width) + 20, tag = CGRect(x: r.minX + 26, y: r.minY - 29, width: w, height: 22)
        box(tag, Look.rgb(0x1A0902).withAlphaComponent(0.7).cgColor)
        box(CGRect(x: tag.minX, y: tag.minY, width: 3, height: tag.height), Look.hot.cgColor)
        text(terminalTitle, tag.minX + 11, tag.maxY - 6.5, 13, Y(1), room: r.width - 80)
        c.restoreGState()
    }

    private func drawNotice(_ symbol: String, _ words: String, _ urgent: Bool) {
        let x: CGFloat = 742, y: CGFloat = 74, whole = min(384, Look.text(words, Look.font(13), .white).size().width + 48)
        let w = max(3, whole * (1 - pow(1 - unfold, 3))), r = CGRect(x: x, y: y, width: w, height: 28)
        line([P(312, -1.18, 190), CGPoint(x: x - 40, y: r.midY), CGPoint(x: x, y: r.midY)], 1, Y(0.8))
        box(r, urgent ? Look.hot.cgColor : Look.rgb(0x4A1800).withAlphaComponent(0.9).cgColor)
        c.setStrokeColor(Y(1)); c.setLineWidth(1); c.stroke(r)
        c.saveGState(); defer { c.restoreGState() }
        c.clip(to: r)
        let color = urgent ? Look.rgb(0x3A1000) : Look.hot
        if let i = Look.symbol(symbol, 13, color, .semibold) { put(i, CGRect(x: x + 11, y: r.midY - i.size.height / 2, width: i.size.width, height: i.size.height)) }
        text(words, x + 36, r.midY + 4.5, 13, color.cgColor, room: whole - 44)
    }

    // MARK: 계기판 (앱 탭의 오른쪽)

    func drawSide(_ context: CGContext) {
        c = context
        guard mode == .apps, let v = vitals.last else { return }
        let w: CGFloat = 284
        c.saveGState()
        defer { c.restoreGState() }
        c.concatenate(CGAffineTransform(a: 0.98, b: 0.035, c: 0, d: 1, tx: 1160, ty: 92))
        var y: CGFloat = 0
        func block(_ h: CGFloat, _ name: String, _ value: String, _ hot: Bool = false, _ body: (CGFloat) -> Void) {
            let r = CGRect(x: 0, y: y, width: w, height: h)
            box(r, Look.rgb(0x1A0902).withAlphaComponent(0.82).cgColor)
            c.setStrokeColor(O(0.45)); c.setLineWidth(1); c.stroke(r)
            box(CGRect(x: 0, y: y, width: 3, height: h), hot ? Look.hot.cgColor : O(0.95))
            text(name, 14, y + 20, 13, Y(1))
            text(value, w - 12, y + 24, 20, hot ? Look.ink.cgColor : Look.hot.cgColor, .right)
            body(y)
            y += h + 8
        }
        func graph(_ key: (Vitals) -> Double, _ r: CGRect, top: Double = 1, down: Bool = false, _ color: CGColor) {
            let step = r.width / CGFloat(Apps.vitalsLength - 1), base = down ? r.minY : r.maxY
            let p = vitals.enumerated().map { CGPoint(x: r.maxX - CGFloat(vitals.count - 1 - $0.offset) * step, y: base + (down ? 1 : -1) * CGFloat(min(max(key($0.element) / top, 0), 1)) * r.height * grow) }
            line([CGPoint(x: r.minX, y: base), CGPoint(x: r.maxX, y: base)], 1, O(0.35))
            guard p.count > 1 else { return }
            c.beginPath(); c.addLines(between: [CGPoint(x: p[0].x, y: base)] + p + [CGPoint(x: r.maxX, y: base)]); c.closePath()
            c.setFillColor(color.copy(alpha: 0.22)!); c.fillPath()
            line(p, 1.4, color)
            box(CGRect(x: p[p.count - 1].x - 2, y: p[p.count - 1].y - 2, width: 4, height: 4), Look.ink.cgColor)
        }

        block(138, "CPU", "\(percent(v.cpu))%", v.cpu > 0.9) { y in
            graph(\.cpu, CGRect(x: 14, y: y + 36, width: w - 28, height: 48), Y(1))
            let n = CGFloat(max(1, v.cores.count)), step = (w - 28) / n
            for (i, k) in v.cores.enumerated() {
                let r = CGRect(x: 14 + CGFloat(i) * step, y: y + 96, width: step - 4, height: 30)
                box(r, O(0.16))
                let h = max(1.5, r.height * CGFloat(k) * grow)
                box(CGRect(x: r.minX, y: r.maxY - h, width: r.width, height: h), k > 0.85 ? Look.hot.cgColor : O(0.95))
            }
        }
        let used = v.app + v.wired + v.packed
        block(92, "메모리", "\(Vitals.gigs(used)) / \(Vitals.gigs(v.memory)) GB", load.pressure >= 2) { y in
            var x: CGFloat = 14
            box(CGRect(x: 14, y: y + 38, width: w - 28, height: 14), O(0.16))
            for (bytes, color) in [(v.app, O(0.95)), (v.wired, R(0.9)), (v.packed, Y(1))] {
                let k = (w - 28) * CGFloat(min(bytes / max(v.memory, 1), 1)) * grow
                box(CGRect(x: x, y: y + 38, width: max(0, k - 1.5), height: 14), color)
                x += k
            }
            x = 14
            for (name, bytes, color) in [("앱", v.app, O(0.95)), ("고정", v.wired, R(1)), ("압축", v.packed, Y(1)), ("스왑", v.swap, O(0.35))] {
                box(CGRect(x: x, y: y + 68, width: 7, height: 7), color)
                x += 11 + text("\(name) \(Vitals.gigs(bytes))", x + 11, y + 76, 11.5, Look.pale.cgColor) + 11
            }
        }
        if let gpu = v.gpu {
            block(74, "GPU", "\(percent(gpu))%", gpu > 0.9) { y in graph({ $0.gpu ?? 0 }, CGRect(x: 14, y: y + 34, width: w - 28, height: 30), Y(1)) }
        }
        block(88, "네트워크", "") { y in
            text("받기 \(Vitals.size(v.netIn))/s", w - 12, y + 20, 13, Look.hot.cgColor, .right)
            text("보내기 \(Vitals.size(v.netOut))/s", w - 12, y + 80, 12, Look.pale.cgColor, .right)
            // 100 KB/s 아래의 잔물결은 크게 부풀리지 않는다.
            let top = max(100_000, vitals.map { max($0.netIn, $0.netOut) }.max() ?? 0)
            graph(\.netIn, CGRect(x: 14, y: y + 28, width: w - 28, height: 20), top: top, Y(1))
            graph(\.netOut, CGRect(x: 14, y: y + 49, width: w - 28, height: 14), top: top, down: true, O(1))
        }
        block(76, "디스크", "\(Vitals.size(v.diskFree)) 남음", v.diskSize > 0 && v.diskFree / v.diskSize < 0.08) { y in
            box(CGRect(x: 14, y: y + 36, width: w - 28, height: 8), O(0.16))
            box(CGRect(x: 14, y: y + 36, width: (w - 28) * CGFloat(1 - v.diskFree / max(v.diskSize, 1)) * grow, height: 8), O(0.95))
            text("읽기 \(Vitals.size(v.diskRead))/s", 14, y + 63, 11.5, Look.pale.cgColor)
            text("쓰기 \(Vitals.size(v.diskWrite))/s", w - 12, y + 63, 11.5, Look.pale.cgColor, .right)
        }
        box(CGRect(x: 0, y: y, width: w, height: 26), O(0.92))
        let dark = Look.rgb(0x2A0C00).cgColor, heat = ["보통", "조금 높음", "높음", "위험"][min(max(v.thermal, 0), 3)]
        text((v.battery.map { "배터리 \($0)%\(v.charging ? " 전원" : "")" } ?? "전원 연결"), 10, y + 18, 12, dark, bold: true)
        text("발열 \(heat)", w / 2 + 16, y + 18, 12, dark, .center, bold: true)
        text("켠 지 \(Vitals.since(v.uptime))", w - 10, y + 18, 12, dark, .right, bold: true)
    }

    // MARK: 휨

    /// 화면의 한 점에 비치는 그림 속 자리. `Beam` 의 셰이더와 같은 식이다.
    static func bent(_ p: CGPoint) -> CGPoint {
        let x = p.x / size.width * 2 - 1, y = p.y / size.height * 2 - 1, k = (1 + Beam.bend * (x * x * 0.8 + y * y * 0.6)) / (1 + Beam.bend * 0.3)
        return CGPoint(x: (x * k + 1) / 2 * size.width, y: (y * k + 1) / 2 * size.height)
    }
    /// 화면의 한 점에 비치는 터미널 속 자리. 셰이더의 `glass` 와 같은 식이다.
    static func tube(_ p: CGPoint, lean: CGPoint) -> CGPoint {
        let b = bent(p), r = screen, x = b.x - lean.x * 0.0016 * size.width, y = b.y - lean.y * 0.0016 * size.height - tilt * (x - r.midX)
        let u = (x - r.minX) / r.width * 2 - 1, v = (y - r.minY) / r.height * 2 - 1
        return CGPoint(x: r.midX + u * (1 + 0.030 * v * v) * r.width / 2, y: r.midY + v * (1 + 0.045 * u * u) * r.height / 2)
    }
    func forget() { if inks.count > 150 { inks = [:] }; lines.removeAllObjects(); rowRects = []; preview = ""; picture = nil }
}
