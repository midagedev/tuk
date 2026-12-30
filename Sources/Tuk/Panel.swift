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

@MainActor final class PanelController: NSObject, NSWindowDelegate, NSTextFieldDelegate, NSTableViewDataSource, NSTableViewDelegate {
    private let apps: Apps
    private let clipboard: Clipboard
    private let places: Places
    private(set) var mode = Mode.apps
    private var appRows: [AppEntry] = []
    private var placeRows: [Place] = []     // 앱 아래에 이어진다
    private var clipRows: [Clip] = []

    private let panel = Panel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    private let back = Stage()          // 투명한 바탕. 그림자와 알림 띠가 창 밖으로 나온다
    private let card = Slate(), glass = Glass(radius: 12, lift: 26, tint: 0.77), orbit = Orbit()
    private let notice = Notice()
    private let plate = Plate(), fade = CAGradientLayer()
    private let position = BeamLabel()   // 고른 줄 / 전체
    private let shell = Shell()
    private let shellTitle = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let tabs = Rail()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let footer = Hints()
    private let previewText = NSTextField(wrappingLabelWithString: "")   // NSTextView 는 한글 조합에 끼어들 수 있어 쓰지 않는다
    private let previewBox = FlippedView()
    private let previewScroll = NSScrollView()
    private let previewImage = NSImageView()
    private let previewCard = Well()
    private let empty = BeamLabel()
    private var sections: [String?] = []    // 그 줄 위에 붙는 구역 이름
    private var reaction: (String, Date)?
    private let icons = NSCache<NSString, NSImage>()

    /// 탭을 바꿔도 창이 움직이지 않도록 크기는 하나다.
    private let cardSize = NSSize(width: 900, height: 580)
    private let headerHeight: CGFloat = 76, footerHeight: CGFloat = 46
    private let margin: CGFloat = 64, headroom: CGFloat = 64
    private let railWidth: CGFloat = 84, gap: CGFloat = 20   // 탭 판과 큰 판 사이로 바탕이 보인다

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
        // 목록을 새로 그리지 않고 보이는 줄의 숫자만 바꾼다. 고른 자리와 입력은 그대로다.
        apps.onUsage = { [weak self] in
            guard let self, self.mode == .apps, self.panel.isVisible else { return }
            self.table.enumerateAvailableRowViews { _, row in
                guard self.appRows.indices.contains(row),
                      let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? Cell else { return }
                cell.usage = self.usage(self.appRows[row])
            }
            self.tabs.load = self.apps.load
            self.updateNotice()
        }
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
        panel.level = .floating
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

        back.wantsLayer = true
        back.onClick = { [weak self] in self?.hide() }
        back.onMove = { [weak self] in self?.lean($0) }
        tabs.onPick = { [weak self] in self?.show($0) }
        panel.contentView = back

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Look.font(Look.large)
        field.textColor = Look.ink
        field.cell?.wraps = false
        field.cell?.isScrollable = true
        field.delegate = self
        field.bloom(Look.pink, 9, 0.9)

