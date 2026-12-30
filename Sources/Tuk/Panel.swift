import AppKit
import TukCore

enum Mode: CaseIterable {
    case apps, places, clips, terminal
    func next(_ step: Int) -> Mode {
        let all = Mode.allCases
        return all[(all.firstIndex(of: self)! + step + all.count) % all.count]
    }
}

final class Panel: NSPanel {
    var onKey: (NSEvent) -> Bool = { _ in false }
    override var canBecomeKey: Bool { true }
    override func sendEvent(_ event: NSEvent) {
        // ⌃⇥ 는 셸로 보내기 전에 본다. ⇥ 는 셸이 쓴다.
        if event.type == .keyDown, event.keyCode == 48, event.modifierFlags.contains(.control), onKey(event) { return }
        super.sendEvent(event)
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool { onKey(event) || super.performKeyEquivalent(with: event) }
}

@MainActor final class PanelController: NSObject, NSWindowDelegate, NSTextFieldDelegate {
    private let apps: Apps
    private let clipboard: Clipboard
    private let places: Places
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
    private var selected = 0
    private var reaction: (String, Date)?
    private var made: [Int: Row] = [:]        // 보인 줄만 만든다
    private let icons = NSCache<NSString, NSImage>()

    init(apps: Apps, places: Places, clipboard: Clipboard) {
        self.apps = apps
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
        }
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
        panel.level = NSWindow.Level(NSWindow.Level.mainMenu.rawValue + 2)   // 메뉴 막대까지 덮는 `night` 바로 위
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
        hud.onOutside = { [weak self] in self?.hide() }
        hud.onTab = { [weak self] in self?.show($0) }
        hud.onRow = { [weak self] in self?.run($0) }
        hud.onTurn = { [weak self] in guard let self else { return }; self.select(self.selected + $0) }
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
    }

    // MARK: 열고 닫기

    func toggle(_ m: Mode) {
        if panel.isVisible && mode == m { hide() } else { show(m) }
    }

