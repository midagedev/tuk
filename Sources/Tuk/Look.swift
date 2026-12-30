import AppKit

/// 색과 글꼴. 한 가지 불빛이다: 붉은 잉걸 → 주황 → 노랑 → 흰빛으로 갈수록 뜨겁고, 뜨거울수록 중요하다.
enum Look {
    static let hot = rgb(0xFFF1CC), warm = rgb(0xFFCD6E), pale = rgb(0xFFDCA6), orange = rgb(0xFF8418), ember = rgb(0xFF4610), ink = rgb(0xFFFFFF), alarm = rgb(0xFF6A6A)

    static func rgb(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    /// 영문과 숫자는 Chakra Petch, 한글은 Orbit. 앱 안에 들어 있고, 없으면 시스템 글꼴을 쓴다.
    /// Orbit 은 굵기가 하나라 굵은 글씨는 숫자와 어두운 글자에만 쓴다.
    static func font(_ size: CGFloat, bold: Bool = false) -> NSFont {
        _ = loaded
        let key = "\(size)\(bold)" as NSString
        if let f = fonts.object(forKey: key) { return f }
        let f = make(size, bold)
        fonts.setObject(f, forKey: key)
        return f
    }
    private static let fonts = NSCache<NSString, NSFont>()
    private static func make(_ size: CGFloat, _ bold: Bool) -> NSFont {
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
        let size = (size * 2).rounded() / 2, key = "\(name)\(size)\(color)\(weight.rawValue)" as NSString
        if let i = symbols.object(forKey: key) { return i }
        let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(.init(pointSize: size, weight: weight).applying(.init(paletteColors: [color])))
        if let i { symbols.setObject(i, forKey: key) }
        return i
    }
    private static let symbols = NSCache<NSString, NSImage>()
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
