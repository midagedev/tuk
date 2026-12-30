import AppKit

/// 장면을 띄우고 움직이는 뷰. 바뀐 것만 다시 그리고, 가만히 있을 때는 느리게 돈다.
/// 그림은 `stage` 창에 있고 이 뷰는 입력만 받는다. 닫을 때 입력 창은 바로 사라지고 그림만 잠깐 남아 꺼진다.
@MainActor final class Hud: NSView {
    let scene = Scene()
    private let beam = Beam()
    var onRow: (Int) -> Void = { _ in }, onTab: (Mode) -> Void = { _ in }, onOutside: () -> Void = {}, onTurn: (Int) -> Void = { _ in }
    /// 그림이 비치는 창. 누름은 통과하고 키를 받지 않는다.
    let stage = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let canvas = NSView()
    private var link: CADisplayLink?
    /// 터미널을 그리는 일. 터미널 탭에서만 부른다.
    var paint: (CGContext, CGRect) -> Void = { _, _ in }
    private var swapped = -10.0, pinged = -10.0, stirred = -10.0, painted = -10.0, settle = 0, left: Double?, launching = false
    /// 시험할 때 정해 둔 시각. (TUK_FILM)
    var clock: Double?
    private var now: Double { clock ?? CACurrentMediaTime() }
    private var dialDirty = true, listDirty = true, sideDirty = true
    private var target: CGFloat = 0, speed: CGFloat = 0, last = 0.0, opened = 0.0, jolted = -10.0, turned: CGFloat = 0
    private var pointer = CGPoint.zero, lean = CGPoint.zero, blink = 0
    private var noticed: String?
    private(set) var cost = (ticks: 0, dials: 0, dial: 0.0, lists: 0, list: 0.0, tubes: 0, tube: 0.0)

    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        canvas.layer = beam?.layer ?? CALayer()
        canvas.wantsLayer = true
        stage.contentView = canvas
        stage.isOpaque = false
        stage.backgroundColor = .clear
        stage.hasShadow = false
        stage.hidesOnDeactivate = false
        stage.isReleasedWhenClosed = false
        stage.ignoresMouseEvents = true
        stage.animationBehavior = .none
        stage.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        stage.setAccessibilityElement(false)
    }
    required init?(coder: NSCoder) { fatalError() }

    private var zoom: CGFloat { bounds.width / Scene.size.width }

    func open() {
        (left, launching, swapped, pinged) = (nil, false, -10, -10)
        scene.tabAt = scene.angle(scene.mode)
        (scene.cpu, scene.memory) = (CGFloat(scene.load.cpu), CGFloat(scene.load.memory))
        prepare()
        opened = now
        last = opened
        link?.invalidate()
        link = canvas.displayLink(target: self, selector: #selector(step))
        link?.add(to: .main, forMode: .common)
        tick()
    }
    /// 꺼지는 장면. launch 면 고른 줄이 빛을 끌고 나가고, 아니면 브라운관처럼 접힌다.
    func leave(launch: Bool) {
        guard link != nil, left == nil, !Look.still else { return close() }
        (left, launching) = (now, launch)
        link?.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120)
    }
    func close() {
        stage.orderOut(nil)
        left = nil
        link?.invalidate()
        link = nil
        beam?.close()
        scene.forget()
    }
    private func prepare() {
        guard bounds.width > 0 else { return }
        beam?.open(size: Scene.size, zoom: zoom, scale: stage.screen?.backingScaleFactor ?? window?.backingScaleFactor ?? 2, dialRect: Scene.dialRect, listRect: Scene.listRect, sideRect: Scene.sideRect, tubeRect: Scene.screen)
        (dialDirty, listDirty, sideDirty) = (true, true, true)
        stir()
    }
    override func viewDidChangeBackingProperties() { super.viewDidChangeBackingProperties(); if link != nil, left == nil { prepare() } }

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
    func jolt() { if !Look.still { jolted = now; swapped = now } }
    /// 터미널이 바뀐다. yeoul 은 받은 것을 조금 뒤에 모아서 보여 주므로 잠깐 이어서 옮긴다.
    func stir() { stirred = now }
    /// 글자를 칠 때마다 가운데에서 잔물결이 한 번 번진다.
    func ping() { if !Look.still { pinged = now } }

    /// 이 스레드가 쓴 CPU 시간. 다른 일로 바쁜 컴퓨터에서도 같은 값이 나온다.
    private static var work: Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    @objc private func step() { tick() }

    func tick() {
        guard let beam, beam.dial != nil else { return }
        let now = now, dt = CGFloat(min(max(now - last, 0), 1 / 30)), still = Look.still
        last = now
        if let left {
            // 꺼지는 동안에는 그려 둔 것만 비춘다. 내용은 이미 비워졌다.
            let k = (now - left) / 0.2
            if k >= 1 { return close() }
            beam.uniforms.leave = Float(k)
            beam.uniforms.launch = launching ? 1 : 0
            beam.uniforms.enter = Float(min(now - opened, 9))
            beam.uniforms.time = Float(now.truncatingRemainder(dividingBy: 1000))
            beam.uniforms.glitch = Float(0.22 * (1 - k))
            beam.render(fresh: true)
            return
        }
        // 바퀴: 살짝 지나쳤다가 멎는 용수철
        let turning = abs(target - scene.focus) > 0.002 || abs(speed) > 0.01
        if turning {
            for _ in 0..<4 { speed += ((target - scene.focus) * 520 - speed * 38) * dt / 4; scene.focus += speed * dt / 4 }
            if abs(target - scene.focus) < 0.002, abs(speed) < 0.05 { scene.focus = target; speed = 0 }
            listDirty = true
        }
        let age = still ? 9 : now - opened, grow = CGFloat(1 - pow(1 - min(age / 0.5, 1), 3))
        if grow != scene.grow { scene.grow = grow; dialDirty = true; sideDirty = true }
        // 탭 표시는 고리를 따라 미끄러지고, 고리의 눈금은 새 값으로 서서히 간다.
        func ease(_ v: inout CGFloat, _ to: CGFloat, _ rate: CGFloat, _ near: CGFloat) -> Bool {
            guard v != to else { return false }
            v = still || abs(to - v) < near ? to : v + (to - v) * min(1, dt * rate)
            return true
        }
        let sliding = ease(&scene.tabAt, scene.angle(scene.mode), 20, 0.004)
        let filling = [ease(&scene.cpu, CGFloat(scene.load.cpu), 7, 0.004), ease(&scene.memory, CGFloat(scene.load.memory), 7, 0.004)].contains(true)
        if sliding || filling { dialDirty = true }
        if let n = scene.notice?.text, n == noticed { if scene.unfold < 1 { scene.unfold = still ? 1 : min(1, scene.unfold + dt / 0.22); listDirty = true } }
        else { noticed = scene.notice?.text; scene.unfold = still || noticed == nil ? 1 : 0; listDirty = true }
        let beat = Int(now * 1.9)
        if beat != blink { blink = beat; scene.caretOn = still || beat % 2 == 0; if !scene.query.isEmpty { dialDirty = true } }
        lean.x += (pointer.x - lean.x) * min(1, dt * 7)
        lean.y += (pointer.y - lean.y) * min(1, dt * 7)

        let fresh = dialDirty || listDirty || sideDirty, t0 = Self.work
        if dialDirty { beam.dial?.draw(scene.drawDial); dialDirty = false; cost.dials += 1; cost.dial += Self.work - t0 }
        let t1 = Self.work
        if sideDirty { beam.side?.draw(scene.drawSide); sideDirty = false }
        if listDirty { beam.list?.draw(scene.drawList); listDirty = false; cost.lists += 1; cost.list += Self.work - t1 }

        let live = scene.mode == .terminal, fast = live && now - stirred < 0.1
        if fast { settle = 3 }
        // 바쁜 컴퓨터에서 마지막 것을 놓치지 않게 멎은 뒤에도 몇 번, 그 뒤로는 1초에 한 번 옮긴다.
        let moving = live && (settle > 0 || now - painted > 1)
        if moving { settle = max(0, settle - 1); painted = now }
        if moving { let t = Self.work; beam.tube?.draw { paint($0, Scene.screen) }; cost.tubes += 1; cost.tube += Self.work - t }
        let r0 = Scene.screen
        beam.uniforms.tube = live ? SIMD4(Float(r0.minX), Float(r0.minY), Float(r0.width), Float(r0.height)) : .zero
        beam.uniforms.dial = SIMD2(Float(Scene.dial.x), Float(Scene.dial.y))
        beam.uniforms.lean = still ? .zero : SIMD2(Float(lean.x), Float(lean.y))
        beam.uniforms.time = still ? 0 : Float(now.truncatingRemainder(dividingBy: 1000))
        beam.uniforms.open = Float(1 - pow(1 - min(age / 0.26, 1), 3))
        beam.uniforms.glitch = Float(max(0, 0.8 * (1 - age / 0.2), still ? 0 : 0.45 * (1 - (now - jolted) / 0.16)))
        beam.uniforms.ambient = still ? 0 : 1
        let swap = still ? 9 : now - swapped, ping = still ? 9 : now - pinged
        beam.uniforms.enter = Float(min(age, 9))
        beam.uniforms.swap = Float(min(swap, 9))
        beam.uniforms.ping = Float(min(ping, 9))
        beam.uniforms.leave = 0
        let r = scene.mode == .terminal ? nil : scene.rowRects.last?.1
        beam.uniforms.chosen = r.map { SIMD4(Float($0.minX), Float($0.minY), Float($0.width), Float($0.height)) } ?? SIMD4(0, 390, 0, 0)
        beam.render(fresh: fresh || moving || age < 0.6 || swap < 0.5)
        cost.ticks += 1
        // 움직일 때만 화면 속도로, 나머지는 천천히.
        let busy = turning || moving || sliding || age < 0.6 || swap < 0.5 || ping < 0.35 || scene.unfold < 1
        link?.preferredFrameRateRange = still ? .init(minimum: 2, maximum: 4, preferred: 2) : busy ? .init(minimum: 60, maximum: 120, preferred: 120) : .init(minimum: 12, maximum: 20, preferred: 15)
    }

    // MARK: 포인터

    /// 창 안의 보이는 자리 → 보이지 않는 진짜 터미널에서의 자리.
    func inTube(_ at: NSPoint) -> NSPoint {
        let p = convert(at, from: nil), q = Scene.tube(CGPoint(x: p.x / zoom, y: p.y / zoom), lean: Look.still ? .zero : lean)
        return convert(CGPoint(x: q.x * zoom, y: q.y * zoom), to: nil)
    }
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
        let tabs = scene.tabRects.map { t in spot(Scene.names[t.0]!, t.1, t.0 == scene.mode) { [weak self] in self?.onTab(t.0) } }
        let rows = scene.rowRects.sorted { $0.0 < $1.0 }.map { r in
            let row = scene.row(r.0)
            return spot([row.title, row.note, row.trail].filter { !$0.isEmpty }.joined(separator: ", "), r.1, r.0 == Int(target)) { [weak self] in self?.onRow(r.0) }
        }
        return tabs + rows + subviews
    }
}
