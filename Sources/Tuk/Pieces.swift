import AppKit
import TukCore

/// 투명한 바탕. 유리 밖을 누르면 닫는다.
final class Stage: NSView {
    var onClick: () -> Void = {}
    var onMove: (NSPoint) -> Void = { _ in }
    override func mouseDown(with event: NSEvent) { onClick() }
    override func mouseMoved(with event: NSEvent) { onMove(convert(event.locationInWindow, from: nil)) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self))
    }
}

/// 유리판을 담는 자리. 판 위를 눌러도 닫히지 않는다.
final class Slate: NSView {
    override func mouseDown(with event: NSEvent) {}
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// 왼쪽에 따로 떠 있는 작은 유리판: 탭과 전체 사용량.
@MainActor final class Rail: NSView {
    private static let items: [(Mode, String, String)] = [(.apps, "square.grid.2x2.fill", "앱"), (.places, "point.3.connected.trianglepath.dotted", "세션·탭"),
                                                          (.clips, "doc.on.clipboard.fill", "클립보드"), (.terminal, "terminal.fill", "터미널")]
    var onPick: (Mode) -> Void = { _ in }
    /// 이 컴퓨터 전체에 대한 비율(0…1).
    var load = Load() { didSet { gauges.needsDisplay = true } }

    private final class Face: NSView {
        var paint: (NSRect) -> Void = { _ in }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
        override func draw(_ dirtyRect: NSRect) { paint(bounds) }
    }
    let glass = Glass(radius: 10, lift: 12, tint: 0.76)
    private let thumb = NSView(), gauges = Face()
    private var buttons: [NSButton] = [], faces: [Face] = []
    private var mode = Mode.apps
    private let step: CGFloat = 68

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        thumb.wantsLayer = true
        thumb.layer?.backgroundColor = Look.pink.withAlphaComponent(0.34).cgColor
        thumb.layer?.cornerRadius = 6
        thumb.layer?.cornerCurve = .continuous
        [glass, thumb].forEach(addSubview)
        for (i, item) in Self.items.enumerated() {
            let b = NSButton(title: "", target: self, action: #selector(pick(_:)))
            b.tag = i
            b.isBordered = false
            b.isTransparent = true
            b.refusesFirstResponder = true
            b.setAccessibilityLabel(item.2)
            let f = Face()
            f.paint = { [unowned self] r in
                let on = self.mode == item.0
                Look.symbol(item.1, 19, on ? Look.ink : Look.soft.withAlphaComponent(0.85))?.draw(centeredAt: NSPoint(x: r.midX, y: r.midY + 9))
                let t = Look.text(item.2, Look.font(Look.tiny), on ? Look.ink : Look.soft)
                t.draw(at: NSPoint(x: r.midX - t.size().width / 2, y: 8))
            }
            buttons.append(b)
            faces.append(f)
            f.bloom(Look.pink, 6, 0.7)
            addSubview(f)
            addSubview(b)
        }
        gauges.paint = { [unowned self] in self.paintGauges($0) }
        addSubview(gauges)
        gauges.bloom(Look.cyan, 6, 0.75)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func mouseDown(with event: NSEvent) {}
    @objc private func pick(_ b: NSButton) { onPick(Self.items[b.tag].0) }

    private func slot(_ i: Int) -> NSRect { NSRect(x: 8, y: bounds.height - 8 - CGFloat(i + 1) * step + 4, width: bounds.width - 16, height: step - 4) }
    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        glass.frame = bounds
        thumb.frame = slot(Self.items.firstIndex { $0.0 == mode }!)
        for i in buttons.indices { buttons[i].frame = slot(i); faces[i].frame = slot(i) }
        gauges.frame = NSRect(x: 0, y: 8, width: bounds.width, height: 136)
    }

