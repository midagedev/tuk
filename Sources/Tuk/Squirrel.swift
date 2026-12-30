import AppKit

/// 창 윗변에 걸터앉은 줄무늬 다람쥐. 그림 파일 없이 선으로 그리고, 부위마다 따로 움직인다.
/// 좌표는 210×200, 아래로 갈수록 y 가 크다. y = seat 가 앉는 선이고 발은 그 아래로 늘어진다.
@MainActor final class Squirrel: NSView {
    enum Mood { case calm, busy, call, sleepy, puzzled, glad, chew }
    enum Prop { case none, note, glasses }

    static let size = NSSize(width: 126, height: 120)
    static let seat: CGFloat = 176 * 0.6

    var mood = Mood.calm { didSet { if mood != oldValue { refresh() } } }
    var prop = Prop.none { didSet { if prop != oldValue { refresh() } } }
    /// 눈길. 가로세로 -1…1, 아래가 +.
    var gaze = CGPoint.zero { didSet { if gaze != oldValue { eyes.needsDisplay = true } } }

    private final class Part: NSView {
        var paint: () -> Void = {}
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) {
            let t = NSAffineTransform()
            t.scale(by: bounds.width / 210)
            t.concat()
            paint()
        }
    }
    private let tail = Part(), torso = Part(), head = Part(), eyes = Part(), arms = Part(), extra = Part()
    private var alive = false

    override var isFlipped: Bool { true }

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        wantsLayer = true
        setAccessibilityElement(false)
        for p in [tail, torso, head, eyes, arms, extra] {
            p.frame = bounds
            p.wantsLayer = true
            addSubview(p)
        }
        tail.paint = { Self.paintTail() }
        torso.paint = { Self.paintTorso() }
        head.paint = { [unowned self] in self.paintHead() }
        eyes.paint = { [unowned self] in self.paintEyes() }
        arms.paint = { [unowned self] in self.paintArms() }
        extra.paint = { [unowned self] in self.paintExtra() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func refresh() {
        [head, eyes, arms, extra].forEach { $0.needsDisplay = true }
        if alive { animate() }
    }

    // MARK: 움직임. 창이 떠 있을 때만 돌고, 화면 서버가 그려 앱은 일하지 않는다.

    func wake() {
        alive = true
        animate()
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        // 폴짝: 아래에서 올라와 살짝 눌렸다 펴진다.
        let hop = CAKeyframeAnimation(keyPath: "transform")
        hop.values = [jump(-26, 0.9, 0.8), jump(9, 0.96, 1.06), jump(0, 1.05, 0.94), jump(0, 1, 1)]
        hop.keyTimes = [0, 0.45, 0.75, 1]
        hop.duration = 0.34
        hop.timingFunctions = [.init(name: .easeOut), .init(name: .easeIn), .init(name: .easeOut)]
        layer?.add(hop, forKey: "hop")
    }

    func rest() {
        alive = false
        for v in [self, tail, torso, head, eyes, arms, extra] as [NSView] { v.layer?.removeAllAnimations() }
    }

    private func animate() {
        let all = [tail, torso, head, eyes, arms, extra]
        all.forEach { $0.layer?.removeAllAnimations() }
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let slow = mood == .sleepy
        sway(tail, [0, 3.5, 0, -2.5, 0], around: CGPoint(x: 120, y: 172), mood == .busy ? 0.7 : slow ? 6 : 3.2)
        let breath = mood == .busy ? 0.55 : slow ? 4.4 : 2.8
        repeating(torso, [pose(), pose(sx: 1.015, sy: 1.025), pose()], breath)
        let headPoses: [CATransform3D]
        switch mood {
        case .sleepy: headPoses = [turn(0), turn(3, y: 3), turn(0)]
        case .puzzled: headPoses = [turn(-7), turn(-9), turn(-7)]
        case .chew: headPoses = [turn(0), turn(0, y: 1.6), turn(0)]
        case .glad: headPoses = [turn(-3), turn(3), turn(-3)]
        default: headPoses = [turn(0), turn(0, y: -1.2), turn(0)]
        }
        let pace = mood == .chew ? 0.24 : mood == .glad ? 0.6 : breath
        repeating(head, headPoses, pace)
        if mood == .calm || mood == .call || mood == .puzzled { blink(headPoses[0]) } else { repeating(eyes, headPoses, pace) }
        if mood == .call || mood == .glad { sway(arms, [0, 5, 0, -4, 0], around: CGPoint(x: 56, y: 140), 0.7) }
        if mood == .sleepy || mood == .busy {
            let float = CAKeyframeAnimation(keyPath: "opacity")
            float.values = [0.25, 1, 0.25]
            loop(extra, float, slow ? 3 : 0.9)
        }
    }

    private func loop(_ part: NSView, _ a: CAKeyframeAnimation, _ seconds: Double) {
        a.duration = seconds
        a.repeatCount = .infinity
        a.calculationMode = .cubic
        part.layer?.add(a, forKey: a.keyPath)
    }
    private func repeating(_ part: NSView, _ poses: [CATransform3D], _ seconds: Double) {
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = poses
        loop(part, a, seconds)
    }
    private func sway(_ part: NSView, _ degrees: [CGFloat], around p: CGPoint, _ seconds: Double) {
        repeating(part, degrees.map { about(p, CATransform3DMakeRotation($0 * .pi / 180, 0, 0, 1)) }, seconds)
    }
    private func blink(_ base: CATransform3D) {
        let shut = CATransform3DConcat(about(CGPoint(x: 84, y: 95), CATransform3DMakeScale(1, 0.08, 1)), base)
        let a = CAKeyframeAnimation(keyPath: "transform")
        a.values = [base, base, shut, base, base, shut, base, base]
        a.keyTimes = [0, 0.52, 0.535, 0.55, 0.585, 0.6, 0.615, 1]
        a.duration = 4.6
        a.repeatCount = .infinity
        eyes.layer?.add(a, forKey: "transform")
    }
    private func pose(sx: CGFloat = 1, sy: CGFloat = 1) -> CATransform3D {
        about(CGPoint(x: 84, y: 176), CATransform3DMakeScale(sx, sy, 1))
    }
    /// 몸 전체. 부위와 달리 뒤집히지 않은 바깥 좌표에서 움직이므로 위가 + 다.
    private func jump(_ up: CGFloat, _ sx: CGFloat, _ sy: CGFloat) -> CATransform3D {
        CATransform3DConcat(about(CGPoint(x: 84, y: bounds.height / scale - 176), CATransform3DMakeScale(sx, sy, 1)), CATransform3DMakeTranslation(0, up * scale, 0))
    }
    private func turn(_ degrees: CGFloat, y: CGFloat = 0) -> CATransform3D {
        CATransform3DConcat(about(CGPoint(x: 84, y: 132), CATransform3DMakeRotation(degrees * .pi / 180, 0, 0, 1)), CATransform3DMakeTranslation(0, y * scale, 0))
    }
    private var scale: CGFloat { bounds.width / 210 }
    /// 그림 좌표의 한 점을 붙잡고 바꾼다. 레이어의 anchorPoint 가 어디든 같은 결과가 나온다.
    private func about(_ p: CGPoint, _ t: CATransform3D) -> CATransform3D {
        let anchor = layer?.anchorPoint ?? .zero
        let x = p.x * scale - bounds.width * anchor.x, y = p.y * scale - bounds.height * anchor.y
        return CATransform3DConcat(CATransform3DConcat(CATransform3DMakeTranslation(-x, -y, 0), t), CATransform3DMakeTranslation(x, y, 0))
    }

    // MARK: 그림

    nonisolated private static func rgb(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    private static let fur = rgb(0xE8954F), deep = rgb(0xC9702F), stripe = rgb(0x8A4A26), cream = rgb(0xFFF1DC)
    nonisolated(unsafe) private static let line = rgb(0x5B3320), ink = rgb(0x33201A), pink = rgb(0xF59C8B)

    /// "M x y L x y C x y x y x y Z" 만 읽는다.
    private static func path(_ d: String) -> NSBezierPath {
        let p = NSBezierPath()
        var n: [CGFloat] = [], op: Character = "M"
        func flush() {
            let q = stride(from: 0, to: n.count - 1, by: 2).map { CGPoint(x: n[$0], y: n[$0 + 1]) }
            switch op {
            case "M": if let a = q.first { p.move(to: a) }
            case "L": q.forEach(p.line)
            case "C": for i in stride(from: 0, to: q.count - 2, by: 3) { p.curve(to: q[i + 2], controlPoint1: q[i], controlPoint2: q[i + 1]) }
            default: p.close()
            }
            n = []
        }
        for t in d.split(separator: " ") {
            if let v = Double(t) { n.append(v) } else { if !(n.isEmpty && p.isEmpty) { flush() }; op = Character(String(t)) }
        }
        flush()
        p.lineCapStyle = .round
        p.lineJoinStyle = .round
        return p
    }
    private static func oval(_ x: CGFloat, _ y: CGFloat, _ rx: CGFloat, _ ry: CGFloat) -> NSBezierPath {
        NSBezierPath(ovalIn: NSRect(x: x - rx, y: y - ry, width: rx * 2, height: ry * 2))
    }
    private static func paint(_ p: NSBezierPath, _ fill: NSColor?, _ stroke: NSColor? = line, _ width: CGFloat = 3.2) {
        if let fill { fill.setFill(); p.fill() }
        if let stroke { stroke.setStroke(); p.lineWidth = width; p.stroke() }
    }
    private static func mirrored(_ p: NSBezierPath) -> NSBezierPath {
        let t = NSAffineTransform()
        t.translateX(by: 168, yBy: 0)
        t.scaleX(by: -1, yBy: 1)
        return t.transform(p)
    }

    private static var tailShape: NSBezierPath { path("M 96 172 C 146 186 194 168 201 122 C 206 90 188 78 190 54 C 192 26 166 6 142 15 C 120 24 119 50 137 57 C 150 63 145 86 140 104 C 134 126 112 140 96 172 Z") }
    private static func paintTail() {
        paint(tailShape, deep)
        paint(path("M 120 164 C 156 164 180 146 183 116 C 185 92 170 78 171 54 C 171 38 158 28 146 33"), nil, stripe, 8)
        paint(path("M 124 153 C 150 150 166 136 168 114 C 169 96 158 82 158 62"), nil, fur, 7)
    }

    private static func paintTorso() {
        paint(path("M 84 104 C 114 104 128 142 124 174 C 120 183 48 183 44 174 C 40 142 54 104 84 104 Z"), fur)
        paint(oval(84, 153, 25, 25), cream, nil)
        for x: CGFloat in [60, 108] {
            paint(oval(x, 181, 16, 11), fur)
            for d: CGFloat in [-5, 2] { paint(path("M \(x + d) 184 L \(x + d) 189"), nil, line, 2.2) }
        }
    }

    private func paintHead() {
        let ear = Self.path("M 36 74 C 22 56 22 33 37 29 C 52 26 64 38 70 54 Z")
        let inner = Self.path("M 40 62 C 32 50 32 39 40 37 C 49 36 55 43 59 52 Z")
        for p in [ear, Self.mirrored(ear)] { Self.paint(p, Self.fur) }
        for p in [inner, Self.mirrored(inner)] { Self.paint(p, Self.pink, nil) }
        // 볼은 무언가 물고 있을 때 더 부푼다.
        let w: CGFloat = prop == .note || mood == .chew ? 7 : 0
        let skull = Self.path("M 84 40 C 118 40 139 62 \(143 + w) 92 C \(148 + w) 124 120 137 84 137 C 48 137 \(20 - w) 124 \(25 - w) 92 C 29 62 50 40 84 40 Z")
        Self.paint(skull, Self.fur, nil)
        NSGraphicsContext.saveGraphicsState()
        skull.addClip()
        Self.paint(Self.path("M 84 100 C 94 80 130 78 150 100 C 156 130 120 142 84 142 C 48 142 12 130 18 100 C 38 78 74 80 84 100 Z"), Self.cream, nil)
        for (x, y) in [(84, 66), (67, 60), (101, 60)] as [(CGFloat, CGFloat)] { Self.paint(Self.path("M \(x) 34 L \(x) \(y)"), nil, Self.stripe, 7) }
        for s: CGFloat in [-1, 1] { Self.paint(Self.oval(84 + s * (43 + w / 2), 113, 11, 7), Self.pink.withAlphaComponent(0.6), nil) }
        NSGraphicsContext.restoreGraphicsState()
        Self.paint(skull, nil)

        Self.paint(Self.path("M 78 101 C 80 98 88 98 90 101 C 91 104 87 108 84 108 C 81 108 77 104 78 101 Z"), Self.ink, nil)
        switch mood {
        case .busy:
            Self.paint(Self.path("M 74 118 C 77 112 81 112 84 116 C 87 120 91 120 94 114"), nil, Self.ink, 3)
        case .call, .glad:
            Self.paint(Self.path("M 73 112 C 80 115 88 115 95 112 C 95 124 90 128 84 128 C 78 128 73 124 73 112 Z"), Self.rgb(0x8E3B36), Self.ink, 2.6)
            Self.paint(Self.path("M 79 114 L 89 114 L 89 119 L 79 119 Z"), .white, nil)
        case .puzzled:
            Self.paint(Self.oval(84, 117, 4, 4.5), Self.rgb(0x8E3B36), Self.ink, 2.4)
        case .chew:
            Self.paint(Self.path("M 78 115 C 81 118 87 118 90 115"), nil, Self.ink, 3)
        default:
            Self.paint(Self.path("M 80 115 L 88 115 L 88 121 L 80 121 Z"), .white, Self.ink, 1.6)
            Self.paint(Self.path("M 73 112 C 75 117 81 117 84 112 C 87 117 93 117 95 112"), nil, Self.ink, 3)
        }
    }

    private func paintEyes() {
        for s: CGFloat in [-1, 1] {
            let x = 84 + s * 28, y: CGFloat = 94
            switch mood {
            case .busy:
                Self.paint(Self.path("M \(x + s * 7) \(y - 7) L \(x - s * 6) \(y) L \(x + s * 7) \(y + 7)"), nil, Self.ink, 4)
            case .sleepy:
                Self.paint(Self.path("M \(x - 9) \(y) C \(x - 5) \(y + 7) \(x + 5) \(y + 7) \(x + 9) \(y)"), nil, Self.ink, 3.6)
            case .glad, .chew:
                Self.paint(Self.path("M \(x - 9) \(y + 3) C \(x - 5) \(y - 7) \(x + 5) \(y - 7) \(x + 9) \(y + 3)"), nil, Self.ink, 4)
            default:
                let gx = x + gaze.x * 2.4, gy = y + gaze.y * 2.2
                Self.paint(Self.oval(gx, gy, 10, 12), Self.ink, nil)
                Self.paint(Self.oval(gx, gy + 6, 6, 3.6), Self.stripe, nil)
                Self.paint(Self.oval(gx + 3, gy - 5, 3.8, 4.2), .white, nil)
                Self.paint(Self.oval(gx - 3.6, gy + 3, 1.7, 1.7), .white, nil)
            }
            if mood == .puzzled { Self.paint(Self.path("M \(x - 7) \(s < 0 ? 75 : 70) L \(x + 7) \(s < 0 ? 73 : 72)"), nil, Self.stripe, 3.6) }
        }
        if prop == .glasses {
            for x: CGFloat in [56, 112] { Self.paint(Self.oval(x, 94, 19, 18), nil, Self.rgb(0x3F6F8F), 3.6) }
            Self.paint(Self.path("M 75 92 C 80 88 88 88 93 92"), nil, Self.rgb(0x3F6F8F), 3.6)
        }
    }

    private func paintArms() {
        let waving = mood == .call || mood == .glad
        func paw(_ x: CGFloat, _ y: CGFloat) { Self.paint(Self.oval(x, y, 10, 8.5), Self.fur) }
        if prop == .note {
            NSGraphicsContext.saveGraphicsState()
            let t = NSAffineTransform()
            t.translateX(by: 84, yBy: 152)
            t.rotate(byDegrees: -5)
            t.concat()
            Self.paint(NSBezierPath(roundedRect: NSRect(x: -20, y: -14, width: 40, height: 30), xRadius: 4, yRadius: 4), .white, Self.line, 2.6)
            for (y, w) in [(-6, 26), (1, 26), (8, 16)] as [(CGFloat, CGFloat)] { Self.paint(Self.path("M -13 \(y) L \(w - 13) \(y)"), nil, Self.rgb(0xD9C2AA), 2.6) }
            NSGraphicsContext.restoreGraphicsState()
        }
        if waving {
            let arm = Self.path("M 54 146 C 34 150 18 140 14 124")
            Self.paint(arm, nil, Self.line, 19)
            Self.paint(arm, nil, Self.fur, 12.6)
            Self.paint(Self.oval(13, 118, 10.5, 10), Self.fur)
            for x: CGFloat in [10, 16] { Self.paint(Self.path("M \(x) 109 L \(x) 114"), nil, Self.line, 2.2) }
        } else { paw(prop == .note ? 62 : 73, prop == .note ? 156 : 148) }
        paw(prop == .note ? 106 : 95, prop == .note ? 156 : 148)
    }

    private func paintExtra() {
        switch mood {
        case .busy:
            for d in ["M 24 50 C 30 58 30 64 24 64 C 18 64 18 58 24 50 Z", "M 10 72 C 15 79 15 84 10 84 C 5 84 5 79 10 72 Z"] { Self.paint(Self.path(d), Self.rgb(0x7CC7EC), Self.rgb(0x3F7FA3), 2) }
        case .sleepy, .puzzled:
            let glyphs: [(String, CGFloat, CGFloat, CGFloat)] = mood == .sleepy ? [("z", 12, 26, 22), ("z", 0, 8, 16)] : [("?", 6, 14, 34)]
            for (s, x, y, size) in glyphs {
                s.draw(at: NSPoint(x: x, y: y), withAttributes: [.font: Look.font(size, .bold), .foregroundColor: Look.accent])
            }
        default: break
        }
    }

    /// 메뉴 막대용 얼굴. 막대 색에 맞춰 macOS 가 칠한다.
    static func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: true) { _ in
            let t = NSAffineTransform()
            t.scale(by: 18 / 192)
            t.translateX(by: -16, yBy: -5)
            t.concat()
            NSColor.black.setFill()
            tailShape.fill()
            // 꼬리와 몸 사이를 한 줄 비워 작아도 갈라져 보이게 한다.
            let ear = path("M 36 74 C 20 52 20 30 37 26 C 54 23 66 38 70 54 Z")
            let body = [ear, mirrored(ear), path("M 84 42 C 118 42 139 62 143 92 C 148 124 120 137 84 137 C 48 137 20 124 25 92 C 29 62 50 42 84 42 Z"),
                        path("M 84 120 C 114 120 128 150 126 188 L 42 188 C 40 150 54 120 84 120 Z")]
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            for p in body { p.lineWidth = 20; p.stroke() }
            NSGraphicsContext.current?.compositingOperation = .sourceOver
            body.forEach { $0.fill() }
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            [oval(58, 94, 11, 13), oval(110, 94, 11, 13)].forEach { $0.fill() }
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tuk"
        return image
    }
}
