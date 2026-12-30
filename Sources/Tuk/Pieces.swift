import AppKit
import TukCore

/// 투명한 바탕. 카드 밖을 누르면 닫는다.
final class Stage: NSView {
    var onClick: () -> Void = {}
    override func mouseDown(with event: NSEvent) { onClick() }
}

/// 창의 바탕: 잘린 모서리, 옅은 격자, 테두리.
@MainActor final class Frame: NSView {
    static let top: CGFloat = 16, bottom: CGFloat = 28, rail: CGFloat = 96
    private let ghosts = [Look.cyan, Look.red].map { c -> CAShapeLayer in
        let l = CAShapeLayer()
        l.fillColor = c.withAlphaComponent(0.16).cgColor
        l.strokeColor = c.cgColor
        l.lineWidth = 1.5
        l.opacity = 0
        return l
    }
    private let trace = CAShapeLayer(), sweep = CALayer()

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        trace.fillColor = nil
        trace.strokeColor = Look.yellow.cgColor
        trace.lineWidth = 2
        sweep.backgroundColor = Look.cyan.withAlphaComponent(0.5).cgColor
        for l in ghosts + [trace, sweep] { l.opacity = 0; l.zPosition = 10; layer?.addSublayer(l) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {}

    private var shape: NSBezierPath { Look.slab(bounds.insetBy(dx: 0.5, dy: 0.5), top: Self.top, bottom: Self.bottom) }

    override func layout() {
        super.layout()
        let path = shape.cgPath
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.6
        layer?.shadowRadius = 20
        layer?.shadowOffset = CGSize(width: 0, height: -10)
        layer?.shadowPath = path
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in ghosts + [trace] { l.frame = bounds; l.path = path }
        sweep.frame = NSRect(x: 0, y: bounds.height, width: bounds.width, height: 2)
        CATransaction.commit()
    }

    override func draw(_ dirtyRect: NSRect) {
        let p = shape
        Look.paper.setFill()
        p.fill()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        Look.cyan.withAlphaComponent(0.07).setFill()
        for x in stride(from: Self.rail + 12, to: bounds.width, by: 24) {
            for y in stride(from: 12, to: bounds.height, by: 24) { NSRect(x: x, y: y, width: 1.5, height: 1.5).fill() }
        }
        Look.well.setFill()
        NSRect(x: 0, y: 0, width: Self.rail, height: bounds.height).fill()
        Look.edge.setFill()
        NSRect(x: Self.rail, y: 0, width: 1, height: bounds.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        Look.edge.setStroke()
        p.stroke()
        // 귀퉁이 표시
        let w = bounds.width, h = bounds.height, marks = NSBezierPath()
        marks.move(to: NSPoint(x: w - 46, y: h - 1)); marks.line(to: NSPoint(x: w - 1, y: h - 1)); marks.line(to: NSPoint(x: w - 1, y: h - 26))
        marks.move(to: NSPoint(x: w - 1, y: Self.bottom + 14)); marks.line(to: NSPoint(x: w - 1, y: Self.bottom)); marks.line(to: NSPoint(x: w - Self.bottom, y: 1)); marks.line(to: NSPoint(x: w - Self.bottom - 60, y: 1))
        marks.lineWidth = 2
        Look.yellow.setStroke()
        marks.stroke()
    }

    /// 켜질 때 한 번: 색이 어긋났다 붙고, 테두리가 그려지고, 주사선이 지나간다. 글자는 처음부터 읽힌다.
    func boot() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        func add(_ l: CALayer, _ key: String, _ values: [Any], _ seconds: Double, step: Bool = false) {
            let a = CAKeyframeAnimation(keyPath: key)
            a.values = values
            a.duration = seconds
            a.calculationMode = step ? .discrete : .linear
            l.add(a, forKey: key)
        }
        for (l, s) in zip(ghosts, [-1.0, 1.0]) {
            add(l, "transform.translation.x", [14 * s, -6 * s, 9 * s, 3 * s, 0], 0.2, step: true)
            add(l, "opacity", [1, 0.5, 0.9, 0.4, 0], 0.2, step: true)
        }
        add(trace, "strokeEnd", [0, 1, 1], 0.34)
        add(trace, "opacity", [1, 1, 0], 0.34)
        add(sweep, "transform.translation.y", [0, -bounds.height], 0.3)
        add(sweep, "opacity", [0.9, 0], 0.3)
    }
}

/// 네모난 칸 하나.
final class Card: NSView {
    private let fill: NSColor, edge: NSColor?, cut: CGFloat
    init(fill: NSColor, edge: NSColor?, cut: CGFloat) {
        (self.fill, self.edge, self.cut) = (fill, edge, cut)
        super.init(frame: .zero)
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let p = Look.slab(bounds.insetBy(dx: 0.5, dy: 0.5), bottom: cut)
        fill.setFill()
        p.fill()
        if let edge { edge.setStroke(); p.stroke() }
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 왼쪽의 세로 탭과 전체 사용량.
@MainActor final class Rail: NSView {
    private static let items: [(Mode, String, String)] = [(.apps, "起動", "앱"), (.places, "接続", "세션·탭"), (.clips, "記憶", "클립보드"), (.terminal, "端末", "터미널")]
    var onPick: (Mode) -> Void = { _ in }
    /// 이 컴퓨터 전체에 대한 비율(0…1).
    var load = Load() { didSet { gauges.needsDisplay = true } }

    private final class Face: NSView {
        var paint: (NSRect) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) { paint(bounds) }
    }
    private let thumb = Card(fill: Look.yellow, edge: nil, cut: 12), gauges = Face()
    private var buttons: [NSButton] = [], faces: [Face] = []
    private var mode = Mode.apps
    private let step: CGFloat = 74

    init() {
        super.init(frame: .zero)
        thumb.layer?.masksToBounds = false
        thumb.layer?.shadowColor = Look.yellow.cgColor
        thumb.layer?.shadowOpacity = 0.55
        thumb.layer?.shadowRadius = 9
        thumb.layer?.shadowOffset = .zero
        addSubview(thumb)
        for (i, item) in Self.items.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(pick(_:)))
            b.tag = i
            b.isBordered = false
            b.isTransparent = true
            b.refusesFirstResponder = true
            b.setAccessibilityLabel(item.2)
            let f = Face()
            f.wantsLayer = true
            f.paint = { [unowned self] r in
                let on = self.mode == item.0
                let k = Look.text(item.1, Look.kanji(23), on ? Look.black : Look.ink.withAlphaComponent(0.8), kern: 1)
                let t = Look.text(item.2, Look.font(11.5, on ? .bold : .medium), on ? Look.black : Look.soft)
                if on { k.draw(at: NSPoint(x: 12, y: 25)) } else { Look.glow(k, at: NSPoint(x: 12, y: 25), Look.cyan.withAlphaComponent(0.4), blur: 5, split: 0.9) }
                t.draw(at: NSPoint(x: 13, y: 9))
            }
            buttons.append(b)
            faces.append(f)
            addSubview(f)
            addSubview(b)
        }
        gauges.paint = { [unowned self] in self.paintGauges($0) }
        addSubview(gauges)
    }
    required init?(coder: NSCoder) { fatalError() }
    @objc private func pick(_ b: NSButton) { onPick(Self.items[b.tag].0) }