    func select(_ m: Mode, animated: Bool) {
        mode = m
        faces.forEach { $0.needsDisplay = true }
        for (b, item) in zip(buttons, Self.items) { b.setAccessibilityValue(item.0 == m ? "선택됨" : "") }
        guard !bounds.isEmpty else { return }
        let r = slot(Self.items.firstIndex { $0.0 == m }!)
        guard animated && !Look.still else { thumb.frame = r; return }
        NSAnimationContext.runAnimationGroup {
            $0.duration = 0.18
            $0.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
            thumb.animator().frame = r
        }
    }

    /// 뒤쪽 판이라 앞의 것보다 조금만, 반대로 움직인다.
    func drift(_ p: CGPoint) { layer?.sublayerTransform = CATransform3DMakeTranslation(-p.x * 4, -p.y * 4, 0) }
    func arrive() {
        guard !Look.still else { return }
        let a = CABasicAnimation(keyPath: "sublayerTransform.translation.x")
        a.fromValue = 26
        a.toValue = 0
        a.duration = 0.34
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer?.add(a, forKey: "arrive")
    }

    private func paintGauges(_ r: NSRect) {
        for (i, (name, value)) in [("메모리", load.memory), ("CPU", load.cpu)].enumerated() {
            let v = min(max(value, 0), 1), c = NSPoint(x: r.midX, y: 40 + CGFloat(i) * 66)
            let level = i == 1 ? (v > 0.9 ? 2 : 1) : load.pressure
            let color = level >= 4 ? Look.red : level >= 2 ? Look.orange : Look.cyan
            // 아래가 트인 둥근 눈금
            for (end, shade) in [(1.0, NSColor.white.withAlphaComponent(0.14)), (v, color)] where end > 0.005 {
                let arc = NSBezierPath()
                arc.appendArc(withCenter: c, radius: 19, startAngle: 225, endAngle: 225 - 270 * end, clockwise: true)
                arc.lineWidth = 3.5
                arc.lineCapStyle = .round
                shade.setStroke()
                arc.stroke()
            }
            let n = Look.text("\(Int((v * 100).rounded()))", Look.font(14, bold: true), Look.ink), t = Look.text(name, Look.font(Look.tiny), Look.soft)
            n.draw(at: NSPoint(x: c.x - n.size().width / 2, y: c.y - n.size().height / 2))
            t.draw(at: NSPoint(x: c.x - t.size().width / 2, y: c.y - 33))
        }
    }
}

/// 작은 글쇠.
final class KeyCap: NSView {
    var text = "" { didSet { needsDisplay = true } }
    private static let font = Look.font(Look.tiny)
    static func width(_ s: String) -> CGFloat { max(22, ceil(Look.text(s, font, Look.soft).size().width) + 12) }
    static func draw(_ s: String, in r: NSRect) {
        NSColor.white.withAlphaComponent(0.13).setFill()
        NSBezierPath(roundedRect: r, xRadius: 3, yRadius: 3).fill()
        let t = Look.text(s, font, Look.soft), size = t.size()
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
            KeyCap.draw(key, in: NSRect(x: x, y: (bounds.height - 22) / 2, width: w, height: 19))
            let t = Look.text(label, Look.font(Look.small), Look.soft)
            t.draw(at: NSPoint(x: x + w + 6, y: (bounds.height - t.size().height) / 2))
            x += w + 6 + ceil(t.size().width) + 16
        }
    }
}

