import AppKit
import TukCore

/// 투명한 바탕. 카드 밖을 누르면 닫는다.
final class Stage: NSView {
    var onClick: () -> Void = {}
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// 둥근 바탕 하나.
final class Card: NSView {
    private let fill: NSColor, edge: NSColor?, radius: CGFloat
    var shadowed = false
    init(fill: NSColor, edge: NSColor?, radius: CGFloat) {
        (self.fill, self.edge, self.radius) = (fill, edge, radius)
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {}
    override func layout() {
        super.layout()
        guard shadowed, let layer else { return }
        layer.masksToBounds = false
        layer.shadowColor = NSColor(srgbRed: 0.2, green: 0.1, blue: 0.04, alpha: 1).cgColor
        layer.shadowOpacity = 0.32
        layer.shadowRadius = 18
        layer.shadowOffset = CGSize(width: 0, height: -10)
        layer.shadowPath = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil)
    }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: radius, yRadius: radius)
        fill.setFill()
        p.fill()
        if let edge { edge.setStroke(); p.stroke() }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 알약 모양 탭. 고른 표시가 옆으로 미끄러진다.
@MainActor final class Tabs: NSView {
    private static let items: [(Mode, String, String, CGFloat)] = [
        (.apps, "square.grid.2x2.fill", "앱", 62), (.places, "bubble.left.and.bubble.right.fill", "세션·탭", 96),
        (.clips, "doc.on.clipboard.fill", "클립보드", 98), (.terminal, "terminal.fill", "터미널", 86),
    ]
    static let size = NSSize(width: items.reduce(8) { $0 + $1.3 }, height: 38)
    var onPick: (Mode) -> Void = { _ in }
    private let track = Card(fill: Look.well, edge: nil, radius: 19), thumb = Card(fill: Look.accent, edge: nil, radius: 15)
    private var buttons: [NSButton] = []
    private var mode = Mode.apps

    init() {
        super.init(frame: NSRect(origin: .zero, size: Self.size))
        track.frame = bounds
        [track, thumb].forEach(addSubview)
        var x: CGFloat = 4
        for (i, item) in Self.items.enumerated() {
            let b = NSButton(title: item.2, target: self, action: #selector(pick(_:)))
            b.tag = i
            b.isBordered = false
            b.refusesFirstResponder = true
            b.image = NSImage(systemSymbolName: item.1, accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 11, weight: .semibold))
            b.imagePosition = .imageLeading
            b.imageHugsTitle = true
            b.frame = NSRect(x: x, y: 4, width: item.3, height: 30)
            x += item.3
            addSubview(b)
            buttons.append(b)
        }
        select(.apps, animated: false)
    }
    required init?(coder: NSCoder) { fatalError() }

    @objc private func pick(_ b: NSButton) { onPick(Self.items[b.tag].0) }

    func select(_ m: Mode, animated: Bool) {
        mode = m
        for (b, item) in zip(buttons, Self.items) {
            let on = item.0 == m, color = on ? Look.paper : Look.soft
            b.attributedTitle = NSAttributedString(string: " " + item.2, attributes: [.font: Look.font(12.5, on ? .bold : .medium), .foregroundColor: color])
            b.contentTintColor = color
            b.setAccessibilityValue(on ? "선택됨" : "")
            guard on else { continue }
            if animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                NSAnimationContext.runAnimationGroup {
                    $0.duration = 0.2
                    $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.3, 1.3, 0.5, 1)
                    thumb.animator().frame = b.frame
                }
            } else { thumb.frame = b.frame }
        }
    }
}