    private func slot(_ i: Int) -> NSRect { NSRect(x: 8, y: bounds.height - 24 - CGFloat(i + 1) * step + 8, width: bounds.width - 16, height: step - 8) }
    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        thumb.frame = slot(Self.items.firstIndex { $0.0 == mode }!)
        for i in buttons.indices { buttons[i].frame = slot(i); faces[i].frame = slot(i) }
        gauges.frame = NSRect(x: 8, y: 14, width: bounds.width - 16, height: 152)
    }

    func select(_ m: Mode, animated: Bool) {
        mode = m
        faces.forEach { $0.needsDisplay = true }
        for (b, item) in zip(buttons, Self.items) { b.setAccessibilityValue(item.0 == m ? "선택됨" : "") }
        guard !bounds.isEmpty else { return }
        let r = slot(Self.items.firstIndex { $0.0 == m }!)
        guard animated && !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { thumb.frame = r; return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.12
            $0.timingFunction = CAMediaTimingFunction(name: .easeOut)
            thumb.animator().frame = r
        }
    }

    private func paintGauges(_ r: NSRect) {
        for (i, (name, value)) in [("CPU", load.cpu), ("MEM", load.memory)].enumerated() {
            let x = CGFloat(i) * 42 + 4, v = min(max(value, 0), 1)
            let level = i == 0 ? (v > 0.9 ? 4 : 1) : load.pressure
            let color = level >= 4 ? Look.red : level >= 2 ? Look.yellow : Look.cyan
            Look.text(name, Look.mono(9.5, .semibold), Look.soft).draw(at: NSPoint(x: x, y: 0))
            Look.text("\(Int((v * 100).rounded()))", Look.mono(13, .bold), color).glow(at: NSPoint(x: x, y: 13), color)
            for n in 0..<20 {
                (Double(n) < (v * 20).rounded() ? color : Look.edge).setFill()
                NSRect(x: x, y: 36 + CGFloat(n) * 5.6, width: n % 5 == 0 ? 28 : 22, height: 3).fill()
            }
        }
    }
}

