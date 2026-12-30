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
    private let back = Stage()          // 투명한 바탕. 다람쥐와 그림자가 카드 밖으로 나온다
    private let card = Card(fill: Look.paper, edge: Look.edge, radius: 22)
    private let squirrel = Squirrel()
    private let bubble = Bubble()
    private let shell = Shell()
    private let shellTitle = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let tabs = Tabs()
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let footer = Hints()
    private let previewText = NSTextField(wrappingLabelWithString: "")   // NSTextView 는 한글 조합에 끼어들 수 있어 쓰지 않는다
    private let previewBox = FlippedView()
    private let previewScroll = NSScrollView()
    private let previewImage = NSImageView()
    private let previewCard = Card(fill: Look.well, edge: nil, radius: 14)
    private let empty = NSTextField(labelWithString: "")
    private var sections: [String?] = []    // 그 줄 위에 붙는 구역 이름
    private var reaction: (Squirrel.Mood, String, Date)?
    private let icons = NSCache<NSString, NSImage>()

    /// 탭을 바꿔도 창과 다람쥐가 움직이지 않도록 크기는 하나다.
    private let cardSize = NSSize(width: 800, height: 576)
    private let headerHeight: CGFloat = 66, footerHeight: CGFloat = 40
    private let margin: CGFloat = 40, headroom: CGFloat = 122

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
            self.react(.glad, "\(app.name), 잘 가요!")
        }
        // 목록을 새로 그리지 않고 보이는 줄의 숫자만 바꾼다. 고른 자리와 입력은 그대로다.
        apps.onUsage = { [weak self] in
            guard let self, self.mode == .apps, self.panel.isVisible else { return }
            self.table.enumerateAvailableRowViews { _, row in
                guard self.appRows.indices.contains(row),
                      let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? Cell else { return }
                cell.usage = self.usage(self.appRows[row])
            }
            self.updateSquirrel()
        }
        places.onChange = { [weak self] in
            guard let self else { return }
            self.updateSquirrel()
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
        panel.hasShadow = false   // 다람쥐가 움직이므로 그림자는 카드에만 그린다
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handleShortcut($0) ?? false }

        back.wantsLayer = true
        back.onClick = { [weak self] in self?.hide() }
        card.shadowed = true
        tabs.onPick = { [weak self] in self?.show($0) }
        panel.contentView = back

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = Look.font(21)
        field.textColor = Look.ink
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self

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

        previewText.isSelectable = false
        previewText.font = .monospacedSystemFont(ofSize: 12, weight: .regular)
        previewText.textColor = Look.ink
        previewScroll.documentView = previewBox
        previewBox.addSubview(previewText)
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.scrollerStyle = .overlay
        previewImage.imageScaling = .scaleProportionallyDown

        empty.font = Look.font(15, .medium)
        empty.textColor = Look.soft
        empty.alignment = .center
        shell.box.layer?.cornerRadius = 14
        shell.box.layer?.cornerCurve = .continuous
        shellTitle.font = Look.font(15, .medium)
        shellTitle.textColor = Look.ink
        shellTitle.lineBreakMode = .byTruncatingMiddle
        shell.onTitle = { [weak self] in self?.updateShellTitle() }
        shell.onEnd = { [weak self] in
            guard let self, self.mode == .terminal, self.panel.isVisible else { return }
            self.show(.apps)
        }
        [card, squirrel, bubble].forEach(back.addSubview)
        [shell.box, shellTitle, field, tabs, scroll, empty, previewCard, previewScroll, previewImage, footer].forEach(card.addSubview)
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
        if opening && onScreen { squirrel.wake() }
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
        squirrel.rest()
        clipRows = []
        placeRows = []
        previewText.stringValue = ""
        previewImage.image = nil
    }

    /// 화면 녹화 권한 없이 모양을 확인하려고 창을 PNG 로 저장한다. (TUK_SHOT)
    func snapshot(to path: String) throws {
        guard let rep = back.bitmapImageRepForCachingDisplay(in: back.bounds) else { return }
        back.cacheDisplay(in: back.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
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
            string: [.apps: "무엇을 열까요?", .places: "어느 세션, 어느 탭으로 갈까요?", .clips: "무엇을 복사해 뒀더라?"][m] ?? "",
            attributes: [.font: Look.font(21), .foregroundColor: Look.soft.withAlphaComponent(0.75)])
        tabs.select(m, animated: panel.isVisible)
        squirrel.prop = [.clips: .note, .terminal: .glasses][m] ?? .none
        let terminal = m == .terminal
        shell.box.isHidden = !terminal
        shellTitle.isHidden = !terminal
        field.isHidden = terminal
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
        card.frame = NSRect(x: margin, y: margin, width: w, height: h)
        squirrel.frame = NSRect(x: margin + w - 236, y: margin + h - (Squirrel.size.height - Squirrel.seat), width: Squirrel.size.width, height: Squirrel.size.height)
        placeBubble()

        let head = h - headerHeight, tabsWidth = Tabs.size.width
        tabs.frame = NSRect(x: w - tabsWidth - 16, y: head + 13, width: tabsWidth, height: Tabs.size.height)
        field.frame = NSRect(x: 22, y: head + 16, width: tabs.frame.minX - 40, height: 30)
        shellTitle.frame = NSRect(x: 24, y: head + 21, width: tabs.frame.minX - 44, height: 20)
        let body = NSRect(x: 0, y: footerHeight, width: w, height: h - headerHeight - footerHeight)
        shell.box.frame = body.insetBy(dx: 14, dy: 0)
        let clips = mode == .clips
        scroll.frame = NSRect(x: 8, y: body.minY, width: clips ? 430 : w - 16, height: body.height)
        table.tableColumns[0].width = scroll.frame.width
        empty.frame = NSRect(x: scroll.frame.minX, y: body.midY - 10, width: scroll.frame.width, height: 22)
        previewCard.isHidden = !clips
        previewCard.frame = NSRect(x: 446, y: body.minY + 4, width: w - 462, height: body.height - 8)
        previewScroll.frame = previewCard.frame.insetBy(dx: 4, dy: 6)
        previewImage.frame = previewCard.frame.insetBy(dx: 14, dy: 14)
        footer.frame = NSRect(x: 22, y: 9, width: w - 44, height: 22)
    }

    // MARK: 다람쥐

    /// 잠깐 하는 반응. 곧 평소의 이유로 돌아간다.
    func react(_ mood: Squirrel.Mood, _ words: String) {
        reaction = (mood, words, Date().addingTimeInterval(2.2))
        updateSquirrel()
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) { [weak self] in if self?.panel.isVisible == true { self?.updateSquirrel() } }
    }

    /// 표정은 꾸밈이 아니라 지금 상태다: 못 찾음, 기다리는 세션, 바쁜 앱, 늦은 밤 순서로 본다.
    private func updateSquirrel() {
        let (mood, words): (Squirrel.Mood, String)
        if let r = reaction, r.2 > Date() { (mood, words) = (r.0, r.1) }
        else if mode != .terminal, count == 0, !query.isEmpty { (mood, words) = (.puzzled, "") }
        else if let p = places.all.first(where: \.urgent) { (mood, words) = (.call, "똑똑! \(p.title): 답을 기다려요") }
        else if let name = apps.busiest() { (mood, words) = (.busy, "헉헉… \(name) 때문에 바빠요") }
        else if Calendar.current.component(.hour, from: Date()) < 5 { (mood, words) = (.sleepy, "") }
        else { (mood, words) = (.calm, "") }
        squirrel.mood = mood
        bubble.text = words
        placeBubble()
    }

    private func placeBubble() {
        let size = bubble.fitting(cardSize.width - 260)
        bubble.frame = NSRect(x: squirrel.frame.minX - size.width - 2, y: card.frame.maxY + 38, width: size.width, height: size.height)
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
        updateSquirrel()
        empty.isHidden = count > 0 || mode == .terminal
        empty.stringValue = !query.isEmpty ? "그런 건 못 찾았어요" : mode == .clips ? "복사하면 여기에 모아 둘게요" : "아직 아무것도 없어요"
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
        let seen = table.rect(ofRow: r).midY - scroll.contentView.bounds.minY
        squirrel.gaze = CGPoint(x: -0.9, y: 0.3 + 0.7 * min(max(seen / max(scroll.bounds.height, 1), 0), 1))
        showPreview()
    }

    private func updateFooter() {
        switch mode {
        case .terminal: footer.show([("⌃⇥", "다른 탭"), ("⌘W", "창 닫기 (셸은 계속 돌아요)"), ("exit", "셸 끝내기")])
        case .apps: footer.show([("↩", "열기"), ("⌘1–9", "바로 전환"), ("⌘Q", "종료"), ("⇥", "세션·탭"), ("⌘T", "터미널")])
        case .places: footer.show([("↩", "바로 가기"), ("⌘1–9", "번호로 가기"), ("⇥", "클립보드")])
        case .clips where Clipboard.canPaste: footer.show([("↩", "붙여넣기"), ("⌥↩", "복사만"), ("⌘⌫", "삭제"), ("⇥", "터미널")])
        case .clips: footer.show([("↩", "복사"), ("⌘⌫", "삭제"), ("⌘,", "자동 붙여넣기 권한 요청"), ("⇥", "터미널")])
        }
    }

    private func showPreview() {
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
        cell.dot.isHidden = true
        cell.state = nil
        cell.icon.alphaValue = 1
        cell.title.textColor = Look.ink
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
            cell.dot.isHidden = !app.running
            cell.icon.alphaValue = app.running ? 1 : 0.75
            if !app.running { cell.title.textColor = Look.soft }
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
        i.size = NSSize(width: 30, height: 30)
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
        guard apps.quit(app) else { react(.puzzled, "\(app.name): 종료할 수 없어요"); return }
        react(.glad, "\(app.name) 종료하는 중… 남아 있으면 ↩ 로 확인해요")
    }

    private func deleteSelected() {
        let row = table.selectedRow
        guard clipRows.indices.contains(row) else { return }
        do { try clipboard.store.delete(clipRows[row].id) } catch { NSLog("삭제 실패: %@", error.localizedDescription) }
        reload()
        select(row)
        react(.chew, "냠냠, 지웠어요")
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
