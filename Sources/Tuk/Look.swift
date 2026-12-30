import AppKit

/// 색과 글꼴. 늘 어둡고, 모든 것은 빛이다. 뜨거운 빛(주황→자홍)은 고른 것에만, 찬 빛(청록)은 가장자리에만 쓴다.
enum Look {
    static let glass = rgb(0x0A0714), ink = rgb(0xFFF4EC), soft = rgb(0xC9BEDC)
    static let orange = rgb(0xFF8A3C), pink = rgb(0xFF2F87), violet = rgb(0x7A35FF), cyan = rgb(0x2BE8DC), red = rgb(0xFF5A5F)

    static func rgb(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    /// 글씨는 네 크기뿐이다: 입력, 이름, 곁들이는 말, 글쇠.
    static let large: CGFloat = 28, name: CGFloat = 16, small: CGFloat = 12.5, tiny: CGFloat = 11.5
    /// 영문과 숫자는 Chakra Petch, 한글은 Orbit. 앱 안에 들어 있고, 없으면 시스템 글꼴을 쓴다.
    /// Orbit 은 굵기가 하나라 굵은 글씨는 숫자에만 쓴다.
    static func font(_ size: CGFloat, bold: Bool = false) -> NSFont {
        _ = loaded
        guard let base = NSFont(name: "ChakraPetch-\(bold ? "SemiBold" : "Regular")", size: size) else { return .monospacedDigitSystemFont(ofSize: size, weight: bold ? .semibold : .regular) }
        let korean = NSFontDescriptor(fontAttributes: [.name: "Orbit-Regular"])
        return NSFont(descriptor: base.fontDescriptor.addingAttributes([.cascadeList: [korean]]), size: size) ?? base
    }
    private static let loaded: Void = {
        let files = Bundle.main.urls(forResourcesWithExtension: "ttf", subdirectory: "Fonts") ?? []
        CTFontManagerRegisterFontURLs(files as CFArray, .process, true, nil)
    }()
    static func text(_ s: String, _ f: NSFont, _ c: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c])
    }
    static func symbol(_ name: String, _ size: CGFloat, _ color: NSColor, _ weight: NSFont.Weight = .medium) -> NSImage? {
        NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: [color])))
    }
    static var still: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    /// 메뉴 막대용: 둥근 판에서 T 를 파낸다.
    static func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: NSRect(x: 1.5, y: 1.5, width: 15, height: 15), xRadius: 4.5, yRadius: 4.5).fill()
            NSGraphicsContext.current?.compositingOperation = .destinationOut
            NSRect(x: 4.5, y: 11, width: 9, height: 2.2).fill()
            NSRect(x: 7.9, y: 4.5, width: 2.2, height: 7).fill()
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = "Tuk"
        return image
    }
}

extension NSImage {
    func draw(centeredAt p: NSPoint) { draw(in: NSRect(x: p.x - size.width / 2, y: p.y - size.height / 2, width: size.width, height: size.height)) }
}

/// 렌즈를 지난 글자: 가장자리의 빨강과 청록이 조금 어긋난다.
final class BeamLabel: NSTextField {
    var split: CGFloat = 0.4
    convenience init(_ s: String = "") { self.init(labelWithString: s) }
    override func draw(_ dirtyRect: NSRect) {
        guard !stringValue.isEmpty, let c = NSGraphicsContext.current?.cgContext else { return }
        let style = NSMutableParagraphStyle(), color = textColor ?? Look.ink, r = bounds.insetBy(dx: 2, dy: 0)
        style.alignment = alignment
        style.lineBreakMode = .byTruncatingTail
        func put(_ color: NSColor, _ x: CGFloat) {
            NSAttributedString(string: stringValue, attributes: [.font: font ?? Look.font(Look.small), .foregroundColor: color, .paragraphStyle: style])
                .draw(with: r.offsetBy(dx: x, dy: 0), options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine])
        }
        c.saveGState()
        c.setBlendMode(.plusLighter)
        put(Look.pink.withAlphaComponent(color.alphaComponent * 0.85), -split)
        put(Look.cyan.withAlphaComponent(color.alphaComponent * 0.75), split)
        c.restoreGState()
        put(color, 0)
    }
}
extension NSView {
    /// 내용에서 번지는 빛.
    func bloom(_ color: NSColor, _ radius: CGFloat, _ strength: Float) {
        wantsLayer = true
        layer?.masksToBounds = false
        let s = NSShadow()   // 레이어에 바로 넣으면 AppKit 이 지운다
        s.shadowColor = color.withAlphaComponent(CGFloat(strength))
        s.shadowBlurRadius = radius
        s.shadowOffset = .zero
        shadow = s
    }
}
