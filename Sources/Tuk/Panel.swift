import AppKit
import TukCore

/// `setup` 은 탭이 아니다. 처음 켰을 때와 ⌘, 로 연다.
enum Mode: CaseIterable { case apps, places, clips, windows, terminal, setup }

final class Panel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    var straight: (NSPoint) -> NSPoint? = { _ in nil }   // 휘고 기운 터미널 위의 자리를 편다
    var onAny: () -> Void = {}                           // 무엇이든 눌렸다
    var onScroll: (NSEvent) -> Bool = { _ in false }
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        let event = level(event)
        defer { onAny() }
        // ⌃⇥ 는 셸로 보내기 전에 본다. ⇥ 는 셸이 쓴다.
        if event.type == .keyDown, event.keyCode == 48, event.modifierFlags.contains(.control), onKey(event) { return }
        if event.type == .scrollWheel, onScroll(event) { return }
        super.sendEvent(event)
    }
    func level(_ e: NSEvent) -> NSEvent {
        switch e.type {
        case .leftMouseDown, .leftMouseUp, .leftMouseDragged, .rightMouseDown, .rightMouseUp, .rightMouseDragged, .otherMouseDown, .otherMouseUp, .otherMouseDragged, .mouseMoved:
            guard let p = straight(e.locationInWindow) else { return e }
            return NSEvent.mouseEvent(with: e.type, location: p, modifierFlags: e.modifierFlags, timestamp: e.timestamp, windowNumber: e.windowNumber, context: nil,
                                      eventNumber: e.eventNumber, clickCount: e.type == .mouseMoved ? 0 : e.clickCount, pressure: e.type == .mouseMoved ? 0 : e.pressure) ?? e
        default: return e
        }
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey(event) || super.performKeyEquivalent(with: event) }
}

