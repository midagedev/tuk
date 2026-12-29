import AppKit
import TukCore

enum Mode: CaseIterable {
    case apps, places, clips, terminal
    func next(_ step: Int) -> Mode {
        let all = Mode.allCases
        return all[(all.firstIndex(of: self)! + step + all.count) % all.count]
    }
}

private let accent = NSColor(name: nil) { a in
    a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        ? NSColor(red: 0.93, green: 0.66, blue: 0.36, alpha: 1) : NSColor(red: 0.72, green: 0.38, blue: 0.10, alpha: 1)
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

/// 고른 줄: 왼쪽 막대와 옅은 바탕.
private final class RowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }   // 글자를 흰색으로 뒤집지 않는다
    override func drawSelection(in dirtyRect: NSRect) {
        accent.withAlphaComponent(0.16).setFill()
        bounds.fill()
        accent.setFill()
        NSRect(x: 0, y: 0, width: 3, height: bounds.height).fill()
    }
}

private final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 축 없는 작은 추이선. 오른쪽 끝이 지금이고, 값은 옆의 숫자로 읽는다.
private final class Spark: NSView {
    var shape: [Double] = [] { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard shape.count > 1 else { return }
        let r = bounds.insetBy(dx: 2.5, dy: 2.5)
        let step = r.width / CGFloat(Usage.length - 1)
        let points = shape.enumerated().map { i, v in
            NSPoint(x: r.maxX - CGFloat(shape.count - 1 - i) * step, y: r.minY + CGFloat(min(max(v, 0), 1)) * r.height)
        }
        let line = NSBezierPath()
        line.move(to: points[0])
        points.dropFirst().forEach(line.line)
        line.lineWidth = 1.25
        line.lineJoinStyle = .round
        NSColor.secondaryLabelColor.setStroke()
        line.stroke()
        accent.setFill()
        let end = points[points.count - 1]
        NSBezierPath(ovalIn: NSRect(x: end.x - 2, y: end.y - 2, width: 4, height: 4)).fill()
    }
}

private final class Cell: NSTableCellView {
    let icon = NSImageView()
    let title = NSTextField(labelWithString: "")
    let detail = NSTextField(labelWithString: "")
    let dot = NSTextField(labelWithString: "●")   // 떠 있는 앱
    let cpu = Spark(), memory = Spark()
    let cpuText = NSTextField(labelWithString: ""), memoryText = NSTextField(labelWithString: "")
    var usage: Usage? {
        didSet {
            [cpu, memory, cpuText, memoryText].forEach { $0.isHidden = usage == nil }
            guard let usage else { return }
            cpu.shape = usage.cpuShape
            memory.shape = usage.memoryShape
            cpuText.stringValue = usage.cpuText
            memoryText.stringValue = usage.memoryText
        }
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        for t in [cpuText, memoryText] {
            t.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
            t.textColor = .secondaryLabelColor
            t.alignment = .right
        }
        [cpu, memory, cpuText, memoryText].forEach { $0.isHidden = true; addSubview($0) }
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = .systemFont(ofSize: 14)
        title.lineBreakMode = .byTruncatingTail
        title.cell?.usesSingleLineMode = true
        detail.font = .systemFont(ofSize: 11)
        detail.textColor = .secondaryLabelColor
        detail.alignment = .right
        dot.font = .systemFont(ofSize: 6)
        dot.textColor = accent
        [icon, title, detail, dot].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let h = bounds.height, d = ceil(detail.intrinsicContentSize.width)
        icon.frame = NSRect(x: 14, y: (h - 22) / 2, width: 22, height: 22)
        dot.frame = NSRect(x: 4, y: (h - 9) / 2, width: 10, height: 9)
        detail.frame = NSRect(x: bounds.width - d - 14, y: (h - 14) / 2, width: d, height: 14)
        // 숫자가 줄마다 같은 자리에 오도록 오른쪽부터 고정 폭으로 놓는다.
        var x = bounds.width - 48
        for (view, width, height) in [(memoryText, 52, 14), (memory, 46, 18), (cpuText, 40, 14), (cpu, 46, 18)] as [(NSView, CGFloat, CGFloat)] {
            x -= width
            view.frame = NSRect(x: x, y: (h - height) / 2, width: width, height: height)
            if view === memory { x -= 10 }
        }
        let right = usage == nil ? detail.frame.minX : x
        title.frame = NSRect(x: 46, y: (h - 18) / 2, width: max(0, right - 54), height: 18)
    }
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
    private let back = NSVisualEffectView()
    private let shell = Shell()
    private let shellTitle = NSTextField(labelWithString: "")
    private let field = NSTextField()
    private let tabs = NSTextField(labelWithString: "")
    private let table = NSTableView()
    private let scroll = NSScrollView()
    private let footer = NSTextField(labelWithString: "")
    private let previewText = NSTextField(wrappingLabelWithString: "")   // NSTextView 는 한글 조합에 끼어들 수 있어 쓰지 않는다
    private let previewBox = FlippedView()
    private let previewScroll = NSScrollView()
    private let previewImage = NSImageView()
    private let topLine = NSBox(), sideLine = NSBox()
    private let icons = NSCache<NSString, NSImage>()