/// 작은 글쇠.
final class KeyCap: NSView {
    var text = "" { didSet { needsDisplay = true } }
    static func width(_ s: String) -> CGFloat { max(20, ceil(attributed(s).size().width) + 12) }
    private static func attributed(_ s: String) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: Look.font(11, .semibold), .foregroundColor: Look.soft])
    }
    static func draw(_ s: String, in r: NSRect) {
        let p = NSBezierPath(roundedRect: r.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        Look.well.setFill()
        p.fill()
        Look.edge.setStroke()
        p.stroke()
        let t = attributed(s), size = t.size()
        t.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
    override func draw(_ dirtyRect: NSRect) { if !text.isEmpty { Self.draw(text, in: bounds) } }
}

/// 아래쪽 안내: 글쇠와 하는 일.
final class Hints: NSView {
    private var items: [(String, String)] = []
    func show(_ i: [(String, String)]) { items = i; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        for (key, label) in items {
            let w = KeyCap.width(key)
            KeyCap.draw(key, in: NSRect(x: x, y: (bounds.height - 20) / 2, width: w, height: 20))
            let t = NSAttributedString(string: label, attributes: [.font: Look.font(11.5), .foregroundColor: Look.soft])
            t.draw(at: NSPoint(x: x + w + 6, y: (bounds.height - t.size().height) / 2))
            x += w + 6 + ceil(t.size().width) + 16
        }
    }
}

/// 다람쥐의 말풍선. 할 말이 없으면 보이지 않는다.
final class Bubble: NSView {
    private let label = NSTextField(labelWithString: "")
    var text = "" { didSet { label.stringValue = text; isHidden = text.isEmpty; needsDisplay = true } }
    init() {
        super.init(frame: .zero)
        label.font = Look.font(12.5, .medium)
        label.textColor = Look.ink
        label.lineBreakMode = .byTruncatingTail
        addSubview(label)
        isHidden = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func fitting(_ limit: CGFloat) -> NSSize { NSSize(width: min(limit, ceil(label.intrinsicContentSize.width) + 40), height: 32) }
    override func layout() {
        super.layout()
        label.frame = NSRect(x: 13, y: 7, width: max(0, bounds.width - 32), height: 17)
    }
    override func draw(_ dirtyRect: NSRect) {
        let r = NSRect(x: 0.5, y: 0.5, width: bounds.width - 8, height: bounds.height - 1), y = r.midY
        let p = NSBezierPath()
        p.appendArc(withCenter: NSPoint(x: r.minX + 15, y: y), radius: 15, startAngle: 90, endAngle: 270)
        p.appendArc(withCenter: NSPoint(x: r.maxX - 15, y: y), radius: 15, startAngle: 270, endAngle: 340)
        p.line(to: NSPoint(x: bounds.width - 1, y: y - 1))
        p.appendArc(withCenter: NSPoint(x: r.maxX - 15, y: y), radius: 15, startAngle: 20, endAngle: 90)
        p.close()
        p.lineJoinStyle = .round
        Look.paper.setFill()
        p.fill()
        Look.edge.setStroke()
        p.stroke()
    }
}

// MARK: 목록

/// 고른 줄: 안쪽으로 들어간 둥근 바탕. 구역 이름은 칠하지 않는다.
final class RowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }   // 글자를 흰색으로 뒤집지 않는다
    override func drawSelection(in dirtyRect: NSRect) {
        Look.chosen.setFill()
        let r = NSRect(x: 4, y: bounds.height - Cell.height + 1, width: bounds.width - 8, height: Cell.height - 2)
        NSBezierPath(roundedRect: r, xRadius: 13, yRadius: 13).fill()
    }
}

/// 축 없는 작은 추이선. 오른쪽 끝이 지금이고, 값은 옆의 숫자로 읽는다.
final class Spark: NSView {
    var shape: [Double] = [] { didSet { needsDisplay = true } }
    override func draw(_ dirtyRect: NSRect) {
        guard shape.count > 1 else { return }
        let r = bounds.insetBy(dx: 3, dy: 3)
        let step = r.width / CGFloat(Usage.length - 1)
        let points = shape.enumerated().map { i, v in
            NSPoint(x: r.maxX - CGFloat(shape.count - 1 - i) * step, y: r.minY + CGFloat(min(max(v, 0), 1)) * r.height)
        }
        let line = NSBezierPath()
        line.move(to: points[0])
        points.dropFirst().forEach(line.line)
        let end = points[points.count - 1], area = line.copy() as! NSBezierPath
        area.line(to: NSPoint(x: end.x, y: 0))
        area.line(to: NSPoint(x: points[0].x, y: 0))
        area.close()
        NSGradient(starting: Look.accent.withAlphaComponent(0.04), ending: Look.accent.withAlphaComponent(0.26))?.draw(in: area, angle: 90)
        line.lineWidth = 1.5
        line.lineJoinStyle = .round
        line.lineCapStyle = .round
        Look.accent.withAlphaComponent(0.75).setStroke()
        line.stroke()
        Look.accent.setFill()
        NSBezierPath(ovalIn: NSRect(x: end.x - 2.2, y: end.y - 2.2, width: 4.4, height: 4.4)).fill()
    }
}

