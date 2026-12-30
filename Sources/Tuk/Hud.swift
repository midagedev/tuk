import AppKit
import TukCore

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
    private var wheel: Wheel?, swipe: Swipe?, pulse = Pulse(), spent = false, reading = false, pull: CGFloat = 0, rolled = -10.0, woken = -10.0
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
        (wheel, swipe, pull, turned) = (nil, nil, 0, 0)
        scene.tabAt = scene.angle(scene.mode)
        (scene.cpu, scene.memory) = (CGFloat(scene.aim.cpu), CGFloat(scene.aim.memory))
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
        // 굴리는 동안 키보드로 다른 줄을 고르면 그쪽이 이긴다.
        if let w = wheel, w.row != i { wheel = nil; spent = true }
        target = CGFloat(i)
        if !animated || Look.still || abs(target - scene.focus) > 30 { if wheel == nil { scene.focus = target; speed = 0 } }
        touch()
        wake()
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
        let turning = wheel != nil || abs(target - scene.focus) > 0.002 || abs(speed) > 0.01
        if let wheel {
            scene.focus = CGFloat(wheel.shown(of: scene.count))
            speed = 0
            listDirty = true
        } else if turning {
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
        let sliding = ease(&scene.tabAt, scene.angle(scene.mode) + pull, 20, 0.004)
        let filling = [ease(&scene.cpu, CGFloat(scene.aim.cpu), 12, 0.015), ease(&scene.memory, CGFloat(scene.aim.memory), 12, 0.015)].contains(true)
        if sliding || filling { dialDirty = true }
        if let n = scene.notice?.text, n == noticed { if scene.unfold < 1 { scene.unfold = still ? 1 : min(1, scene.unfold + dt / 0.22); listDirty = true } }
        else if noticed != scene.notice?.text { noticed = scene.notice?.text; scene.unfold = still || noticed == nil ? 1 : 0; listDirty = true }
        let beat = Int(now * 1.9)
        if beat != blink { blink = beat; scene.caretOn = still || beat % 2 == 0; if !scene.query.isEmpty || scene.core.alarm { dialDirty = true } }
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
        link?.preferredFrameRateRange = still ? .init(minimum: 2, maximum: 4, preferred: 2) : busy ? .init(minimum: 60, maximum: 120, preferred: 120) : now - max(woken, opened) < 3 ? .init(minimum: 12, maximum: 20, preferred: 15) : .init(minimum: 8, maximum: 12, preferred: 10)   // 손을 놓으면 더 천천히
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
        let centre = hypot(p.x - Scene.dial.x, p.y - Scene.dial.y)
        // 굴려서 고른 다음 가운데를 누르면 실행한다.
        if centre < 130, scene.mode != .terminal, scene.count > 0 { return onRow(Int(target)) }
        if scene.overPaper(p) || centre < 250 || (scene.mode == .terminal && Scene.screen.insetBy(dx: -10, dy: -36).contains(p)) { return }
        onOutside()
    }
    // MARK: 쓸기

    /// 트랙패드는 줄을 손가락에 붙여 굴리고, 가로로 쓸면 옆 탭으로 간다. 마우스 바퀴는 한 칸에 한 줄.
    /// 받아서 썼으면 true. 터미널에서는 가로만 쓰고 세로는 셸에 남긴다.
    @discardableResult func scroll(_ e: NSEvent) -> Bool {
        let dx = e.scrollingDeltaX, dy = e.scrollingDeltaY, terminal = scene.mode == .terminal
        if !e.phase.isDisjoint(with: [.mayBegin, .began]) {
            if link != nil { Touch.ready() }
            (swipe, spent, pull) = (Swipe(), false, 0)
            // 쉬던 손이 다시 닿으면 굴러가던 것이 그 자리에서 멎는다.
            if wheel != nil { wheel = nil; wake() }
        }
        if e.phase.isEmpty && e.momentumPhase.isEmpty {
            // 바퀴 마우스. 빨리 굴리면 macOS 가 부풀린 값을 주므로 한 번에 세 줄까지만 넘긴다.
            guard !terminal, dy != 0 else { return terminal ? false : true }
            if reads(e) { scene.previewTop -= dy * (e.hasPreciseScrollingDeltas ? 1 : 12); touch(dial: false); return true }
            if now - rolled > 0.3 { turned = 0 }
            rolled = now
            turned -= e.hasPreciseScrollingDeltas ? dy / Wheel.pitch : dy.sign == .minus ? -min(3, max(1, -dy)) : min(3, max(1, dy))
            let n = Int(turned)
            if n != 0 { turned -= CGFloat(n); onTurn(Int(target) + n) }
            return true
        }
        guard var s = swipe else { return !terminal }   // 다른 데서 시작한 쓸기
        let fingers = e.momentumPhase.isEmpty, down = s.move(dx: dx, dy: dy)
        swipe = s
        defer {
            if e.phase == .ended || e.phase == .cancelled { pull = 0; wheel = nil; wake() }
            if e.momentumPhase == .ended || e.momentumPhase == .cancelled { wheel = nil; swipe = nil; wake() }
        }
        if s.axis == .tab {
            guard fingers, !spent else { return true }
            let next = neighbour(s.across > 0 ? 1 : -1)
            let k = min(abs(s.across) / Swipe.step, 1)
            pull = next.map { (scene.angle($0) - scene.angle(scene.mode)) * k * 0.55 } ?? (s.across > 0 ? -1 : 1) * 0.05 * k
            if k == 1 {
                (spent, pull) = (true, 0)
                feel(strong: true)
                if let next { onTab(next) }
            }
            wake()
            return true
        }
        if terminal { return false }
        guard s.axis == .row, !spent, down != 0 else { return true }
        if fingers ? reads(e) : reading { reading = true; scene.previewTop -= dy; touch(dial: false); return true }
        reading = false
        var w = wheel ?? Wheel(at: scene.focus, row: Int(target))
        let felt = w.turn(down, of: scene.count, coasting: !fingers)
        wheel = w
        if felt == .row { onTurn(w.row) }
        if let felt, fingers { feel(strong: felt == .end) }
        // 관성은 끝에 닿으면 버린다. 뒤늦게 온 나머지가 새로 고른 줄을 밀지 않는다.
        if !fingers, w.isAtEnd(of: scene.count) { wheel = nil; spent = true }
        listDirty = true
        wake()
        return true
    }
    private func feel(strong: Bool) { if pulse.allows(now, strong: strong) { Touch.tap() } }
    /// 옆 탭. 끝에서는 돌아 나가지 않는다. 설정에서는 어느 쪽이든 첫 탭으로.
    private func neighbour(_ step: Int) -> Mode? {
        guard let i = scene.modes.firstIndex(of: scene.mode) else { return scene.modes.first }
        return scene.modes.indices.contains(i + step) ? scene.modes[i + step] : nil
    }
    /// 미리보기 위에 있고, 그 글이 넘칠 때만 글을 굴린다.
    private func reads(_ e: NSEvent) -> Bool { e.window == window && scene.paperOverflows && scene.overPaper(point(e)) }
    /// 쉬던 화면을 바로 빠르게 돌린다. 그러지 않으면 첫 움직임이 한 박자 늦다.
    private func wake() {
        guard link != nil, left == nil else { return }
        woken = now
        if Look.still { tick() } else { link?.preferredFrameRateRange = .init(minimum: 60, maximum: 120, preferred: 120) }
    }
    override func scrollWheel(with event: NSEvent) { scroll(event) }

    override func mouseMoved(with event: NSEvent) {
        Touch.ready()
        let p = convert(event.locationInWindow, from: nil)
        woken = now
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