    private let rowHeight: CGFloat = 36
    private let headerHeight: CGFloat = 54
    private let footerHeight: CGFloat = 28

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
            self.footer.stringValue = "\(app.name) 종료함"
        }
        // 목록을 새로 그리지 않고 보이는 줄의 숫자만 바꾼다. 고른 자리와 입력은 그대로다.
        apps.onUsage = { [weak self] in
            guard let self, self.mode == .apps, self.panel.isVisible else { return }
            self.table.enumerateAvailableRowViews { _, row in
                guard self.appRows.indices.contains(row),
                      let cell = self.table.view(atColumn: 0, row: row, makeIfNecessary: false) as? Cell else { return }
                cell.usage = self.usage(self.appRows[row])
            }
        }
        places.onChange = { [weak self] in
            guard let self, self.mode == .places || (self.mode == .apps && !self.query.isEmpty) else { return }
            self.reloadIfVisible()
        }
        clipboard.onChange = { [weak self] in if self?.mode == .clips { self?.reloadIfVisible() } }
    }

    var isVisible: Bool { panel.isVisible }

    private func build() {
        panel.level = .floating
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.animationBehavior = .none
        panel.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .transient, .ignoresCycle]
        panel.delegate = self
        panel.onKey = { [weak self] in self?.handleShortcut($0) ?? false }

        back.material = .popover
        back.state = .active
        back.wantsLayer = true
        back.layer?.cornerRadius = 10
        back.layer?.masksToBounds = true
        panel.contentView = back

        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = .systemFont(ofSize: 20, weight: .light)
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        field.delegate = self

        table.addTableColumn(NSTableColumn(identifier: .init("main")))
        table.headerView = nil
        table.style = .plain
        table.rowHeight = rowHeight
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
        previewScroll.documentView = previewBox
        previewBox.addSubview(previewText)
        previewScroll.drawsBackground = false
        previewScroll.hasVerticalScroller = true
        previewScroll.scrollerStyle = .overlay
        previewImage.imageScaling = .scaleProportionallyDown

        footer.font = .systemFont(ofSize: 11)
        footer.textColor = .secondaryLabelColor
        tabs.alignment = .right
        topLine.boxType = .separator
        sideLine.boxType = .separator
        shellTitle.font = .systemFont(ofSize: 13)
        shellTitle.textColor = .secondaryLabelColor
        shellTitle.lineBreakMode = .byTruncatingMiddle
        shell.onTitle = { [weak self] in self?.updateShellTitle() }
        shell.onEnd = { [weak self] in
            guard let self, self.mode == .terminal, self.panel.isVisible else { return }
            self.show(.apps)
        }
        [shell.box, shellTitle, field, tabs, topLine, scroll, sideLine, previewScroll, previewImage, footer].forEach(back.addSubview)
    }

    // MARK: 열고 닫기

    func toggle(_ m: Mode) {
        if panel.isVisible && mode == m { hide() } else { show(m) }
    }

    func show(_ m: Mode, query: String = "", onScreen: Bool = true) {
        apps.refresh()
        places.refresh()
        field.stringValue = query
        setMode(m)
        if onScreen { panel.makeKeyAndOrderFront(nil) }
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
        field.placeholderString = [.apps: "앱, 세션, 탭 찾기", .places: "세션과 탭 찾기", .clips: "복사한 내용 찾기"][m]
        let s = NSMutableAttributedString()
        let right = NSMutableParagraphStyle()
        right.alignment = .right
        for (label, on) in [("앱", m == .apps), ("세션·탭", m == .places), ("클립보드", m == .clips), ("터미널", m == .terminal)] {
            s.append(NSAttributedString(string: (s.length > 0 ? "   " : "") + label, attributes: [
                .font: NSFont.systemFont(ofSize: 12, weight: on ? .semibold : .regular),
                .foregroundColor: on ? accent : NSColor.secondaryLabelColor, .paragraphStyle: right]))
        }
        tabs.attributedStringValue = s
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
        let clips = mode == .clips
        let (width, rows): (CGFloat, CGFloat) = [.clips: (820, 11), .terminal: (900, 14)][mode] ?? (640, 10)
        let size = NSSize(width: width, height: headerHeight + rowHeight * rows + footerHeight)
        let mouse = NSEvent.mouseLocation
        let area = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame ?? .zero
        // 위쪽 선을 고정해 모드를 바꿔도 입력 칸이 위아래로 움직이지 않는다.
        let top = area.maxY - area.height * 0.18
        panel.setFrame(NSRect(x: area.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height), display: true)

        let listHeight = size.height - headerHeight - footerHeight
        let listWidth = clips ? 440 : size.width
        field.frame = NSRect(x: 14, y: size.height - headerHeight + 13, width: size.width - 280, height: 28)
        shellTitle.frame = NSRect(x: 14, y: size.height - headerHeight + 18, width: size.width - 290, height: 18)
        shell.box.frame = NSRect(x: 0, y: footerHeight, width: size.width, height: listHeight)
        tabs.frame = NSRect(x: size.width - 264, y: size.height - headerHeight + 18, width: 250, height: 18)
        topLine.frame = NSRect(x: 0, y: size.height - headerHeight, width: size.width, height: 1)
        scroll.frame = NSRect(x: 0, y: footerHeight, width: listWidth, height: listHeight)
        table.tableColumns[0].width = listWidth
        sideLine.isHidden = !clips
        sideLine.frame = NSRect(x: listWidth, y: footerHeight, width: 1, height: listHeight)
        let preview = NSRect(x: listWidth + 1, y: footerHeight, width: max(24, size.width - listWidth - 1), height: listHeight)
        previewScroll.frame = preview
        previewImage.frame = preview.insetBy(dx: 12, dy: 12)
        footer.frame = NSRect(x: 14, y: 7, width: size.width - 28, height: 15)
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
        table.scrollRowToVisible(r)
        showPreview()
    }

    private func updateFooter() {
        if mode == .terminal {
            footer.stringValue = "⌃⇥ 다른 탭    ⌘W 창 닫기(셸은 계속 돕니다)    exit 셸 끝내기"
        } else if count == 0 {
            footer.stringValue = query.isEmpty && mode == .clips ? "복사하면 여기에 쌓입니다" : "결과 없음"
        } else if mode == .apps {
            footer.stringValue = "↩ 전환·열기    ⌘1–9 바로 전환    ⌘Q 종료    ⇥ 세션·탭    ⌘T 터미널"
        } else if mode == .places {
            footer.stringValue = "↩ 바로 가기    ⌘1–9    ⇥ 클립보드"
        } else if Clipboard.canPaste {
            footer.stringValue = "↩ 붙여넣기    ⌥↩ 복사만    ⌘⌫ 삭제    ⇥ 터미널"
        } else {
            footer.stringValue = "↩ 복사    ⌘⌫ 삭제    ⇥ 터미널    ·    ⌘, 를 누르면 자동 붙여넣기 권한을 요청합니다"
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
        previewText.frame = NSRect(x: 12, y: 10, width: width, height: height)
        previewBox.frame = NSRect(x: 0, y: 0, width: width + 24, height: max(height + 20, previewScroll.frame.height))
        previewBox.scroll(.zero)
    }

    func numberOfRows(in tableView: NSTableView) -> Int { count }
    func tableView(_ t: NSTableView, rowViewForRow row: Int) -> NSTableRowView? { RowView() }
    func tableViewSelectionDidChange(_ notification: Notification) { showPreview() }

    func tableView(_ t: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        let id = NSUserInterfaceItemIdentifier("cell")
        let cell = t.makeView(withIdentifier: id, owner: nil) as? Cell ?? { let c = Cell(); c.identifier = id; return c }()
        if let p = place(row) {
            let s = NSMutableAttributedString(string: p.title.replacingOccurrences(of: "\n", with: " "), attributes: [.foregroundColor: NSColor.labelColor])
            if !p.note.isEmpty { s.append(NSAttributedString(string: "   " + p.note, attributes: [.foregroundColor: NSColor.secondaryLabelColor, .font: NSFont.systemFont(ofSize: 12)])) }
            s.addAttribute(.font, value: NSFont.systemFont(ofSize: 14), range: NSRange(location: 0, length: (p.title as NSString).length))
            let style = NSMutableParagraphStyle()
            style.lineBreakMode = .byTruncatingTail
            s.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: s.length))
            cell.title.attributedStringValue = s
            cell.detail.stringValue = [p.state, row < 9 ? "⌘\(row + 1)" : ""].filter { !$0.isEmpty }.joined(separator: "   ")
            cell.detail.textColor = p.urgent ? accent : .secondaryLabelColor
            cell.dot.isHidden = !p.urgent
            cell.usage = nil
            cell.icon.image = NSRunningApplication.runningApplications(withBundleIdentifier: p.app).first?.icon ?? Places.appURL(p.app).map { icon($0.path) }
            cell.needsLayout = true
            return cell
        }
        cell.detail.textColor = .secondaryLabelColor
        if mode != .clips {
            guard appRows.indices.contains(row) else { return nil }
            let app = appRows[row]
            cell.title.stringValue = app.name
            cell.title.textColor = app.running ? .labelColor : .secondaryLabelColor
            cell.dot.isHidden = !app.running
            cell.usage = usage(app)
            cell.detail.stringValue = row < 9 ? "⌘\(row + 1)" : ""
            cell.icon.image = icon(app.url.path)
        } else {
            guard clipRows.indices.contains(row) else { return nil }
            let clip = clipRows[row]
            cell.title.stringValue = Self.title(clip)
            cell.title.textColor = .labelColor
            cell.dot.isHidden = true
            cell.usage = nil
            cell.detail.stringValue = Self.ago(clip.date)
            cell.icon.image = NSWorkspace.shared.urlForApplication(withBundleIdentifier: clip.app).map { icon($0.path) }
                ?? NSImage(systemSymbolName: "doc.on.clipboard", accessibilityDescription: nil)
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
        i.size = NSSize(width: 22, height: 22)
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
        guard apps.quit(app) else { footer.stringValue = "\(app.name): 종료할 수 없습니다"; return }
        footer.stringValue = "\(app.name) 종료하는 중… 남아 있으면 ↩ 로 이동해 확인하세요"
    }

    private func deleteSelected() {
        let row = table.selectedRow
        guard clipRows.indices.contains(row) else { return }
        do { try clipboard.store.delete(clipRows[row].id) } catch { NSLog("삭제 실패: %@", error.localizedDescription) }
        reload()
        select(row)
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