        table.addTableColumn(NSTableColumn(identifier: .init("main")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = Cell.height
        table.intercellSpacing = .zero
        table.backgroundColor = .clear
        table.refusesFirstResponder = true
        table.dataSource = self
        table.delegate = self
        table.target = self
        table.action = #selector(clicked)
        scroll.documentView = table
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.scrollerStyle = .overlay
        scroll.wantsLayer = true
        fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        scroll.layer?.mask = fade   // 위아래 끝은 멀어지듯 사라진다
        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(self, selector: #selector(followScroll), name: NSView.boundsDidChangeNotification, object: scroll.contentView)

        previewText.isSelectable = false
        previewText.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        previewText.textColor = Look.ink
        previewScroll.documentView = previewBox
        previewBox.addSubview(previewText)
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.scrollerStyle = .overlay
        previewImage.imageScaling = .scaleProportionallyDown

        empty.font = Look.font(Look.name)
        empty.textColor = Look.soft
        empty.alignment = .center
        shell.box.layer?.cornerRadius = 6
        shell.box.layer?.cornerCurve = .continuous
        position.font = Look.font(Look.small)
        position.textColor = Look.soft
        position.alignment = .right
        shellTitle.font = Look.font(Look.name)
        shellTitle.textColor = Look.ink
        shellTitle.lineBreakMode = .byTruncatingMiddle
        shell.onTitle = { [weak self] in self?.updateShellTitle() }
        shell.onEnd = { [weak self] in
            guard let self, self.mode == .terminal, self.panel.isVisible else { return }
            self.show(.apps)
        }
        [tabs, card, notice].forEach(back.addSubview)
        card.wantsLayer = true
        card.layer?.masksToBounds = false
        [glass, orbit, shell.box, shellTitle, field, position, previewCard, plate, scroll, empty, previewScroll, previewImage, footer].forEach(card.addSubview)
    }

    /// 포인터 쪽에서 빛이 온다: 앞의 판은 그림자가 눕고, 뒤의 판은 조금 밀린다.
    private func lean(_ p: NSPoint) {
        guard !Look.still, !back.bounds.isEmpty else { return }
        let q = CGPoint(x: min(max(p.x / back.bounds.width * 2 - 1, -1), 1), y: min(max(p.y / back.bounds.height * 2 - 1, -1), 1))
        plate.lean(q)
        tabs.drift(q)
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
        if onScreen { panel.makeKeyAndOrderFront(nil) }
        if opening && onScreen { arrive() }
        if m == .terminal {
            shell.start()
            panel.makeFirstResponder(shell.view)
            return
        }
        panel.makeFirstResponder(field)
        field.currentEditor()?.selectedRange = NSRange(location: (query as NSString).length, length: 0)
    }

    func hide() {
        panel.orderOut(nil)
        for g in [glass, tabs.glass] { g.roll(false) }
        orbit.roll(false)
        plate.roll(false)
        clipRows = []
        placeRows = []
        previewText.stringValue = ""
        previewImage.image = nil
    }

    /// 층마다 다른 거리에서 제자리로 온다. 글자는 처음부터 읽힌다.
    private func arrive() {
        for g in [glass, tabs.glass] { g.roll(true) }
        orbit.roll(true)
        plate.roll(true)
        plate.land()
        tabs.arrive()
        guard !Look.still, let layer = card.layer else { return }
        let a = CABasicAnimation(keyPath: "sublayerTransform")
        a.fromValue = NSValue(caTransform3D: .scale(0.965, about: CGPoint(x: card.bounds.midX, y: card.bounds.midY)))
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = 0.24
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(a, forKey: "arrive")
    }

    /// 화면 밖에 시험용 바탕을 깔고 그 위에 창을 띄워, 비치는 모습까지 PNG 로 남긴다. (TUK_SHOT)
    /// 자기 창만 뜨므로 화면 녹화 권한이 없어도 된다. 바탕은 TUK_BACK=light|dark|그림 경로.
    func snapshot(to path: String) throws {
        typealias Capture = @convention(c) (CGRect, CFArray, UInt32) -> Unmanaged<CGImage>?
        guard let f = dlsym(UnsafeMutableRawPointer(bitPattern: -2), "CGWindowListCreateImageFromArray") else { return }
        let size = panel.frame.size, at = NSPoint(x: -9000, y: 200)
        let behind = NSWindow(contentRect: NSRect(origin: at, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        behind.isReleasedWhenClosed = false
        behind.contentView = Backdrop(kind: ProcessInfo.processInfo.environment["TUK_BACK"] ?? "light")
        behind.orderFrontRegardless()
        panel.setFrameOrigin(at)
        panel.orderFrontRegardless()
        if let row = ProcessInfo.processInfo.environment["TUK_ROW"].flatMap(Int.init) { select(row) }
        followScroll()
        arrive()
        RunLoop.main.run(until: Date().addingTimeInterval(ProcessInfo.processInfo.environment["TUK_HOLD"].flatMap(Double.init) ?? 0.9))
        var ids: [UnsafeRawPointer?] = [panel, behind].map { UnsafeRawPointer(bitPattern: UInt($0.windowNumber)) }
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
        field.placeholderAttributedString = NSAttributedString(
            string: [.apps: "앱·세션·탭 검색", .places: "세션·탭 검색", .clips: "복사 기록 검색"][m] ?? "",
            attributes: [.font: Look.font(Look.large), .foregroundColor: Look.soft.withAlphaComponent(0.85)])
        tabs.select(m, animated: panel.isVisible)
        tabs.load = apps.load
        let terminal = m == .terminal
        shell.box.isHidden = !terminal
        shellTitle.isHidden = !terminal
        field.isHidden = terminal
        position.isHidden = terminal
        scroll.isHidden = terminal
        updateShellTitle()
        layout()
        reload()
    }

    private func layout() {
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        let w = cardSize.width, h = cardSize.height
        let top = area.maxY - max(headroom, area.height * 0.18)
        let frame = NSRect(x: area.midX - w / 2 - margin, y: top - h - margin, width: w + margin * 2, height: h + margin + headroom)
        if panel.frame != frame { panel.setFrame(frame, display: true) }
        let left = railWidth + gap, main = w - left, head = h - headerHeight
        card.frame = NSRect(x: margin + left, y: margin, width: main, height: h)
        glass.frame = card.bounds
        orbit.frame = NSRect(x: main - 420, y: h * 0.5 - 265, width: 480, height: 480)
        // 뒤쪽 판이라 조금 작고, 큰 판의 가운데에 걸린다.
        tabs.frame = NSRect(x: margin, y: margin + (h - 436) / 2, width: railWidth, height: 436)
        notice.frame = NSRect(x: card.frame.minX + 14, y: card.frame.maxY + 12, width: main - 28, height: 34)

        field.frame = NSRect(x: 26, y: head + 12, width: main - 150, height: 44)
        position.frame = NSRect(x: main - 126, y: head + 25, width: 100, height: 19)
        shellTitle.frame = NSRect(x: 28, y: head + 22, width: main - 56, height: 25)
        let body = NSRect(x: 0, y: footerHeight, width: main, height: h - headerHeight - footerHeight)
        shell.box.frame = NSRect(x: 16, y: body.minY + 4, width: main - 32, height: body.height)
        let clips = mode == .clips
        scroll.frame = NSRect(x: 10, y: body.minY, width: clips ? 410 : main - 20, height: body.height)
        fade.frame = CGRect(origin: .zero, size: scroll.frame.size)
        fade.locations = [0, 0.05, 0.98, 1]
        table.tableColumns[0].width = scroll.frame.width
        empty.frame = NSRect(x: scroll.frame.minX, y: body.midY - 12, width: scroll.frame.width, height: 25)
        previewCard.isHidden = !clips
        orbit.isHidden = clips || mode == .terminal
        previewCard.frame = NSRect(x: scroll.frame.maxX + 12, y: body.minY + 4, width: max(40, main - scroll.frame.maxX - 28), height: body.height - 4)
        previewScroll.frame = previewCard.frame.insetBy(dx: 4, dy: 8)
        previewImage.frame = previewCard.frame.insetBy(dx: 14, dy: 14)
        footer.frame = NSRect(x: 26, y: 13, width: main - 52, height: 22)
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
        if let r = reaction, r.1 > Date() { notice.show("checkmark", r.0, Look.ink) }
        else if let p = places.all.first(where: \.urgent) { notice.show("exclamationmark.bubble.fill", "\(p.title): 세션이 답을 기다립니다", Look.red) }
        else if let b = apps.busiest() { notice.show("gauge.with.dots.needle.67percent", "\(b.name): CPU \(Int(b.cpu))%", Look.orange) }
        else { notice.show("", "", Look.ink) }
    }

    // MARK: 내용

    /// 한글을 조합하는 중인 글자까지 포함한 입력.
    private var query: String { field.currentEditor()?.string ?? field.stringValue }

    private func reloadIfVisible() { if panel.isVisible { reload(keepSelection: true) } }

    private func reload(keepSelection: Bool = false) {
        let row = table.selectedRow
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
        sections = (0..<count).map { i in
            let now = section(i)
            return i == 0 || section(i - 1) != now ? now : nil
        }
        table.reloadData()
        var next = 0
        if keepSelection {
            if mode == .clips { next = clipRows.firstIndex { $0.id == id } ?? 0 }
            else if let place { next = placeRows.firstIndex { $0.id == place.id }.map { $0 + appRows.count } ?? row }
            // 고른 앱이 방금 종료됐으면 자리를 지켜 다음 앱을 고르고, 아니면 그 앱을 따라간다.
            else { next = appRows.firstIndex { $0.id == app?.id && $0.running == app?.running } ?? max(0, row) }
        }
        select(next)
        updateFooter()
        updateNotice()
        empty.isHidden = count > 0 || mode == .terminal
        empty.stringValue = !query.isEmpty ? "일치하는 항목 없음" : mode == .clips ? "복사하면 여기에 쌓입니다" : "항목 없음"
    }

    private func section(_ row: Int) -> String? {
        if let p = place(row) { return p.id.hasPrefix("ego:") ? "ego 탭" : "battle 세션" }
        if mode == .clips {
            guard clipRows.indices.contains(row) else { return nil }
            let d = clipRows[row].date, c = Calendar.current
            return c.isDateInToday(d) ? "오늘" : c.isDateInYesterday(d) ? "어제" : "그 전"
        }
        guard query.isEmpty, appRows.indices.contains(row) else { return appRows.isEmpty ? nil : "앱" }
        return appRows[row].running ? "켜져 있는 앱" : "최근에 쓴 앱"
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

    private func select(_ row: Int) {
        guard count > 0 else { showPreview(); return }
        let r = min(max(row, 0), count - 1)
        table.selectRowIndexes([r], byExtendingSelection: false)
        // 첫 줄에서는 구역 이름까지 보이게 맨 위로.
        if r == 0 { table.scroll(.zero) } else { table.scrollRowToVisible(r) }
        showPreview()
    }

    private func updateFooter() {
        switch mode {
        case .terminal: footer.show([("⌃⇥", "다른 탭"), ("⌘W", "창 닫기(셸은 유지)"), ("exit", "셸 끝내기")])
        case .apps: footer.show([("↩", "열기"), ("⌘1–9", "바로 전환"), ("⌘Q", "종료"), ("⇥", "세션·탭"), ("⌘T", "터미널")])
        case .places: footer.show([("↩", "바로 가기"), ("⌘1–9", "번호로 가기"), ("⇥", "클립보드")])
        case .clips where Clipboard.canPaste: footer.show([("↩", "붙여넣기"), ("⌥↩", "복사만"), ("⌘⌫", "삭제"), ("⇥", "터미널")])
        case .clips: footer.show([("↩", "복사"), ("⌘⌫", "삭제"), ("⌘,", "자동 붙여넣기 권한 요청"), ("⇥", "터미널")])
        }
    }

    @objc private func followScroll() { placePlate(animated: false) }

    /// 고른 줄 밑에 판을 두고, 나머지 줄은 거리만큼 물린다.
    private func placePlate(animated: Bool) {
        let row = table.selectedRow
        table.enumerateAvailableRowViews { ($0 as? RowView)?.recede(abs($1 - max(row, 0)), animated: animated) }
        guard row >= 0, count > 0, mode != .terminal else { plate.isHidden = true; return }
        var r = table.rect(ofRow: row)
        r = card.convert(NSRect(x: 0, y: r.maxY - Cell.height, width: r.width, height: Cell.height), from: table)   // 구역 이름은 빼고
        let out = mode == .clips ? 0 : card.bounds.width + 16 - r.maxX   // 유리 밖까지 나온다
        r = NSRect(x: -16, y: r.minY, width: r.maxX + 16 + out, height: r.height)
        let shown = r.minY >= scroll.frame.minY - 6 && r.maxY <= scroll.frame.maxY + 6
        plate.place(r, animated: animated)
        plate.isHidden = !shown
    }

    private func showPreview() {
        placePlate(animated: panel.isVisible)
        position.stringValue = count > 0 ? "\(table.selectedRow + 1) / \(count)" : ""
        let clips = mode == .clips
        let clip = clips && clipRows.indices.contains(table.selectedRow) ? clipRows[table.selectedRow] : nil
        let content = clip.flatMap { try? clipboard.store.content($0.id) }
        let isImage = clip?.kind == .image
        previewImage.isHidden = !isImage
        previewScroll.isHidden = !clips || isImage
        previewImage.image = isImage ? content?.data.flatMap(NSImage.init(data:)) : nil
        guard clips else { return }
        previewText.stringValue = isImage ? "" : String((content?.text ?? "").prefix(5_000))
        let width = previewScroll.frame.width - 24
        let height = previewText.sizeThatFits(NSSize(width: width, height: .greatestFiniteMagnitude)).height
        previewText.frame = NSRect(x: 12, y: 8, width: width, height: height)
        previewBox.frame = NSRect(x: 0, y: 0, width: width + 24, height: max(height + 20, previewScroll.frame.height))
        previewBox.scroll(.zero)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }
    func tableView(_ t: NSTableView, didAdd rowView: NSTableRowView, forRow row: Int) {
        (rowView as? RowView)?.recede(abs(row - max(t.selectedRow, 0)), animated: false)
    }
    func tableView(_ t: NSTableView, heightOfRow row: Int) -> CGFloat {
        Cell.height + (sections.indices.contains(row) && sections[row] != nil ? Cell.headerHeight : 0)
    }
    func tableViewSelectionDidChange(_ notification: Notification) { showPreview() }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = t.makeView(withIdentifier: id, owner: nil) as? Cell ?? { let c = Cell(); c.identifier = id; return c }()
        cell.header.stringValue = sections.indices.contains(row) ? sections[row] ?? "" : ""
        cell.key.text = row < 9 ? "⌘\(row + 1)" : ""
        cell.usage = nil
        cell.dim = false
        cell.state = nil
        cell.icon.alphaValue = 1
        cell.subtitle.stringValue = ""
        if let p = place(row) {
            cell.title.stringValue = p.title.replacingOccurrences(of: "\n", with: " ")
            cell.subtitle.stringValue = p.note.replacingOccurrences(of: "\n", with: " ")
            if p.app == Places.battle { cell.state = p.state }
            else { cell.icon.image = Places.appURL(p.app).map { icon($0.path) } }
        } else if mode != .clips {
            guard appRows.indices.contains(row) else { return nil }
            let app = appRows[row]
            cell.title.stringValue = app.name
            cell.dim = !app.running
            cell.icon.alphaValue = app.running ? 1 : 0.6
            cell.usage = usage(app)
            cell.icon.image = icon(app.url.path)
        } else {
            guard clipRows.indices.contains(row) else { return nil }
            let clip = clipRows[row]
            cell.title.stringValue = Self.title(clip)
            let from = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.app)
            cell.subtitle.stringValue = [from.map { FileManager.default.displayName(atPath: $0.path).replacingOccurrences(of: ".app", with: "") } ?? "", Self.ago(clip.date)]
                .filter { !$0.isEmpty }.joined(separator: " · ")
            cell.icon.image = from.map { icon($0.path) } ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
        }
        cell.restyle()
        cell.needsLayout = true
        return cell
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
        case #selector(NSResponder.moveDown(_:)): select(table.selectedRow + 1)
        case #selector(NSResponder.moveUp(_:)): select(table.selectedRow - 1)
        case #selector(NSResponder.scrollPageDown(_:)), #selector(NSResponder.pageDown(_:)): select(table.selectedRow + 8)
        case #selector(NSResponder.scrollPageUp(_:)), #selector(NSResponder.pageUp(_:)): select(table.selectedRow - 8)
        case #selector(NSResponder.insertNewline(_:)): run(table.selectedRow)
        case #selector(NSResponder.insertNewlineIgnoringFieldEditor(_:)): run(table.selectedRow, pasting: false)
        case #selector(NSResponder.insertBacktab(_:)): show(mode.next(-1))
        case #selector(NSResponder.insertTab(_:)): show(mode.next(1))
        case #selector(NSResponder.cancelOperation(_:)): hide()
        default: return false
        }
        return true
    }

    /// 한글 입력 상태에서도 같도록 글자 대신 키 번호로 본다.
    private func updateShellTitle() { shellTitle.stringValue = shell.title.isEmpty ? "터미널" : shell.title }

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
        appRows.indices.contains(table.selectedRow) ? appRows[table.selectedRow] : nil
    }

    private func quitSelected() {
        guard let app = selectedApp else { return }
        guard apps.quit(app) else { react("\(app.name): 종료할 수 없습니다"); return }
        react("\(app.name) 종료 중… 남아 있으면 ↩ 로 확인하세요")
    }

    private func deleteSelected() {
        let row = table.selectedRow
        guard clipRows.indices.contains(row) else { return }
        do { try clipboard.store.delete(clipRows[row].id) } catch { NSLog("삭제 실패: %@", error.localizedDescription) }
        reload()
        select(row)
        react("기록 하나를 지웠습니다")
    }

    @objc private func clicked() { if table.clickedRow >= 0 { run(table.clickedRow) } }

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