/// 세션 상태: 색, 아이콘, 글자로 함께 알린다.
private final class StateMark: NSView {
    var state = "" { didSet { needsDisplay = true } }
    static func style(_ s: String) -> (NSColor, String) {
        switch s {
        case "묻는 중": (Look.accent, "hand.raised.fill")
        case "끝남": (Look.moss, "checkmark")
        case "작업 중": (Look.sky, "hammer.fill")
        default: (Look.soft, "moon.zzz.fill")
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let (color, symbol) = Self.style(state)
        color.withAlphaComponent(0.16).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 9, yRadius: 9).fill()
        guard let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .bold).applying(.init(paletteColors: [color]))) else { return }
        i.draw(in: NSRect(x: bounds.midX - i.size.width / 2, y: bounds.midY - i.size.height / 2, width: i.size.width, height: i.size.height))
    }
}

final class Cell: NSTableCellView {
    static let height: CGFloat = 46, headerHeight: CGFloat = 26
    let icon = NSImageView()
    let header = NSTextField(labelWithString: "")
    let title = NSTextField(labelWithString: ""), subtitle = NSTextField(labelWithString: "")
    let dot = NSTextField(labelWithString: "●")   // 떠 있는 앱
    let key = KeyCap()
    private let mark = StateMark(), stateText = NSTextField(labelWithString: "")
    private let cpu = Spark(), memory = Spark()
    private let cpuText = NSTextField(labelWithString: ""), memoryText = NSTextField(labelWithString: "")
    var state: String? {
        didSet {
            mark.isHidden = state == nil
            stateText.isHidden = state == nil
            icon.isHidden = state != nil
            mark.state = state ?? ""
            stateText.stringValue = state ?? ""
            stateText.textColor = StateMark.style(state ?? "").0
        }
    }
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
            t.font = .monospacedDigitSystemFont(ofSize: 11.5, weight: .regular)
            t.textColor = Look.soft
            t.alignment = .right
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        icon.contentTintColor = Look.soft
        header.font = Look.font(11.5, .bold)
        header.textColor = Look.soft
        title.font = Look.font(14.5, .medium)
        subtitle.font = Look.font(11.5)
        subtitle.textColor = Look.soft
        for t in [title, subtitle] {
            t.lineBreakMode = .byTruncatingTail
            t.cell?.usesSingleLineMode = true
        }
        stateText.font = Look.font(11.5, .semibold)
        stateText.alignment = .right
        dot.font = .systemFont(ofSize: 6)
        dot.alignment = .center
        dot.textColor = Look.accent
        [header, icon, mark, title, subtitle, stateText, dot, key, cpu, memory, cpuText, memoryText].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let h = Self.height, w = bounds.width
        header.frame = NSRect(x: 16, y: h + 3, width: w - 32, height: 16)
        icon.frame = NSRect(x: 18, y: 8, width: 30, height: 30)
        mark.frame = icon.frame
        dot.frame = NSRect(x: 5, y: (h - 9) / 2, width: 12, height: 9)
        var x = w - 16
        let k: CGFloat = key.text.isEmpty ? 0 : KeyCap.width(key.text)
        key.frame = NSRect(x: x - k, y: (h - 20) / 2, width: k, height: 20)
        x -= 44   // 글쇠가 없는 줄도 숫자와 상태의 자리는 같다
        if usage != nil {
            for (view, width, height) in [(memoryText, 54, 15), (memory, 58, 24), (cpuText, 42, 15), (cpu, 58, 24)] as [(NSView, CGFloat, CGFloat)] {
                x -= width
                view.frame = NSRect(x: x, y: (h - height) / 2, width: width, height: height)
                if view === memory { x -= 12 }
            }
        } else if state != nil {
            x -= 56
            stateText.frame = NSRect(x: x, y: (h - 16) / 2, width: 56, height: 16)
        }
        let room = max(0, x - 60 - 12), two = !subtitle.stringValue.isEmpty
        title.frame = NSRect(x: 58, y: two ? 22 : (h - 19) / 2, width: room, height: 19)
        subtitle.frame = NSRect(x: 58, y: 6, width: room, height: 15)
    }
}