@MainActor final class PanelController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let apps: Apps
    private let clipboard: Clipboard
    private let places: Places
    private let setup: Setup
    private let windows = Windows()
    private var paneRows: [Pane] = []
    private(set) var mode = Mode.apps
    private var appRows: [AppEntry] = []
    private var placeRows: [Place] = []     // 앱 아래에 이어진다
    private var clipRows: [Clip] = []

    private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let back = NSView()
    private let night = Night()
    private let hud = Hud()
    private let field = NSTextField()         // 보이지 않는다. 입력과 한글 조합만 맡고, 글자는 장면이 그린다
    private let shell = Shell()
    private var selected = 0, picked = 0.0, later: DispatchWorkItem?
    private let commands = Commands()
    /// ⌘K 로 펼친, 고른 것에 할 수 있는 동작. 닫으면 앞의 자리와 찾던 말로 돌아간다.
    private var acting: (rows: [Place], from: Mode, query: String, row: Int, title: String)?
    private var answer: Answer?, busy: String?   // 셈한 답, 터미널에서 돌던 명령
    private var told = false   // 창 미리보기 안내는 한 번만
    private var reaction: (String, Date)?
    private var looking = false, testing = ProcessInfo.processInfo.environment["TUK_SHOT"] != nil
    private var pretended: [NSWindow] = []
    private var made: [Int: Row] = [:]        // 보인 줄만 만든다
    private let icons = NSCache<NSString, NSImage>()

    init(apps: Apps, places: Places, clipboard: Clipboard, setup: Setup) {
        self.apps = apps
        self.setup = setup
        self.places = places
        self.clipboard = clipboard
        super.init()
        build()
        apps.onChange = { [weak self] in if self?.mode == .apps { self?.reloadIfVisible() } }
        apps.onQuit = { [weak self] id in
            guard let self, self.mode == .apps, self.panel.isVisible, let app = self.appRows.first(where: { $0.id == id }) else { return }
            self.reload(keepSelection: true)
            self.react("\(app.name) 종료됨")
        }
        // 고른 자리와 입력은 그대로 두고 숫자만 바꾼다.
        apps.onUsage = { [weak self] in
            guard let self else { return }
            guard self.panel.isVisible else { return }
            self.made = [:]
            self.updateDial()
            self.updateNotice()
            if self.mode == .setup { self.reload(keepSelection: true) }   // 권한은 밖에서 바뀐다
        }
        windows.onPicture = { [weak self] id in
            guard let self, self.mode == .windows, let i = self.paneRows.firstIndex(where: { $0.id == id }) else { return }
            self.made[i] = nil
            self.hud.touch(dial: false)
        }
        commands.clipboard = clipboard
        commands.say = { [weak self] in self?.react($0) }
        commands.onShow = { [weak self] m in
            guard let self else { return }
            // 동작 목록에서 "창 보기" 를 고르면 그 앱의 창만 보인다.
            self.show(m, query: m == .windows ? self.acting?.title ?? "" : "")
        }
        commands.onShell = { [weak self] line in
            guard let self else { return }
            self.show(.terminal)
            // 새로 켠 셸이 준비될 틈을 준다. 받은 글은 셸이 줄 단위로 읽는다.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { self.type(line + "\n") }
        }
        setup.onLeave = { [weak self] in self?.hide() }
        setup.onMode = { [weak self] in self?.toggle($0) }
        setup.onShow = { [weak self] in self?.show($0) }
        setup.onChange = { [weak self] in if self?.mode == .setup { self?.reloadIfVisible() } }
        setup.say = { [weak self] in if self?.panel.isVisible == true { self?.react($0, for: 4) } }
        apps.onVitals = { [weak self] in if let self, self.panel.isVisible { self.updateDial(list: false) } }
        places.onChange = { [weak self] in
            guard let self else { return }
            self.updateNotice()
            guard self.mode == .places || (self.mode == .apps && !self.query.isEmpty) else { return }
            self.reloadIfVisible()
        }
        clipboard.onChange = { [weak self] in if self?.mode == .clips { self?.reloadIfVisible() } }
    }

    var isVisible: Bool { panel.isVisible }

    private func build() {
        panel.level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 3)   // 메뉴 막대까지 덮는 `night`, 그림이 있는 `hud.stage`, 그 위
        hud.stage.level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 2)
        panel.ignoresMouseEvents = false   // 투명한 창이지만 누름은 여기서 받는다
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = false   // 판마다 떠 있는 높이가 달라 그림자를 직접 그린다
        panel.appearance = NSAppearance(named: .darkAqua)
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handleShortcut($0) ?? false }

        panel.contentView = back
        night.onClick = { [weak self] in self?.hide() }
        // 포인터가 어디에 있든 굴릴 수 있다. 터미널에서 세로는 셸이 받는다.
        let scroll: (NSEvent) -> Bool = { [weak self] e in
            guard let self else { return false }
            if !self.hud.scroll(e), let v = self.shell.view { v.scrollWheel(with: e); self.hud.stir() }
            return true
        }
        panel.onScroll = scroll
        night.onScroll = { _ = scroll($0) }
        hud.onOutside = { [weak self] in self?.hide() }
        hud.onTab = { [weak self] in self?.show($0) }
        hud.onRow = { [weak self] in self?.run($0) }
        hud.onTurn = { [weak self] in self?.select($0) }
        hud.scene.row = { [weak self] in self?.row($0) ?? Row() }

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.alphaValue = 0.01
        field.font = Look.font(30)
        field.textColor = .clear
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.setAccessibilityLabel("검색")
        NotificationCenter.default.addObserver(self, selector: #selector(caretMoved), name: NSTextView.didChangeSelectionNotification, object: nil)

        shell.onTitle = { [weak self] in self?.updateShellTitle() }
        shell.onEnd = { [weak self] in
            guard let self, self.mode == .terminal, self.panel.isVisible else { return }
            self.show(.apps)
        }
        back.addSubview(hud)
        [field, shell.box].forEach(hud.addSubview)
        panel.straight = { [weak self] p in
            guard let self, self.mode == .terminal, p.x >= self.shell.box.convert(self.shell.box.bounds, to: nil).minX - 12 else { return nil }
            return self.hud.inTube(p)
        }
        panel.onAny = { [weak self] in if let self, self.mode == .terminal { self.hud.stir() } }
        shell.onStir = { [weak self] in
            guard let self else { return }
            self.hud.stir()
            // 명령이 시작하거나 끝날 때는 늘 무엇이 찍힌다. 멎은 뒤에 한 번만 살핀다.
            guard self.mode == .terminal, self.panel.isVisible || self.testing, !self.looking else { return }
            self.looking = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in guard let self else { return }; self.looking = false; if self.mode == .terminal { self.updateDial(list: false) } }
        }
        hud.paint = { [weak self] in self?.shell.paint($0, $1) }
    }

    // MARK: 열고 닫기

    func toggle(_ m: Mode) {
        if panel.isVisible && mode == m { hide() } else { show(m) }
    }

    func show(_ m: Mode, query: String = "", onScreen: Bool = true) {
        apps.refresh()
        apps.pace(open: true)
        places.refresh()
        let opening = !panel.isVisible, m = m == .places && !places.hasBattle || m == .windows && !Windows.isOn ? .apps : m
        hud.scene.modes = Mode.allCases.filter { $0 != .setup && ($0 != .places || places.hasBattle) && ($0 != .windows || Windows.isOn) }
        if opening { reaction = nil }
        acting = nil
        field.stringValue = query
        if m == .windows { windows.refresh(apps: apps.all) }
        setMode(m)
        if m == .windows, !Windows.canSee, !told { told = true; react("화면 기록 권한이 없어 그림 없이 보입니다", for: 5) }
        if onScreen {
            night.fall(on: screen)
            hud.stage.orderFrontRegardless()
            panel.makeKeyAndOrderFront(nil)
        }
        if opening && onScreen { hud.open() } else if !opening { hud.jolt() }
        if m == .terminal {
            shell.start()
            panel.makeFirstResponder(shell.view)
            return
        }
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
        updateQuery()
    }

    /// 입력과 초점은 바로 돌려준다. 꺼지는 그림만 0.2초 남는다.
    func hide(launch: Bool = false) {
        setup.cancel()
        acting = nil
        hud.leave(launch: launch)
        panel.orderOut(nil)
        night.lift()
        apps.pace(open: false)
        windows.forget()
        paneRows = []
        clipRows = []
        placeRows = []
        made = [:]
    }

    /// TUK_ALONE 에서 창 탭을 볼 때 쓸, 지어낸 창들. 화면 밖의 창은 macOS 가 찍어 주지 않아 배경화면 뒤에 숨긴다.
    func pretend() {
        let made: [(String, String, CGFloat, CGFloat)] = [("Safari", "Swift — Documentation", 1200, 800), ("Notes", "여행 준비", 720, 640), ("Xcode", "Scene.swift", 1400, 860), ("Mail", "받은 편지함", 1100, 700),
                                                          ("Calendar", "12월", 1000, 760), ("Terminal", "zsh", 760, 480), ("Finder", "다운로드", 920, 520), ("Music", "보관함", 980, 620)]
        for (i, m) in made.enumerated() {
            let w = NSWindow(contentRect: NSRect(x: 40, y: 40, width: Int(m.2), height: Int(m.3)), styleMask: .borderless, backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "\(m.0) — \(m.1.replacingOccurrences(of: " — ", with: ": "))"
            w.contentView = Backdrop(kind: i % 3 == 2 || i == 5 ? "dark" : "light")
            w.level = NSWindow.Level(Int(CGWindowLevelForKey(.desktopWindow)) - 1)
            w.ignoresMouseEvents = true
            w.orderBack(nil)
            pretended.append(w)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
    }

    /// 화면 밖에 시험용 바탕을 깔고 그 위에 창을 띄워, 비치는 모습까지 PNG 로 남긴다. (TUK_SHOT)
    /// 자기 창만 뜨므로 화면 녹화 권한이 없어도 된다. 바탕은 TUK_BACK=light|dark|그림 경로.
    func snapshot(to path: String) throws {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return }
        let size = panel.frame.size, link = ProcessInfo.processInfo.environment["TUK_LINK"] != nil
        // TUK_LINK: 화면 모서리에 두 점만 걸쳐, 실제 화면 주기로 저절로 도는지 본다.
        let at = link ? NSScreen.screens.max { $0.frame.maxX < $1.frame.maxX }.map { NSPoint(x: $0.frame.maxX - 2, y: $0.frame.minY + 100) } ?? .zero : NSPoint(x: -9000, y: 200)
        let behind = NSWindow(contentRect: NSRect(origin: at, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        behind.isReleasedWhenClosed = false
        behind.contentView = Backdrop(kind: ProcessInfo.processInfo.environment["TUK_BACK"] ?? "light")
        behind.orderFrontRegardless()
        night.cover(NSRect(origin: at, size: size))
        panel.setFrameOrigin(at)
        hud.stage.setFrame(panel.frame, display: true)
        hud.stage.orderFrontRegardless()
        panel.orderFrontRegardless()
        if let row = ProcessInfo.processInfo.environment["TUK_ROW"].flatMap(Int.init) { select(row) }
        if ProcessInfo.processInfo.environment["TUK_ACT"] != nil { showActions() }
        func save(_ path: String) throws {
            var ids: [UnsafeRawPointer?] = [panel, hud.stage, night, behind].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
            let list = CFArrayCreate(nil, &ids, ids.count, nil)!
            guard let image = unsafeBitCast(f, to: Capture.self)(CGRect.null, list, 0)?.takeRetainedValue() else { return print("창을 뜨지 못함") }
            try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        }
        // TUK_FILM: 정해 둔 시각마다 한 장씩, 여는 데서 닫는 데까지 남긴다. TUK_END=run 이면 줄을 고르며 닫는다.
        if let dir = ProcessInfo.processInfo.environment["TUK_FILM"] {
            let rate = 60.0, launch = ProcessInfo.processInfo.environment["TUK_END"] == "run", other: Mode = mode == .apps ? .clips : .apps
            hud.clock = 1000
            hud.open()
            let acts: [Int: () -> Void] = [54: { self.select(self.selected + 1) }, 64: { self.select(self.selected + 1) }, 84: { self.hud.ping() },
                                           launch ? -1 : 108: { self.show(other, onScreen: false); self.hud.stage.setFrame(self.panel.frame, display: true) },
                                           launch ? 108 : 156: { self.hud.leave(launch: launch); self.panel.alphaValue = 0 }]
            for i in 0..<(launch ? 122 : 170) {
                hud.clock = 1000 + Double(i) / rate
                acts[i]?()
                let end = launch ? 108 : 156
                night.alphaValue = min(1, i < end ? CGFloat(i) / 12 : max(0, 1 - CGFloat(i - end) / 12))
                hud.tick()
                RunLoop.main.run(until: Date().addingTimeInterval(0.02))
                try save(String(format: "%@/%03d.png", dir, i))
            }
            return
        }
        // TUK_PICK=x,y: 그 자리(장면의 점)를 두 번 누른다. 기운 터미널에서 보이는 낱말이 골라지는지 본다.
        if let p = ProcessInfo.processInfo.environment["TUK_PICK"]?.split(separator: ",").compactMap({ Double($0) }), p.count == 2 {
            let z = panel.frame.width / Scene.size.width, spot = NSPoint(x: p[0] * z, y: panel.frame.height - p[1] * z)
            // 창에 보내면 창이 키보드를 가져가므로, 같은 계산을 거쳐 그 자리의 뷰에 바로 준다.
            if let e = NSEvent.mouseEvent(with: .leftMouseDown, location: spot, modifierFlags: [], timestamp: 0, windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 2, pressure: 1).map(panel.level) {
                back.hitTest(e.locationInWindow)?.mouseDown(with: e)
                print("고른 글:", shell.view?.selectedText ?? "없음")
            }
        }
        hud.open()
        defer { if windows.cost.count > 0 { print(String(format: "미리보기 %d장, 한 장 %.0f ms", windows.cost.count, windows.cost.seconds / Double(windows.cost.count) * 1000)) } }
        if let way = ProcessInfo.processInfo.environment["TUK_SWIPE"] { swipe(way) }
        // 화면 밖의 창에는 화면 주기가 오지 않으므로 여기서 돌린다.
        let env = ProcessInfo.processInfo.environment, end = Date().addingTimeInterval(env["TUK_HOLD"].flatMap(Double.init) ?? 0.9)
        let clock = Timer(timeInterval: 1 / (env["TUK_FPS"].flatMap(Double.init) ?? 60), repeats: true) { [hud] _ in MainActor.assumeIsolated { hud.tick() } }
        if !link { RunLoop.main.add(clock, forMode: .common) }
        let used = clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID), began = Date()
        // TUK_TURN: 바퀴를 쉬지 않고 돌려 그리는 시간을 잰다.
        let wheel = env["TUK_TURN"] == nil ? nil : Timer.scheduledTimer(withTimeInterval: 0.12, repeats: true) { [weak self] _ in MainActor.assumeIsolated { if let self { self.select((self.selected + 1) % max(1, self.count)) } } }
        RunLoop.main.run(until: end)
        wheel?.invalidate()
        let k = hud.cost
        print("틱 \(hud.cost.ticks)번")
        if k.tubes > 0 { print(String(format: "터미널 %.1f ms × %d번", k.tube / Double(k.tubes) * 1000, k.tubes)) }
        print(String(format: "그리기: 다이얼 %.1f ms × %d번, 목록 %.1f ms × %d번", k.dial / Double(max(1, k.dials)) * 1000, k.dials, k.list / Double(max(1, k.lists)) * 1000, k.lists),
              String(format: "/ 띄워 둔 동안 CPU %.1f%%", Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - used) / 1e7 / Date().timeIntervalSince(began)))
        try save(path)
    }

    /// TUK_SWIPE=손가락 가로,세로,관성: 트랙패드를 쓴 것과 같은 이벤트를 만들어 직접 준다. 시스템에는 보내지 않는다.
    private func swipe(_ way: String) {
        let v = way.split(separator: ",").compactMap { Double($0) }
        guard v.count == 3 else { return }
        var taps = 0, rows = [selected]
        Touch.instead = { taps += 1 }
        func send(_ dx: Double, _ dy: Double, phase: Int64, momentum: Int64) {
            guard let e = CGEvent(scrollWheelEvent2Source: nil, units: .pixel, wheelCount: 2, wheel1: Int32(dy), wheel2: Int32(dx), wheel3: 0) else { return }
            e.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1)
            e.setIntegerValueField(.scrollWheelEventScrollPhase, value: phase)
            e.setIntegerValueField(.scrollWheelEventMomentumPhase, value: momentum)
            if let n = NSEvent(cgEvent: e) { _ = panel.onScroll(n) }
            hud.tick()
            if rows.last != selected { rows.append(selected) }
            RunLoop.main.run(until: Date().addingTimeInterval(1 / 60))
        }
        send(0, 0, phase: 1, momentum: 0)
        for _ in 0..<20 { send(v[0] / 20, v[1] / 20, phase: 2, momentum: 0) }
        let held = hud.scene.focus, tab = hud.scene.tabAt
        send(0, 0, phase: 4, momentum: 0)
        if v[2] != 0 { for i in 0..<20 { send(0, v[2] / 20, phase: 0, momentum: i == 0 ? 1 : 2) }; send(0, 0, phase: 0, momentum: 3) }
        print("쓸기: 탭 \(Scene.names[mode]!), 줄 \(rows), 울림 \(taps)번, 손을 뗄 때 자리 \(String(format: "%.2f, 탭 표시 %.2f", held, tab))")
    }

    /// 조합 중인 글자를 흉내 내, 목록을 새로 그려도 조합이 끊기지 않는지 본다. (TUK_SHOT)
    var terminalText: String { shell.view?.terminal.text().trimmingCharacters(in: .whitespacesAndNewlines) ?? "없음" }
    func type(_ text: String) { shell.view?.onData?(Data(text.utf8)) }

    func composes(_ steps: [String]) -> Bool {
        if mode == .terminal {
            // 조합이 끝난 글자가 셸까지 한 번만 가는지: 셸이 되돌려 보여 준 것을 센다.
            guard let view = shell.view else { return false }
            let none = NSRange(location: NSNotFound, length: 0)
            for s in steps { view.setMarkedText(s, selectedRange: none, replacementRange: none) }
            view.insertText(steps.last ?? "", replacementRange: none)
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            return view.terminal.text().components(separatedBy: steps.last ?? "?").count == 2
        }
        guard let editor = field.currentEditor() as? NSTextView else { return false }
        for s in steps {
            editor.setMarkedText(s, selectedRange: NSRange(location: 1, length: 0), replacementRange: NSRange(location: NSNotFound, length: 0))
            guard editor.hasMarkedText(), query.hasSuffix(s) else { return false }
        }
        return true
    }

    func windowDidResignKey(_ notification: Notification) { if panel.isVisible { hide() } }

    private func setMode(_ m: Mode) {
        mode = m
        hud.scene.mode = m
        shell.box.isHidden = m != .terminal
        field.isHidden = m == .terminal
        updateShellTitle()
        layout()
        reload()
    }

    private var screen: NSScreen? {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main
    }

    /// 크기는 하나다. 화면이 작으면 통째로 줄인다.
    private func layout() {
        let area = screen?.visibleFrame ?? .zero
        let s = Scene.size, z = min(0.9, area.width / s.width, area.height / s.height)
        let w = (s.width * z).rounded(), h = (s.height * z).rounded()
        let frame = NSRect(x: min(area.midX - w / 2 + 90 * z, max(area.minX, area.maxX - w)).rounded(), y: (area.midY - h / 2 + (area.height - h) * 0.12).rounded(), width: w, height: h)
        if panel.frame.size != frame.size || !panel.isVisible { panel.setFrame(frame, display: false) }
        if panel.frame != hud.stage.frame { hud.stage.setFrame(panel.frame, display: false) }
        hud.frame = back.bounds
        field.frame = NSRect(x: (Scene.dial.x - 90) * z, y: (Scene.dial.y - 28) * z, width: 180 * z, height: 44 * z)
        let t = Scene.screen
        shell.box.frame = NSRect(x: t.minX * z, y: t.minY * z, width: t.width * z, height: t.height * z).integral
    }

    // MARK: 장면에 옮기기

    @objc private func caretMoved(_ n: Notification) {
        guard let e = n.object as? NSTextView, e === field.currentEditor() else { return }
        updateQuery()
    }
    private func updateQuery() {
        let s = hud.scene, e = field.currentEditor() as? NSTextView
        s.query = query
        s.picked = e?.selectedRange() ?? NSRange(location: (query as NSString).length, length: 0)
        s.caret = s.picked.upperBound
        s.marked = e?.markedRange() ?? NSRange(location: NSNotFound, length: 0)
        s.caretOn = true
        hud.touch(list: false)
    }

    /// 고른 것을 가운데에 크게 보인다. 앱이면 안쪽 두 고리도 그 앱의 것이 된다: 코어 하나와 전체 메모리에 대한 몫.
    private func updateCore() {
        let s = hud.scene, all = apps.vitals.last?.memory ?? 0
        var core = Core()
        s.aim = (s.load.cpu, s.load.memory)
        s.gauge = "전체 CPU \(Int((min(max(s.load.cpu, 0), 1) * 100).rounded()))   메모리 \(Int((min(max(s.load.memory, 0), 1) * 100).rounded()))"
        s.answer = mode == .apps && answer != nil ? answer?.shown : nil
        if mode == .terminal {
            let now = shell.state, home = NSHomeDirectory()
            core.face = Look.symbol("terminal", 36, Look.hot, .regular).map(Core.Face.icon) ?? .none
            core.title = now.folder.isEmpty ? "터미널" : now.folder == home ? "~" : (now.folder as NSString).lastPathComponent
            core.note = now.command.map { "\($0) 도는 중" } ?? "명령을 기다림"
            // 돌던 명령이 끝나면 물결이 한 번 번진다.
            if busy != nil, now.command == nil { hud.ping() }
            busy = now.command
        } else if let p = place(selected) {
            core.title = p.title.replacingOccurrences(of: "\n", with: " ")
            core.note = acting != nil || p.state.isEmpty ? p.note : p.state
            if p.app.isEmpty { core.face = Look.symbol(p.symbol, 38, Look.hot, .regular).map(Core.Face.icon) ?? .none }
            else {
                core.face = Places.appURL(p.app).map { .icon(icon($0.path)) } ?? .none
                core.alarm = p.urgent
                if p.app != Places.battle { core.note = p.note }
            }
        } else if let app = selectedApp {
            core.face = .icon(icon(app.url.path))
            core.title = app.name
            if let u = usage(app) {
                core.note = "떠 있음"
                s.aim = ((u.cpu.last ?? 0) / 100, all > 0 ? (u.memory.last ?? 0) / all : 0)
                s.gauge = "CPU \(u.cpuText)   \(u.memoryText)"
            } else if !app.running {
                core.note = "꺼져 있음"
                s.aim = (0, 0)
                s.gauge = "↩ 켜기"
            } else { core.note = "떠 있음" }
        } else if mode == .windows, paneRows.indices.contains(selected) {
            let p = paneRows[selected]
            core.face = p.url.map { .icon(icon($0.path)) } ?? .none
            (core.title, core.note) = (p.title.isEmpty ? p.app : p.title, p.title.isEmpty ? "" : p.app)
        } else if mode == .clips, clipRows.indices.contains(selected) {
            let clip = clipRows[selected], r = row(selected)
            core.note = r.note
            switch clip.kind {
            case .image:
                core.face = (s.picture ?? Look.symbol("photo", 38, Look.hot, .regular)).map(Core.Face.picture) ?? .none
                core.title = clip.preview
            case .files:
                let path = clip.preview.split(separator: "\n").first.map(String.init) ?? ""
                core.face = .icon(icon(path))
                core.title = r.title
            case .text:
                switch Glance(clip.preview) {
                case .color(let v): core.face = .color(Look.rgb(v)); core.title = r.title
                case .link(let host): core.face = Look.symbol("link", 34, Look.hot, .regular).map(Core.Face.icon) ?? .none; core.title = host
                case .words: core.face = .words(String(r.title.prefix(80)))
                }
            }
        } else { core.title = s.empty }
        s.core = core
    }

    /// 떠 있는 앱들이 메모리를 나눠 쓰는 몫을 큰 것부터 여덟까지.
    private func updateDial(list: Bool = true) {
        let s = hud.scene, mine = selectedApp?.pid
        s.load = apps.load
        s.vitals = apps.vitals
        updateCore()
        let all = apps.usage.map { (pid: $0.key, bytes: $0.value.memory.last ?? 0) }.sorted { $0.bytes > $1.bytes }, sum = max(1, all.reduce(0) { $0 + $1.bytes })
        s.shares = all.prefix(8).map { ($0.bytes / sum, $0.pid == mine) }
        hud.touch(list: list, side: !list)
    }

    // MARK: 알림

    /// 방금 한 일을 잠깐 알린다.
    func react(_ words: String, for seconds: Double = 2.2) {
        reaction = (words, Date().addingTimeInterval(seconds))
        updateNotice()
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds + 0.1) { [weak self] in if self?.panel.isVisible == true { self?.updateNotice() } }
    }

    /// 방금 한 일, 답을 기다리는 세션, 바쁜 앱 순서로 하나만 보인다.
    private func updateNotice() {
        let s = hud.scene
        if let r = reaction, r.1 > Date() { s.notice = ("checkmark", r.0, false) }
        else if let p = places.all.first(where: \.urgent) { s.notice = ("exclamationmark.bubble.fill", "\(p.title): 세션이 답을 기다립니다", true) }
        else if let b = apps.busiest() { s.notice = ("gauge.with.dots.needle.67percent", "\(b.name): CPU \(Int(b.cpu))%", false) }
        else { s.notice = nil }
        hud.touch(dial: false)
    }

    // MARK: 내용

    /// 한글을 조합하는 중인 글자까지 포함한 입력.
    private var query: String { field.currentEditor()?.string ?? field.stringValue }

    private func reloadIfVisible() { if panel.isVisible { reload(keepSelection: true) } }

    private func reload(keepSelection: Bool = false) {
        let row = selected
        let id = clipRows.indices.contains(row) ? clipRows[row].id : nil
        let app = appRows.indices.contains(row) ? appRows[row] : nil
        if let a = acting {
            let q = Query(query)
            (appRows, clipRows, paneRows, answer) = ([], [], [], nil)
            placeRows = q.isEmpty ? a.rows : a.rows.filter { $0.terms.contains { $0.score(q) > 0 } }
            made = [:]
            hud.scene.count = count
            hud.scene.empty = "그런 동작 없음"
            select(keepSelection ? row : 0, animated: false)
            updateQuery()
            return updateFooter()
        }
        let place = place(row), pane = paneRows.indices.contains(row) ? paneRows[row].id : nil
        switch mode {
        case .windows:
            (appRows, placeRows) = ([], [])
            paneRows = windows.search(query)
        case .apps:
            let raw = query.trimmingCharacters(in: .whitespaces), only = raw.hasPrefix(">")
            answer = only ? nil : Answer.of(query)
            appRows = answer == nil && !only ? apps.search(query) : []
            placeRows = query.isEmpty ? [] : answer.map { a in
                [Place(id: "answer", app: "", title: a.shown, note: a.note, state: "복사", urgent: false, terms: [], symbol: "equal", open: { [weak self] in self?.clipboard.put(a.copied) })]
            } ?? (only ? commands.search(String(raw.dropFirst()), loose: true) : findPlaces() + commands.search(raw, loose: false))
            // 맞는 앱이나 자리가 있어도 끝에는 늘 웹과 터미널이 있다. 여러 개 맞으면 두지 않는다.
            if !query.isEmpty, answer == nil, !only, appRows.count + placeRows.count < 4 { placeRows += commands.fallback(raw) }
        case .setup:
            appRows = []
            placeRows = setup.rows()
        case .places:
            appRows = []
            placeRows = findPlaces()
        case .terminal:
            appRows = []
            placeRows = []
        case .clips:
            (appRows, placeRows) = ([], [])
            do { clipRows = try clipboard.store.list(matching: query) }
            catch { clipRows = []; NSLog("기록 읽기 실패: %@", error.localizedDescription) }
        }
        made = [:]
        hud.scene.count = count
        hud.scene.empty = !query.isEmpty ? "일치하는 항목 없음" : mode == .clips ? "복사하면 여기에 쌓입니다" : mode == .windows ? "열린 창 없음" : "항목 없음"
        var next = 0
        if keepSelection {
            if mode == .windows { next = paneRows.firstIndex { $0.id == pane } ?? 0 }
            else if mode == .clips { next = clipRows.firstIndex { $0.id == id } ?? 0 }
            else if let place { next = placeRows.firstIndex { $0.id == place.id }.map { $0 + appRows.count } ?? row }
            // 고른 앱이 방금 종료됐으면 자리를 지켜 다음 앱을 고르고, 아니면 그 앱을 따라간다.
            else { next = appRows.firstIndex { $0.id == app?.id && $0.running == app?.running } ?? max(0, row) }
        }
        select(next, animated: keepSelection)
        updateQuery()
        if count == 0 { updateDial() }
        updateFooter()
        updateNotice()
    }

    private var count: Int { acting != nil ? placeRows.count : mode == .clips ? clipRows.count : mode == .windows ? paneRows.count : appRows.count + placeRows.count }

    private func place(_ row: Int) -> Place? {
        let i = row - appRows.count
        return (mode != .clips || acting != nil) && placeRows.indices.contains(i) ? placeRows[i] : nil
    }

    private func findPlaces() -> [Place] {
        let raw = query.trimmingCharacters(in: .whitespaces), q = Query(raw)
        return q.isEmpty ? places.all : places.all.filter { $0.matches(q, raw) }
    }

    private func select(_ row: Int, animated: Bool = true) {
        selected = min(max(row, 0), max(0, count - 1))
        hud.focus(selected, animated: animated && panel.isVisible)
        // 보이는 만큼만 그림을 뜬다. 고른 창에 가까운 것부터.
        if mode == .windows { windows.look(paneRows.enumerated().filter { abs($0.offset - selected) < 12 }.sorted { abs($0.offset - selected) < abs($1.offset - selected) }.map(\.element)) }
        // 빠르게 굴러가는 동안에는 지나치는 기록을 읽지 않는다. 멈칫하면 바로 보인다.
        let now = CACurrentMediaTime(), fast = now - picked < 0.07
        picked = now
        later?.cancel()
        if fast {
            let work = DispatchWorkItem { [weak self] in MainActor.assumeIsolated { if let self, self.panel.isVisible { self.showPreview(); self.updateDial() } } }
            later = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08, execute: work)
        } else { showPreview() }
        updateDial()
        if count > 0, panel.isVisible, NSWorkspace.shared.isVoiceOverEnabled {
            let r = self.row(selected)
            NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: "\(r.title) \(r.note) \(r.trail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    /// ⇥ 로 가는 다음 탭.
    private func next(_ step: Int) -> Mode {
        let all = hud.scene.modes
        guard let at = all.firstIndex(of: mode) else { return .apps }
        return all[(at + step + all.count) % all.count]
    }

    private func updateFooter() {
        let after = Scene.names[next(1)]!
        if acting != nil { return hud.scene.hints = [("↩", "하기"), ("⌘1–9", "번호로"), ("esc", "돌아가기")] }
        switch mode {
        case .setup: hud.scene.hints = [("↩", "고르기"), ("⇥", after), ("esc", "닫기")]
        case .terminal: hud.scene.hints = ([("⌃⇥", "다른 탭"), ("⌘W", "창 닫기(셸은 유지)"), ("exit", "셸 끝내기")])
        case .windows: hud.scene.hints = [("↩", "이 창으로"), ("← →", "고르기"), ("⌘1–9", "번호로 가기"), ("⇥", after)]
        case .apps: hud.scene.hints = ([("↩", "열기"), ("⌘1–9", "바로 전환"), ("⌘K", "동작")] + (Windows.isOn ? [("→", "창 보기")] : []) + [("⌘Q", "종료"), ("⇥", after), ("⌘T", "터미널"), ("⌘,", "설정")])
        case .places: hud.scene.hints = ([("↩", "바로 가기"), ("⌘1–9", "번호로 가기"), ("⇥", after)])
        case .clips where Clipboard.canPaste: hud.scene.hints = ([("↩", "붙여넣기"), ("⌘K", "동작"), ("⌥↩", "복사만"), ("⌘⌫", "삭제"), ("⇥", after)])
        case .clips: hud.scene.hints = ([("↩", "복사"), ("⌘K", "동작"), ("⌘⌫", "삭제"), ("⌘,", "설정"), ("⇥", after)])
        }
    }

    private func showPreview() {
        let s = hud.scene
        s.previewTop = 0
        s.preview = ""
        s.picture = nil
        if mode == .setup { s.preview = place(selected)?.help ?? "" }
        guard acting == nil, mode == .clips, clipRows.indices.contains(selected) else { return }
        let clip = clipRows[selected], content = try? clipboard.store.content(clip.id)
        if clip.kind == .image { s.picture = content?.data.flatMap(NSImage.init(data:)) } else { s.preview = content?.text ?? "" }
    }

    private func row(_ i: Int) -> Row {
        if let r = made[i] { return r }
        var r = Row()
        if let p = place(i) {
            r.title = p.title.replacingOccurrences(of: "\n", with: " ")
            r.note = p.note.replacingOccurrences(of: "\n", with: " ")
            if p.app.isEmpty { r.icon = Look.symbol(p.symbol, 20, Look.warm); r.trail = p.state }
            else if p.app == Places.battle { r.state = p.state; r.trail = p.state }
            else { r.icon = Places.appURL(p.app).map { icon($0.path) }; r.trail = "탭" }
        } else if mode == .windows {
            guard paneRows.indices.contains(i) else { return r }
            let p = paneRows[i]
            r.title = p.title.isEmpty ? p.app : p.title
            r.note = p.app
            r.icon = p.url.map { icon($0.path) }
            r.picture = windows.pictures[p.id]
            r.shape = p.size
        } else if mode != .clips {
            guard appRows.indices.contains(i) else { return r }
            let app = appRows[i]
            r.title = app.name
            r.awake = app.running
            r.usage = usage(app)
            r.icon = icon(app.url.path)
            if !app.running { r.trail = "꺼져 있음" }
        } else {
            guard clipRows.indices.contains(i) else { return r }
            let clip = clipRows[i]
            r.title = Self.title(clip)
            let from = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.app)
            r.note = [from.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "", Self.ago(clip.date)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            r.icon = from.map { icon($0.path) } ?? Look.symbol("doc.on.clipboard", 20, Look.warm)
        }
        made[i] = r
        return r
    }

    private func usage(_ app: AppEntry) -> Usage? { app.pid.flatMap { apps.usage[$0] }.flatMap { $0.cpu.isEmpty ? nil : $0 } }

    private static func title(_ clip: Clip) -> String {
        if clip.kind == .files {
            let names = clip.preview.split(separator: "\n").map { ($0 as NSString).lastPathComponent }
            return names.count > 1 ? "\(names[0]) 외 \(names.count - 1)개" : names.first ?? ""
        }
        return clip.preview.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    private static func ago(_ date: Date) -> String {
        let s = Int(Date().timeIntervalSince(date))
        switch s {
        case ..<60: return "방금"
        case ..<3600: return "\(s / 60)분 전"
        case ..<86400: return "\(s / 3600)시간 전"
        default: return "\(s / 86400)일 전"
        }
    }

    private func icon(_ path: String) -> NSImage {
        if let i = icons.object(forKey: path as NSString) { return i }
        let i = NSWorkspace.shared.icon(forFile: path)
        i.size = NSSize(width: 32, height: 32)
        icons.setObject(i, forKey: path as NSString)
        return i
    }

    // MARK: 키보드

    func controlTextDidChange(_ obj: Notification) { hud.ping(); reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): select(selected + (mode == .windows ? hud.scene.columns : 1))
        case #selector(NSResponder.moveUp(_:)): select(selected - (mode == .windows ? hud.scene.columns : 1))
        // 옮길 글자가 없을 때만 화살표를 가져온다.
        case #selector(NSResponder.moveRight(_:)) where mode == .windows && query.isEmpty: select(selected + 1)
        case #selector(NSResponder.moveLeft(_:)) where mode == .windows && query.isEmpty: select(selected - 1)
        case #selector(NSResponder.moveRight(_:)) where mode == .apps && Windows.isOn && textView.selectedRange().location == (query as NSString).length && selectedApp?.running == true: show(.windows, query: selectedApp?.name ?? "")
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): select(selected + 8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): select(selected - 8)
        case #selector(NSResponder.insertNewline(_:)): run(selected)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): run(selected, pasting: false)
        case #selector(NSResponder.insertBacktab(_:)): show(next(-1))
        case #selector(NSResponder.insertTab(_:)): show(next(1))
        case #selector(NSResponder.cancelOperation(_:)): if acting != nil { leaveActions() } else { hide() }
        case #selector(NSResponder.deleteBackward(_:)) where acting != nil && query.isEmpty: leaveActions()
        default: return false
        }
        return true
    }

    /// 한글 입력 상태에서도 같도록 글자 대신 키 번호로 본다.
    private func updateShellTitle() { hud.scene.terminalTitle = shell.title.isEmpty ? "터미널" : shell.title; hud.touch(dial: false) }

    private func handleShortcut(_ e: NSEvent) -> Bool {
        if e.keyCode == 48, e.modifierFlags.contains(.control) {
            show(next(e.modifierFlags.contains(.shift) ? -1 : 1))
            return true
        }
        guard e.modifierFlags.intersection([.command, .option, .control]) == .command else { return false }
        if mode == .terminal {
            switch e.keyCode {
            case 0: shell.view?.selectAll(nil)
            case 8: shell.view?.copy(nil)
            case 9: shell.view?.paste(nil)
            case 13: hide()
            default: break
            }
            return true   // ⌘Q 같은 것이 다른 앱을 건드리지 않게 여기서 멈춘다
        }
        let digits: [UInt16] = [18, 19, 20, 21, 23, 22, 26, 28, 25]
        if let n = digits.firstIndex(of: e.keyCode) {
            if n < count { run(n) }
            return true
        }
        let editor = field.currentEditor()
        switch e.keyCode {
        case 0: editor?.selectAll(nil)
        case 6: editor?.undoManager?.undo()
        case 7: editor?.cut(nil)
        case 8: editor?.copy(nil)
        case 9: editor?.paste(nil)
        case 13: hide()                                   // ⌘W
        case 40: if acting != nil { leaveActions() } else { showActions() }   // ⌘K
        case 17: show(.terminal)                          // ⌘T
        case 12 where mode == .apps: if acting != nil { leaveActions() }; quitSelected()       // ⌘Q
        case 43: show(.setup)                             // ⌘,
        case 51 where mode == .clips && acting == nil: deleteSelected()    // ⌘⌫
        default: return false
        }
        return true
    }

    private var selectedApp: AppEntry? {
        appRows.indices.contains(selected) ? appRows[selected] : nil
    }

    /// 고른 것에 할 수 있는 동작을 펼친다.
    private func showActions() {
        let row = selected, from = mode, before = query
        var rows: [Place] = [], title = ""
        if mode == .apps, let app = selectedApp {
            title = app.name
            rows = commands.actions(app: app, windows: Windows.isOn, quit: { [weak self] in self?.leaveActions(); self?.quitSelected() }, open: { [weak self] in self?.apps.open(app, query: before) })
        } else if mode == .clips, clipRows.indices.contains(row) {
            let clip = clipRows[row], full = (try? clipboard.store.content(clip.id))?.text ?? clip.preview
            title = Self.title(clip)
            rows = commands.actions(clip: clip, text: full, paste: Clipboard.canPaste, copy: { [weak self] in self?.use(clip, pasting: $0) }, delete: { [weak self] in self?.leaveActions(); self?.deleteSelected() })
        } else { return react("이 줄에는 고를 동작이 없습니다") }
        acting = (rows, from, before, row, title)
        field.stringValue = ""
        field.currentEditor()?.string = ""
        hud.jolt()
        reload()
    }
    private func leaveActions() {
        guard let a = acting else { return }
        acting = nil
        field.stringValue = a.query
        field.currentEditor()?.string = a.query
        field.currentEditor()?.selectedRange = NSRange(location: (a.query as NSString).length, length: 0)
        hud.jolt()
        reload()
        select(a.row, animated: false)
    }
    /// 기록을 올리고, 붙여넣기면 원래 앱의 입력 칸으로 돌아간 다음에 붙인다. 창은 이미 닫혔거나 여기서 닫는다.
    private func use(_ clip: Clip, pasting: Bool) {
        guard clipboard.copy(clip) else { NSSound.beep(); return }
        if panel.isVisible { hide(launch: true) }
        if pasting && Clipboard.canPaste { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Clipboard.paste() } }
    }

    private func quitSelected() {
        guard let app = selectedApp else { return }
        guard apps.quit(app) else { react("\(app.name): 종료할 수 없습니다"); return }
        react("\(app.name) 종료 중… 남아 있으면 ↩ 로 확인하세요")
    }

    private func deleteSelected() {
        let row = selected
        guard clipRows.indices.contains(row) else { return }
        do { try clipboard.store.delete(clipRows[row].id) } catch { NSLog("삭제 실패: %@", error.localizedDescription) }
        reload()
        select(row)
        react("기록 하나를 지웠습니다")
    }

    private func run(_ row: Int, pasting: Bool = true) {
        if let p = place(row), p.stays {
            p.open()
        } else if acting != nil {
            guard let p = place(row) else { return }
            hide(launch: true)
            p.open()
        } else if mode == .setup {
            if row != selected { select(row) }
            place(row)?.open()
        } else if mode == .windows {
            guard paneRows.indices.contains(row) else { return }
            let p = paneRows[row]
            hide(launch: true)
            Windows.open(p)
        } else if let p = place(row) {
            hide(launch: true)
            p.open()
        } else if mode != .clips {
            guard appRows.indices.contains(row) else { return }
            let app = appRows[row], q = query
            hide(launch: true)
            apps.open(app, query: q)
        } else {
            guard clipRows.indices.contains(row) else { return }
            use(clipRows[row], pasting: pasting)
        }
    }
}