/// 창 위에 따로 뜨는 알림 알약. 알릴 것이 없으면 보이지 않는다.
@MainActor final class Notice: NSView {
    private let glass = Glass(radius: 8, lift: 9, tint: 0.8), icon = NSImageView(), label = BeamLabel()
    init() {
        super.init(frame: .zero)
        isHidden = true
        label.font = Look.font(Look.small)
        label.textColor = Look.ink
        label.lineBreakMode = .byTruncatingTail
        [glass, icon, label].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func show(_ symbol: String, _ text: String, _ color: NSColor) {
        isHidden = text.isEmpty
        guard !text.isEmpty else { return }
        icon.image = Look.symbol(symbol, 13, color, .semibold)
        if label.stringValue != text { label.stringValue = text; needsLayout = true }
    }
    override func layout() {
        super.layout()
        let w = min(ceil(Look.text(label.stringValue, Look.font(Look.small), Look.ink).size().width) + 8, bounds.width - 54)
        glass.frame = NSRect(x: 0, y: 0, width: w + 54, height: bounds.height)
        icon.frame = NSRect(x: 13, y: (bounds.height - 18) / 2, width: 20, height: 18)
        label.frame = NSRect(x: 39, y: (bounds.height - 22) / 2, width: w, height: 19)
    }
}

// MARK: 목록

/// 고른 줄에서 멀수록 작고 흐려져 뒤로 물러난다. 고른 줄은 제 크기라 글자가 또렷하다.
final class RowView: NSTableRowView {
    override var isEmphasized: Bool { get { false } set {} }
    override var interiorBackgroundStyle: NSView.BackgroundStyle { isSelected ? .emphasized : .normal }
    override func drawBackground(in dirtyRect: NSRect) {}
    override func drawSelection(in dirtyRect: NSRect) {}
    private var away = -1

    func recede(_ steps: Int, animated: Bool) {
        guard steps != away else { return }
        let first = away < 0
        away = steps
        wantsLayer = true
        let d = CGFloat(min(steps, 9)), s = steps == 0 ? 1 : 0.985 - 0.010 * d, fade = steps == 0 ? 1 : max(0.74, 0.97 - 0.035 * d)
        let to = CATransform3D.scale(s, about: CGPoint(x: bounds.midX, y: bounds.midY))
        if let layer, animated, !first, !Look.still {
            let a = CABasicAnimation(keyPath: "sublayerTransform")
            a.fromValue = NSValue(caTransform3D: layer.presentation()?.sublayerTransform ?? layer.sublayerTransform)
            a.duration = 0.2
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            layer.add(a, forKey: "recede")
        }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        layer?.sublayerTransform = to
        CATransaction.commit()
        alphaValue = fade
    }
    override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        let d = away
        if d >= 0 { away = -1; recede(d, animated: false) }   // 크기가 바뀌면 가운데도 바뀐다
    }
}

/// 축 없는 작은 추이. 오른쪽 끝이 지금이고, 값은 옆의 숫자로 읽는다.
final class Spark: NSView {
    var shape: [Double] = [] { didSet { needsDisplay = true } }
    var lit = false { didSet { if lit != oldValue { needsDisplay = true } } }
    override func draw(_ dirtyRect: NSRect) {
        guard shape.count > 1 else { return }
        let color = lit ? Look.rgb(0xFFE0B0) : Look.cyan.withAlphaComponent(0.85), r = bounds.insetBy(dx: 3, dy: 3)
        let step = r.width / CGFloat(Usage.length - 1), line = NSBezierPath()
        var last = NSPoint.zero, first = NSPoint.zero
        for (i, v) in shape.enumerated() {
            last = NSPoint(x: r.maxX - CGFloat(shape.count - 1 - i) * step, y: r.minY + 1 + CGFloat(min(max(v, 0), 1)) * (r.height - 1))
            if i == 0 { line.move(to: last); first = last } else { line.line(to: last) }
        }
        if let area = line.copy() as? NSBezierPath {
            area.line(to: NSPoint(x: last.x, y: r.minY))
            area.line(to: NSPoint(x: first.x, y: r.minY))
            area.close()
            NSGradient(starting: color.withAlphaComponent(0.3), ending: color.withAlphaComponent(0))?.draw(in: area, angle: -90)
        }
        line.lineWidth = 1.4
        line.lineJoinStyle = .round
        color.setStroke()
        line.stroke()
        color.setFill()
        NSBezierPath(ovalIn: NSRect(x: last.x - 2, y: last.y - 2, width: 4, height: 4)).fill()
    }
}

