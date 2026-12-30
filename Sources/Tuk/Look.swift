import AppKit

/// 색, 글꼴, 모양. 늘 어둡다. 노랑은 고른 것, 시안은 데이터, 빨강은 경고에만 쓴다.
enum Look {
    static let paper = rgb(0x0A0B10), well = rgb(0x05060A), ink = rgb(0xE8F2F3), soft = rgb(0x8A9CA6), edge = rgb(0x263A43)
    static let yellow = rgb(0xF8E71C), cyan = rgb(0x4FE6F2), red = rgb(0xFF4054), black = rgb(0x0A0B10)

    static func rgb(_ v: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }
    static func font(_ size: CGFloat, _ weight: NSFont.Weight = .regular) -> NSFont { .systemFont(ofSize: size, weight: weight, width: .condensed) }
    static func mono(_ size: CGFloat, _ weight: NSFont.Weight = .medium) -> NSFont { .monospacedSystemFont(ofSize: size, weight: weight) }
    static func kanji(_ size: CGFloat) -> NSFont { NSFont(name: "HiraginoSans-W7", size: size) ?? .systemFont(ofSize: size, weight: .heavy) }

    /// 왼쪽 위와 오른쪽 아래를 비스듬히 자른 판.
    static func slab(_ r: NSRect, top: CGFloat = 0, bottom: CGFloat = 0, flipped: Bool = false) -> NSBezierPath {
        // 크기가 정해지기 전에 불리면 insetBy 가 무한대 좌표를 준다.
        guard r.width > top + bottom, r.height > max(top, bottom), !r.isInfinite, !r.isNull else { return NSBezierPath() }
        let p = NSBezierPath(), up = flipped ? r.minY : r.maxY, down = flipped ? r.maxY : r.minY, s: CGFloat = flipped ? 1 : -1
        p.move(to: NSPoint(x: r.minX + top, y: up))
        p.line(to: NSPoint(x: r.maxX, y: up))
        p.line(to: NSPoint(x: r.maxX, y: down - s * bottom))
        p.line(to: NSPoint(x: r.maxX - bottom, y: down))
        p.line(to: NSPoint(x: r.minX, y: down))
        p.line(to: NSPoint(x: r.minX, y: up + s * top))
        p.close()
        return p
    }
    static func text(_ s: String, _ f: NSFont, _ c: NSColor, kern: CGFloat = 0) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .kern: kern])
    }

    /// 빛이 번진 글자. split 이 있으면 빨강과 시안이 그만큼 어긋난다.
    static func glow(_ t: NSAttributedString, at p: NSPoint, _ color: NSColor, blur: CGFloat = 7, split: CGFloat = 0) {
        let whole = NSRange(location: 0, length: t.length)
        if split > 0 {
            for (c, x) in [(red, -split), (cyan, split)] {
                let g = NSMutableAttributedString(attributedString: t)
                g.addAttribute(.foregroundColor, value: c.withAlphaComponent(0.8), range: whole)
                g.draw(at: NSPoint(x: p.x + x, y: p.y))
            }
        }
        let s = NSShadow(), g = NSMutableAttributedString(attributedString: t)
        s.shadowColor = color.withAlphaComponent(0.75)
        s.shadowBlurRadius = blur
        g.addAttribute(.shadow, value: s, range: whole)
        g.draw(at: p)
    }

    /// 메뉴 막대용: 모서리를 자른 판에서 T 를 파낸다.
    static func statusIcon() -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            NSColor.black.setFill()
            slab(NSRect(x: 1.5, y: 1.5, width: 15, height: 15), top: 4, bottom: 4).fill()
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
