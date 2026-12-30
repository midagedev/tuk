import AppKit

/// 색과 글꼴. 밝을 때는 크림, 어두울 때는 코코아.
enum Look {
    static let paper = pair(0xFFFBF4, 0x261E1A), well = pair(0xF8EFE2, 0x1D1613), ink = pair(0x3A2A21, 0xF7EBDF)
    static let soft = pair(0x7E6A5C, 0xB8A597), edge = pair(0xEBDDCB, 0x41342C), chosen = pair(0xFCE5CC, 0x4A3423)
    static let accent = pair(0xB9551F, 0xF2A562), moss = pair(0x4B7434, 0xA5CF86), sky = pair(0x2F6A8E, 0x8CC4E6)

    static func pair(_ light: Int, _ dark: Int) -> NSColor {
        NSColor(name: nil) { a in
            let v = a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
            return NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
        }
    }
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont {
        let f = NSFont.systemFont(ofSize: size, weight: weight)
        return f.fontDescriptor.withDesign(.rounded).flatMap { NSFont(descriptor: $0, size: size) } ?? f
    }
}