/// 세션 상태: 색, 아이콘, 글자로 함께 알린다.
private final class StateMark: NSView {
    var state = "" { didSet { needsDisplay = true } }
    static func style(_ s: String) -> (NSColor, String) {
        switch s {
        case "묻는 중": (Look.red, "exclamationmark")
        case "끝남": (Look.ink, "checkmark")
        case "작업 중": (Look.orange, "waveform.path.ecg")
        default: (Look.soft, "pause.fill")
        }
    }
    override func draw(_ dirtyRect: NSRect) {
        let (color, symbol) = Self.style(state)
        color.withAlphaComponent(0.18).setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 4, yRadius: 4).fill()
        Look.symbol(symbol, 13, color, .bold)?.draw(centeredAt: NSPoint(x: bounds.midX, y: bounds.midY))
    }
}

final class Cell: NSTableCellView {
    static let height: CGFloat = 48, headerHeight: CGFloat = 28
    let icon = NSImageView()
    let header = BeamLabel()
    let title = BeamLabel(), subtitle = BeamLabel()
    var dim = false   // 떠 있지 않은 앱
    let key = KeyCap()
    private let mark = StateMark(), stateText = BeamLabel()
    private let cpu = Spark(), memory = Spark()
    private let cpuText = BeamLabel(), memoryText = BeamLabel()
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
    func restyle() {
        let on = backgroundStyle == .emphasized
        title.textColor = on || !dim ? Look.ink : Look.soft
        [subtitle, cpuText, memoryText].forEach { $0.textColor = on ? Look.ink : Look.soft }
        stateText.textColor = StateMark.style(state ?? "").0
        icon.contentTintColor = Look.soft
        [cpu, memory].forEach { $0.lit = on }
        bloom(on ? Look.rgb(0xFFB070) : Look.violet, on ? 7 : 5, on ? 0.9 : 0.85)
    }
    override init(frame: NSRect) {
        super.init(frame: frame)
        for t in [cpuText, memoryText] {
            t.font = Look.font(Look.small)
            t.alignment = .right
        }
        icon.imageScaling = .scaleProportionallyUpOrDown
        title.font = Look.font(Look.name)
        title.split = 0.8
        header.font = Look.font(Look.small)
        header.textColor = Look.ink
        subtitle.font = Look.font(Look.small)
        for t in [title, subtitle] { t.lineBreakMode = .byTruncatingTail }   // usesSingleLineMode 는 시스템 글꼴의 줄 높이로 놓아 글자가 위로 뜬다
        stateText.font = Look.font(Look.small)
        stateText.alignment = .right
        [header, icon, mark, title, subtitle, stateText, key, cpu, memory, cpuText, memoryText].forEach(addSubview)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layout() {
        super.layout()
        let h = Self.height, w = bounds.width
        header.frame = NSRect(x: 18, y: h + 3, width: w - 36, height: 19)
        icon.frame = NSRect(x: 18, y: 8, width: 32, height: 32)
        mark.frame = icon.frame
        var x = w - 18
        let k: CGFloat = key.text.isEmpty ? 0 : KeyCap.width(key.text)
        key.frame = NSRect(x: x - k, y: (h - 19) / 2, width: k, height: 19)
        x -= 46   // 글쇠가 없는 줄도 숫자와 상태의 자리는 같다
        if usage != nil {
            for (view, width, height) in [(memoryText, 60, 19), (memory, 58, 26), (cpuText, 44, 19), (cpu, 58, 26)] as [(NSView, CGFloat, CGFloat)] {
                x -= width
                view.frame = NSRect(x: x, y: (h - height) / 2 - (view is Spark ? 0 : 1.5), width: width, height: height)
                if view === memory { x -= 12 }
            }
        } else if state != nil {
            x -= 56
            stateText.frame = NSRect(x: x, y: (h - 22) / 2, width: 56, height: 19)
        }
        let room = max(0, x - 62 - 12), two = !subtitle.stringValue.isEmpty
        title.frame = NSRect(x: 62, y: two ? 20 : (h - 26) / 2, width: room, height: 24)
        subtitle.frame = NSRect(x: 62, y: 4, width: room, height: 19)
    }
}