/// 화면 전체를 흐리고 어둡게 덮는 창. macOS 26 전에는 어둡게만 한다. 어두운 곳을 누르면 닫는다.
private final class Night: NSPanel {
    var onClick: () -> Void = {}, onScroll: (NSEvent) -> Void = { _ in }
    private var turn = 0
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 1)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        appearance = NSAppearance(named: .darkAqua)
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        let base = NSView()
        contentView = base
        if #available(macOS 26, *) {
            let glass = NSGlassEffectView(frame: base.bounds.insetBy(dx: -40, dy: -40))   // 유리의 굽은 테두리는 화면 밖에 둔다
            glass.style = .clear
            glass.cornerRadius = 0
            glass.autoresizingMask = [.width, .height]
            base.addSubview(glass)
        }
        let shade = NSView(frame: base.bounds)
        shade.autoresizingMask = [.width, .height]
        shade.wantsLayer = true
        shade.layer?.backgroundColor = Look.rgb(0x070301).withAlphaComponent(0.30).cgColor
        base.addSubview(shade)
    }
    override var canBecomeKey: Bool { false }
    override func sendEvent(_ event: NSEvent) { if event.type == .leftMouseDown || event.type == .rightMouseDown { onClick() } else if event.type == .scrollWheel { onScroll(event) } else { super.sendEvent(event) } }

    func cover(_ r: NSRect) { setFrame(r, display: true); alphaValue = 1; orderFrontRegardless() }
    func fall(on screen: NSScreen?) {
        guard let screen else { return }
        turn += 1
        if !isVisible { alphaValue = 0 }
        if frame != screen.frame { setFrame(screen.frame, display: true) }
        ignoresMouseEvents = false
        orderFrontRegardless()
        fade(to: 1, 0.2)
    }
    func lift() {
        turn += 1
        let mine = turn
        ignoresMouseEvents = true   // 걷히는 동안에도 아래 앱을 누를 수 있다
        fade(to: 0, 0.2) { [weak self] in if let self, self.turn == mine { self.orderOut(nil) } }
    }
    private func fade(to a: CGFloat, _ seconds: Double, then: @escaping () -> Void = {}) {
        NSAnimationContext.runAnimationGroup({ $0.duration = Look.still ? 0 : seconds; animator().alphaValue = a }, completionHandler: then)
    }
}

/// 시험용 바탕: 글자가 가장 읽기 어려운 밝은 문서, 어두운 편집기, 또는 그림.
private final class Backdrop: NSView {
    private let kind: String
    init(kind: String) { self.kind = kind; super.init(frame: .zero) }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        if let i = NSImage(contentsOfFile: kind) { return i.draw(in: bounds) }
        let dark = kind == "dark"
        (dark ? Look.rgb(0x15171C) : .white).setFill()
        bounds.fill()
        for (i, y) in stride(from: 10, to: bounds.height, by: 22).enumerated() {
            let c: NSColor = [.systemBlue, .systemPink, .systemGreen, dark ? .lightGray : .black][i % 4]
            Look.text(String(repeating: "The quick brown fox 다람쥐 헌 쳇바퀴 ", count: 5), Look.font(14, bold: i % 5 == 0), c).draw(at: NSPoint(x: CGFloat(i % 3) * 40, y: y))
        }
        Look.rgb(0x2F6BFF).setFill()
        NSRect(x: bounds.width * 0.6, y: bounds.height * 0.3, width: 240, height: 200).fill()
    }
}