/// 작은 글쇠.
final class KeyCap: NSView {
    var text = "" { didSet { needsDisplay = true } }
    var onYellow = false { didSet { if onYellow != oldValue { needsDisplay = true } } }
    static func width(_ s: String) -> CGFloat { max(20, ceil(Look.text(s, NSFont.systemFont(ofSize: 11, weight: .semibold), Look.soft).size().width) + 10) }
    static func draw(_ s: String, in r: NSRect, _ color: NSColor, _ edge: NSColor) {
        edge.setStroke()
        Look.slab(r.insetBy(dx: 0.5, dy: 0.5), bottom: 5).stroke()
        let t = Look.text(s, NSFont.systemFont(ofSize: 11, weight: .semibold), color), size = t.size()
        t.draw(at: NSPoint(x: r.midX - size.width / 2, y: r.midY - size.height / 2))
    }
    override func draw(_ dirtyRect: NSRect) {
        if !text.isEmpty { Self.draw(text, in: bounds, onYellow ? Look.black : Look.soft, onYellow ? Look.black : Look.edge) }
    }
}

/// 아래쪽 안내: 글쇠와 하는 일.
final class Hints: NSView {
    private var items: [(String, String)] = []
    func show(_ i: [(String, String)]) { items = i; needsDisplay = true }
    override func draw(_ dirtyRect: NSRect) {
        var x: CGFloat = 0
        for (key, label) in items {
            let w = KeyCap.width(key)
            KeyCap.draw(key, in: NSRect(x: x, y: (bounds.height - 18) / 2, width: w, height: 18), Look.cyan, Look.edge)
            let t = Look.text(label, Look.font(11.5), Look.soft)
            t.draw(at: NSPoint(x: x + w + 6, y: (bounds.height - t.size().height) / 2))
            x += w + 6 + ceil(t.size().width) + 14
        }
    }
}

