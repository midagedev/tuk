import AppKit

/// 장면을 띄우고 움직이는 뷰. 바뀐 것만 다시 그리고, 가만히 있을 때는 느리게 돈다.
@MainActor final class Hud: NSView {
    let scene = Scene()
    private let beam = Beam()
    var onRow: (Int) -> Void = { _ in }, onTab: (Mode) -> Void = { _ in }, onOutside: () -> Void = {}, onTurn: (Int) -> Void = { _ in }
    private var link: CADisplayLink?
    private var dialDirty = true, listDirty = true, sideDirty = true
    private var target: CGFloat = 0, speed: CGFloat = 0, last = 0.0, opened = 0.0, jolted = -10.0, turned: CGFloat = 0
    private var pointer = CGPoint.zero, lean = CGPoint.zero, blink = 0
    private(set) var cost = (ticks: 0, dials: 0, dial: 0.0, lists: 0, list: 0.0)

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        layer = beam?.layer ?? CALayer()
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }

    private var zoom: CGFloat { bounds.width / Scene.size.width }

    func open() {
        opened = CACurrentMediaTime()
        last = opened
        prepare()
        link?.invalidate()
        link = displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
        tick()
    }
    func close() {
        link?.invalidate()
        link = nil
        beam?.close()
        scene.forget()
    }
    private func prepare() {
        guard bounds.width > 0 else { return }
        beam?.open(size: Scene.size, zoom: zoom, scale: window?.backingScaleFactor ?? 2, dialRect: Scene.dialRect, listRect: Scene.listRect, sideRect: Scene.sideRect)
        (dialDirty, listDirty, sideDirty) = (true, true, true)
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if link != nil { prepare() } }

    func touch(dial: Bool = true, list: Bool = true, side: Bool = false) {
        if dial { dialDirty = true }
        if list { listDirty = true }
        if side { sideDirty = true }
        if Look.still, link != nil { tick() }
    }
    /// 고른 줄로 돌린다.
    func focus(_ i: Int, animated: Bool) {
        target = CGFloat(i)
        if !animated || Look.still || abs(target - scene.focus) > 30 { scene.focus = target; speed = 0 }
        touch()
    }
    /// 탭을 바꿀 때 한 번 찢긴다.
    func jolt() { if !Look.still { jolted = CACurrentMediaTime() } }

    /// 이 스레드가 쓴 CPU 시간. 다른 일로 바쁜 컴퓨터에서도 같은 값이 나온다.
    private static var work: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    @objc private func step() { tick() }

    func tick() {
        guard let beam, beam.dial != nil else { return }
        let now = CACurrentMediaTime(), dt = CGFloat(min(now - last, 1 / 30)), still = Look.still
        last = now
        // 바퀴: 살짝 지나쳤다가 멎는 용수철
        let turning = abs(target - scene.focus) > 0.002 || abs(speed) > 0.01
        if turning {
            for _ in 0..<4 { speed += ((target - scene.focus) * 520 - speed * 38) * dt / 4; scene.focus += speed * dt / 4 }
            if abs(target - scene.focus) < 0.002, abs(speed) < 0.05 { scene.focus = target; speed = 0 }
            listDirty = true
        }
        let age = still ? 9 : now - opened, grow = CGFloat(1 - pow(1 - min(age / 0.5, 1), 3))
        if grow != scene.grow { scene.grow = grow; dialDirty = true; sideDirty = true }
        let beat = Int(now * 1.9)
        if beat != blink { blink = beat; scene.caretOn = still || beat % 2 == 0; if !scene.query.isEmpty { dialDirty = true } }
        lean.x += (pointer.x - lean.x) * min(1, dt * 7)
        lean.y += (pointer.y - lean.y) * min(1, dt * 7)

        let fresh = dialDirty || listDirty || sideDirty, t0 = Self.work
        if dialDirty { beam.dial?.draw(scene.drawDial); dialDirty = false; cost.dials += 1; cost.dial += Self.work - t0 }
        let t1 = Self.work
        if sideDirty { beam.side?.draw(scene.drawSide); sideDirty = false }
        if listDirty { beam.list?.draw(scene.drawList); listDirty = false; cost.lists += 1; cost.list += Self.work - t1 }

        beam.uniforms.dial = SIMD2(Float(Scene.dial.x), Float(Scene.dial.y))
        beam.uniforms.lean = still ? .zero : SIMD2(Float(lean.x), Float(lean.y))
        beam.uniforms.time = still ? 0 : Float(now.truncatingRemainder(dividingBy: 1000))
        beam.uniforms.open = Float(1 - pow(1 - min(age / 0.26, 1), 3))
        beam.uniforms.glitch = Float(max(0, 1 - age / 0.28, still ? 0 : 0.8 * (1 - (now - jolted) / 0.22)))
        beam.uniforms.ambient = still ? 0 : 1
        beam.render(fresh: fresh)
        cost.ticks += 1
        // 움직일 때만 화면 속도로, 나머지는 천천히.
        let busy = turning || age < 0.6 || now - jolted < 0.3
        link?.preferredFrameRateRange = still ? .init(minimum: 2, maximum: 4, preferred: 2) : busy ? .init(minimum: 60, maximum: 120, preferred: 120) : .init(minimum: 12, maximum: 20, preferred: 15)
    }

    // MARK: 포인터

    private func point(_ e: NSEvent) -> CGPoint {
        let p = convert(e.locationInWindow, from: nil)
        return Scene.bent(CGPoint(x: p.x / zoom, y: p.y / zoom))
    }
    override func mouseDown(with event: NSEvent) {
        let p = point(event)
        if let t = scene.tabRects.first(where: { $0.1.contains(p) }) { return onTab(t.0) }
        if let r = scene.rowRects.last(where: { $0.1.contains(p) }) { return onRow(r.0) }
        if scene.overPaper(p) || hypot(p.x - Scene.dial.x, p.y - Scene.dial.y) < 250 || (scene.mode == .terminal && Scene.screen.insetBy(dx: -10, dy: -36).contains(p)) { return }
        onOutside()
    }
    override func scrollWheel(with event: NSEvent) {
        let dy = event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 12)
        if scene.overPaper(point(event)) { scene.previewTop -= dy; return touch(dial: false) }
        turned -= dy
        let n = Int(turned / 26)
        if n != 0 { turned -= CGFloat(n) * 26; onTurn(n) }
        if event.phase == .ended || event.momentumPhase == .ended { turned = 0 }
    }
    override func mouseMoved(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        pointer = CGPoint(x: min(max(p.x / bounds.width * 2 - 1, -1), 1), y: min(max(p.y / bounds.height * 2 - 1, -1), 1))
    }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }

    // MARK: 손쉬운 사용

    private final class Spot: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }
    override func isAccessibilityElement() -> Bool { false }
    override func accessibilityChildren() -> [Any]? {
        func spot(_ label: String, _ r: CGRect, _ on: Bool, _ press: @escaping () -> Void) -> Spot {
            let s = Spot()
            s.setAccessibilityParent(self)
            s.setAccessibilityRole(.button)
            s.setAccessibilityLabel(label)
            s.setAccessibilityValue(on ? "선택됨" : "")
            s.setAccessibilityFrameInParentSpace(NSRect(x: r.minX * zoom, y: bounds.height - r.maxY * zoom, width: r.width * zoom, height: r.height * zoom))
            s.press = press
            return s
        }
        let tabs = scene.tabRects.map { t in spot(Scene.tabs.first { $0.0 == t.0 }!.1, t.1, t.0 == scene.mode) { [weak self] in self?.onTab(t.0) } }
        let rows = scene.rowRects.sorted { $0.0 < $1.0 }.map { r in
            let row = scene.row(r.0)
            return spot([row.title, row.note, row.trail].filter { !$0.isEmpty }.joined(separator: ", "), r.1, r.0 == Int(target)) { [weak self] in self?.onRow(r.0) }
        }
        return tabs + rows + subviews
    }
}