    func show(_ m: Mode, query: String = "", onScreen: Bool = true) {
        apps.refresh()
        places.refresh()
        let opening = !panel.isVisible
        if opening { reaction = nil }
        field.stringValue = query
        setMode(m)
        if onScreen {
            night.fall(on: screen)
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

    func hide() {
        panel.orderOut(nil)
        night.lift()
        hud.close()
        clipRows = []
        placeRows = []
        made = [:]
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
        panel.orderFrontRegardless()
        if let row = ProcessInfo.processInfo.environment["TUK_ROW"].flatMap(Int.init) { select(row) }
        hud.open()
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
        print(String(format: "그리기: 다이얼 %.1f ms × %d번, 목록 %.1f ms × %d번", k.dial / Double(max(1, k.dials)) * 1000, k.dials, k.list / Double(max(1, k.lists)) * 1000, k.lists),
              String(format: "/ 띄워 둔 동안 CPU %.1f%%", Double(clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID) - used) / 1e7 / Date().timeIntervalSince(began)))
        var ids: [UnsafeRawPointer?] = [panel, night, behind].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
        let list = CFArrayCreate(nil, &ids, ids.count, nil)!
        guard let image = unsafeBitCast(f, to: Capture.self)(.null, list, 0)?.takeRetainedValue() else { return print("창을 뜨지 못함") }
        try NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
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

    /// 떠 있는 앱들이 메모리를 나눠 쓰는 몫을 큰 것부터 여덟까지.
    private func updateDial(list: Bool = true) {
        let s = hud.scene, mine = selectedApp?.pid
        s.load = apps.load
        s.vitals = apps.vitals
        let all = apps.usage.map { (pid: $0.key, bytes: $0.value.memory.last ?? 0) }.sorted { $0.bytes > $1.bytes }, sum = max(1, all.reduce(0) { $0 + $1.bytes })
        s.shares = all.prefix(8).map { ($0.bytes / sum, $0.pid == mine) }
        hud.touch(list: list, side: !list)
    }

    // MARK: 알림

    /// 방금 한 일을 잠깐 알린다.
    func react(_ words: String) {
        reaction = (words, Date().addingTimeInterval(2.2))
        updateNotice()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) { [weak self] in if self?.panel.isVisible == true { self?.updateNotice() } }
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
        let place = place(row)
        switch mode {
        case .apps:
            appRows = apps.search(query)
            placeRows = query.isEmpty ? [] : findPlaces()
        case .places:
            appRows = []
            placeRows = findPlaces()
        case .terminal:
            appRows = []
            placeRows = []
        case .clips:
            do { clipRows = try clipboard.store.list(matching: query) }
            catch { clipRows = []; NSLog("기록 읽기 실패: %@", error.localizedDescription) }
        }
        made = [:]
        hud.scene.count = count
        hud.scene.empty = !query.isEmpty ? "일치하는 항목 없음" : mode == .clips ? "복사하면 여기에 쌓입니다" : "항목 없음"
        var next = 0
        if keepSelection {
            if mode == .clips { next = clipRows.firstIndex { $0.id == id } ?? 0 }
            else if let place { next = placeRows.firstIndex { $0.id == place.id }.map { $0 + appRows.count } ?? row }
            // 고른 앱이 방금 종료됐으면 자리를 지켜 다음 앱을 고르고, 아니면 그 앱을 따라간다.
            else { next = appRows.firstIndex { $0.id == app?.id && $0.running == app?.running } ?? max(0, row) }
        }
        select(next, animated: keepSelection)
        updateQuery()
        updateFooter()
        updateNotice()
    }

    private var count: Int { mode == .clips ? clipRows.count : appRows.count + placeRows.count }

    private func place(_ row: Int) -> Place? {
        let i = row - appRows.count
        return mode != .clips && placeRows.indices.contains(i) ? placeRows[i] : nil
    }

    private func findPlaces() -> [Place] {
        let raw = query.trimmingCharacters(in: .whitespaces), q = Query(raw)
        return q.isEmpty ? places.all : places.all.filter { $0.matches(q, raw) }
    }

    private func select(_ row: Int, animated: Bool = true) {
        selected = min(max(row, 0), max(0, count - 1))
        hud.focus(selected, animated: animated && panel.isVisible)
        showPreview()
        updateDial()
        if count > 0, panel.isVisible, NSWorkspace.shared.isVoiceOverEnabled {
            let r = self.row(selected)
            NSAccessibility.post(element: panel, notification: .announcementRequested, userInfo: [.announcement: "\(r.title) \(r.note) \(r.trail)", .priority: NSAccessibilityPriorityLevel.high.rawValue])
        }
    }

    private func updateFooter() {
        switch mode {
        case .terminal: hud.scene.hints = ([("⌃⇥", "다른 탭"), ("⌘W", "창 닫기(셸은 유지)"), ("exit", "셸 끝내기")])
        case .apps: hud.scene.hints = ([("↩", "열기"), ("⌘1–9", "바로 전환"), ("⌘Q", "종료"), ("⇥", "세션·탭"), ("⌘T", "터미널")])
        case .places: hud.scene.hints = ([("↩", "바로 가기"), ("⌘1–9", "번호로 가기"), ("⇥", "클립보드")])
        case .clips where Clipboard.canPaste: hud.scene.hints = ([("↩", "붙여넣기"), ("⌥↩", "복사만"), ("⌘⌫", "삭제"), ("⇥", "터미널")])
        case .clips: hud.scene.hints = ([("↩", "복사"), ("⌘⌫", "삭제"), ("⌘,", "자동 붙여넣기 권한 요청"), ("⇥", "터미널")])
        }
    }

    private func showPreview() {
        let s = hud.scene
        s.previewTop = 0
        s.preview = ""
        s.picture = nil
        guard mode == .clips, clipRows.indices.contains(selected) else { return }
        let clip = clipRows[selected], content = try? clipboard.store.content(clip.id)
        if clip.kind == .image { s.picture = content?.data.flatMap(NSImage.init(data:)) } else { s.preview = content?.text ?? "" }
    }

    private func row(_ i: Int) -> Row {
        if let r = made[i] { return r }
        var r = Row()
        if let p = place(i) {
            r.title = p.title.replacingOccurrences(of: "\n", with: " ")
            r.note = p.note.replacingOccurrences(of: "\n", with: " ")
            if p.app == Places.battle { r.state = p.state; r.trail = p.state }
            else { r.icon = Places.appURL(p.app).map { icon($0.path) }; r.trail = "탭" }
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

    func controlTextDidChange(_ obj: Notification) { reload() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.moveDown(_:)): select(selected + 1)
        case #selector(NSResponder.moveUp(_:)): select(selected - 1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): select(selected + 8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): select(selected - 8)
        case #selector(NSResponder.insertNewline(_:)): run(selected)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): run(selected, pasting: false)
        case #selector(NSResponder.insertBacktab(_:)): show(mode.next(-1))
        case #selector(NSResponder.insertTab(_:)): show(mode.next(1))
        case #selector(NSResponder.cancelOperation(_:)): hide()
        default: return false
        }
        return true
    }

    /// 한글 입력 상태에서도 같도록 글자 대신 키 번호로 본다.
    private func updateShellTitle() { hud.scene.terminalTitle = shell.title.isEmpty ? "터미널" : shell.title; hud.touch(dial: false) }

    private func handleShortcut(_ e: NSEvent) -> Bool {
        if e.keyCode == 48, e.modifierFlags.contains(.control) {
            show(mode.next(e.modifierFlags.contains(.shift) ? -1 : 1))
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
        case 17: show(.terminal)                          // ⌘T
        case 12 where mode == .apps: quitSelected()       // ⌘Q
        case 43: hide(); Clipboard.requestPaste()         // ⌘,
        case 51 where mode == .clips: deleteSelected()    // ⌘⌫
        default: return false
        }
        return true
    }

    private var selectedApp: AppEntry? {
        appRows.indices.contains(selected) ? appRows[selected] : nil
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
        if let p = place(row) {
            hide()
            p.open()
        } else if mode != .clips {
            guard appRows.indices.contains(row) else { return }
            let app = appRows[row], q = query
            hide()
            apps.open(app, query: q)
        } else {
            guard clipRows.indices.contains(row) else { return }
            guard clipboard.copy(clipRows[row]) else { NSSound.beep(); return }
            hide()
            // 창이 닫히고 원래 앱의 입력 칸으로 돌아간 다음에 붙여넣는다.
            if pasting && Clipboard.canPaste { DispatchQueue.main.asyncAfter(deadline: .now() + 0.06) { Clipboard.paste() } }
        }
    }
}

/// 화면 전체를 흐리고 어둡게 덮는 창. macOS 26 전에는 어둡게만 한다. 어두운 곳을 누르면 닫는다.
private final class Night: NSPanel {
    var onClick: () -> Void = {}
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
        shade.layer?.backgroundColor = Look.rgb(0x070301).withAlphaComponent(0.42).cgColor
        base.addSubview(shade)
    }
    override var canBecomeKey: Bool { false }
    override func sendEvent(_ event: NSEvent) { if event.type == .leftMouseDown || event.type == .rightMouseDown { onClick() } else { super.sendEvent(event) } }

    func cover(_ r: NSRect) { setFrame(r, display: true); alphaValue = 1; orderFrontRegardless() }
    func fall(on screen: NSScreen?) {
        guard let screen else { return }
        turn += 1
        if !isVisible { alphaValue = 0 }
        if frame != screen.frame { setFrame(screen.frame, display: true) }
        orderFrontRegardless()
        fade(to: 1, 0.16)
    }
    func lift() {
        turn += 1
        let mine = turn
        fade(to: 0, 0.12) { [weak self] in if let self, self.turn == mine { self.orderOut(nil) } }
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