/// 창 위에 붙는 알림 띠. 알릴 것이 없으면 보이지 않는다.
final class Notice: NSView {
    private(set) var text = "", head = "", color = Look.cyan
    func show(_ head: String, _ text: String, _ color: NSColor) {
        guard (head, text) != (self.head, self.text) else { return }
        (self.head, self.text, self.color) = (head, text, color)
        isHidden = text.isEmpty
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        stripes.fillColor = color.cgColor
        let w = ceil(Look.text(head, Look.kanji(14), Look.black, kern: 2).size().width) + 20
        slot.frame = CGRect(x: w + 5, y: 1, width: 62, height: 28)
        CATransaction.commit()
        flow()
        needsDisplay = true
    }
    private let slot = CALayer(), stripes = CAShapeLayer()
    init() {
        super.init(frame: .zero)
        isHidden = true
        wantsLayer = true
        slot.masksToBounds = true
        slot.addSublayer(stripes)
        layer?.addSublayer(slot)
        let p = CGMutablePath()
        for i in -2..<8 {
            let x = CGFloat(i) * 11
            p.addLines(between: [CGPoint(x: x, y: 0), CGPoint(x: x + 6, y: 0), CGPoint(x: x + 16, y: 30), CGPoint(x: x + 10, y: 30)])
            p.closeSubpath()
        }
        stripes.path = p
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    /// 빗금이 한 칸씩 흐른다.
    private func flow() {
        stripes.removeAllAnimations()
        guard !isHidden, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CABasicAnimation(keyPath: "transform.translation.x")
        a.fromValue = 0
        a.toValue = 11
        a.duration = head == "警告" ? 0.6 : 1.4
        a.repeatCount = .infinity
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
        stripes.add(a, forKey: "flow")
    }
    func roll(_ on: Bool) { if on { flow() } else { stripes.removeAllAnimations() } }
    override func draw(_ dirtyRect: NSRect) {
        let r = bounds.insetBy(dx: 0.5, dy: 0.5), p = Look.slab(r, bottom: 10)
        Look.paper.setFill()
        p.fill()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        color.setFill()
        let label = Look.text(head, Look.kanji(14), Look.black, kern: 2), w = ceil(label.size().width) + 20
        NSRect(x: 0, y: 0, width: w, height: bounds.height).fill()
        NSGraphicsContext.restoreGraphicsState()
        color.setStroke()
        p.stroke()
        label.draw(at: NSPoint(x: 11, y: (bounds.height - label.size().height) / 2))
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        let t = NSMutableAttributedString(attributedString: Look.text(text, Look.font(13.5, .semibold), color))
        t.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: t.length))
        t.draw(in: NSRect(x: w + 76, y: (bounds.height - 18) / 2, width: bounds.width - w - 92, height: 18))
    }
}

// MARK: 목록

/// 고른 줄은 노란 판. 줄 사이에는 가는 선. 구역 이름은 칠하지 않는다.
final class RowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }
    private var body: NSRect { NSRect(x: 4, y: bounds.height - Cell.height, width: bounds.width - 8, height: Cell.height) }
    private var beam: CAGradientLayer?
    override var isSelected: Bool { didSet { if isSelected != oldValue { shine() } } }
    override func layout() { super.layout(); beam?.frame = NSRect(x: -120, y: body.minY + 1, width: 90, height: body.height - 2) }
    /// 고른 줄 위로 이따금 빛이 지나간다.
    private func shine() {
        beam?.removeFromSuperlayer()
        beam = nil
        guard isSelected, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        wantsLayer = true
        clipsToBounds = true
        let l = CAGradientLayer()
        l.colors = [0, 0.55, 0].map { NSColor.white.withAlphaComponent($0).cgColor }
        l.startPoint = CGPoint(x: 0, y: 0.35)
        l.endPoint = CGPoint(x: 1, y: 0.65)
        l.frame = NSRect(x: -120, y: body.minY + 1, width: 90, height: body.height - 2)
        let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
        a.values = [0, 0, 1000]
        a.keyTimes = [0, 0.7, 1]
        a.duration = 3.6
        a.repeatCount = .infinity
        a.isRemovedOnCompletion = false
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 24, maximum: 60, preferred: 60)
        l.add(a, forKey: "beam")
        layer?.addSublayer(l)
        beam = l
    }
    override func drawBackground(in dirtyRect: NSRect) {
        Look.edge.withAlphaComponent(0.55).setFill()
        NSRect(x: body.minX, y: body.maxY - 1, width: body.width, height: 1).fill()
    }
    override func drawSelection(in dirtyRect: NSRect) {
        Look.yellow.setFill()
        Look.slab(body.insetBy(dx: 0, dy: 1), bottom: 13, flipped: true).fill()
    }
}

/// 축 없는 작은 추이. 오른쪽 끝이 지금이고, 값은 옆의 숫자로 읽는다.
final class Spark: NSView {
    var shape: [Double] = [] { didSet { needsDisplay = true } }
    var onYellow = false { didSet { if onYellow != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        guard shape.count > 1 else { return }
        let color = onYellow ? Look.black : Look.cyan, r = bounds.insetBy(dx: 2, dy: 3)
        color.withAlphaComponent(onYellow ? 0.35 : 0.25).setFill()
        NSRect(x: r.minX, y: r.minY - 1, width: r.width, height: 1).fill()
        let step = r.width / CGFloat(Usage.length - 1), line = NSBezierPath()
        var last = NSPoint.zero
        for (i, v) in shape.enumerated() {
            last = NSPoint(x: r.maxX - CGFloat(shape.count - 1 - i) * step, y: r.minY + 1 + CGFloat(min(max(v, 0), 1)) * (r.height - 1))
            if i == 0 { line.move(to: last) } else { line.line(to: last) }
        }
        line.lineWidth = 1.25
        color.setStroke()
        line.stroke()
        color.setFill()
        NSRect(x: last.x - 1.5, y: last.y - 3, width: 3, height: 6).fill()
    }
}

/// 세션 상태: 색, 아이콘, 글자로 함께 알린다.
private final class StateMark: NSView {
    var state = "" { didSet { needsDisplay = true } }
    var onYellow = false { didSet { if onYellow != oldValue { needsDisplay = true } } }
    static func style(_ s: String) -> (NSColor, String) {
        switch s {
        case "묻는 중": (Look.red, "exclamationmark")
        case "끝남": (Look.cyan, "checkmark")
        case "작업 중": (Look.yellow, "waveform.path.ecg")
        default: (Look.soft, "pause.fill")
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let (base, symbol) = Self.style(state), color = onYellow ? Look.black : base
        color.withAlphaComponent(0.1).setFill()
        color.withAlphaComponent(0.7).setStroke()
        let p = Look.slab(bounds.insetBy(dx: 0.5, dy: 0.5), bottom: 8)
        p.fill()
        p.stroke()
        guard let i = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: 13, weight: .bold).applying(.init(paletteColors: [color]))) else { return }
        i.draw(in: NSRect(x: bounds.midX - i.size.width / 2, y: bounds.midY - i.size.height / 2, width: i.size.width, height: i.size.height))
    }
}

final class Cell: NSTableCellView {
    static let height: CGFloat = 44, headerHeight: CGFloat = 28
    let icon = NSImageView()
    let header = NSTextField(labelWithString: "")
    let title = NSTextField(labelWithString: ""), subtitle = NSTextField(labelWithString: "")
    var dim = false   // 떠 있지 않은 앱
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
    override var backgroundStyle: NSView.BackgroundStyle { didSet { if backgroundStyle != oldValue { restyle() } } }
    /// 노란 판 위에서는 모두 검게.
    func restyle() {
        let on = backgroundStyle == .emphasized
        title.textColor = on ? Look.black : dim ? Look.soft : Look.ink
        [subtitle, cpuText, memoryText].forEach { $0.textColor = on ? Look.black : Look.soft }
        stateText.textColor = on ? Look.black : StateMark.style(state ?? "").0
        icon.contentTintColor = on ? Look.black : Look.soft
        [cpu, memory].forEach { $0.onYellow = on }
        key.onYellow = on
        mark.onYellow = on
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        for t in [cpuText, memoryText] {
            t.font = Look.mono(11)
            t.alignment = .right
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        header.font = Look.font(11.5, .bold)
        header.textColor = Look.cyan
        title.font = Look.font(15.5, .semibold)
        subtitle.font = Look.font(11.5)
        for t in [title, subtitle] {
            t.lineBreakMode = .byTruncatingTail
            t.cell?.usesSingleLineMode = true
        }
        stateText.font = Look.font(11.5, .semibold)
        stateText.alignment = .right
        [header, icon, mark, title, subtitle, stateText, key, cpu, memory, cpuText, memoryText].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let h = Self.height, w = bounds.width
        header.frame = NSRect(x: 16, y: h + 5, width: w - 32, height: 16)
        icon.frame = NSRect(x: 18, y: 7, width: 30, height: 30)
        mark.frame = icon.frame
        var x = w - 16
        let k: CGFloat = key.text.isEmpty ? 0 : KeyCap.width(key.text)
        key.frame = NSRect(x: x - k, y: (h - 18) / 2, width: k, height: 18)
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
        title.frame = NSRect(x: 58, y: two ? 21 : (h - 19) / 2, width: room, height: 19)
        subtitle.frame = NSRect(x: 58, y: 5, width: room, height: 15)
    }
}

private extension NSAttributedString {
    func glow(at p: NSPoint, _ color: NSColor) { Look.glow(self, at: p, color) }
}
