import AppKit

// 깊이는 다섯 겹이다. 뒤에서부터: 흐려진 바탕 화면, 유리판, 파인 자리, 목록(고른 줄에서 멀수록 물러난다), 고른 줄의 판.

/// 뒤가 흐리게 비치는 유리판. 가장자리로 빛이 천천히 돈다.
@MainActor final class Glass: NSView {
    private let radius: CGFloat, height: CGFloat
    private let shade = CALayer(), hole = CAShapeLayer()
    private let rim = CAGradientLayer(), rimMask = CAShapeLayer()
    private let front = NSView()   // 유리 위에 그리는 것
    private let inside = CALayer(), leaks = [CAGradientLayer(), CAGradientLayer(), CAGradientLayer()], grain = CALayer()
    private let effect: NSView

    /// lift 가 클수록 바탕에서 멀리 떠 있어 그림자가 넓다.
    init(radius: CGFloat, lift: CGFloat, tint: CGFloat) {
        (self.radius, height) = (radius, lift)
        let color = Look.glass.withAlphaComponent(tint)
        if #available(macOS 26.0, *) {
            let g = NSGlassEffectView()
            g.style = .clear
            g.cornerRadius = radius
            g.tintColor = color
            effect = g
        } else {
            let v = NSVisualEffectView(), size = radius * 2 + 1
            v.material = .hudWindow
            v.blendingMode = .behindWindow
            v.state = .active
            let mask = NSImage(size: NSSize(width: size, height: size), flipped: false) { NSBezierPath(roundedRect: $0, xRadius: radius, yRadius: radius).fill(); return true }
            mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
            mask.resizingMode = .stretch
            v.maskImage = mask
            effect = v
        }
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        shade.shadowColor = NSColor.black.cgColor
        shade.shadowOpacity = 0.5
        shade.shadowRadius = lift
        shade.shadowOffset = CGSize(width: 0, height: -lift * 0.6)
        hole.fillRule = .evenOdd
        shade.mask = hole          // 유리 아래까지 어두워지지 않게 바깥에만
        layer?.addSublayer(shade)
        addSubview(effect)
        front.wantsLayer = true
        addSubview(front)
        inside.masksToBounds = true
        inside.cornerRadius = radius
        for (l, c) in zip(leaks, [Look.pink.withAlphaComponent(0.42), Look.cyan.withAlphaComponent(0.26), Look.violet.withAlphaComponent(0.4)]) {
            l.type = .radial
            l.colors = [c.cgColor, c.withAlphaComponent(c.alphaComponent * 0.35).cgColor, c.withAlphaComponent(0).cgColor]
            l.locations = [0, 0.45, 1]
            l.startPoint = CGPoint(x: 0.5, y: 0.5)
            l.endPoint = CGPoint(x: 1, y: 1)
            inside.addSublayer(l)
        }
        grain.backgroundColor = NSColor(patternImage: Self.noise).cgColor
        inside.addSublayer(grain)
        front.layer?.addSublayer(inside)
        rim.colors = [Look.cyan.withAlphaComponent(0.95), Look.cyan.withAlphaComponent(0.12), Look.pink.withAlphaComponent(0.15), Look.orange].map(\.cgColor)
        rim.locations = [0, 0.32, 0.68, 1]
        rim.startPoint = CGPoint(x: 0.1, y: 1)
        rim.endPoint = CGPoint(x: 0.9, y: 0)
        rimMask.fillColor = nil
        rimMask.strokeColor = .black
        rimMask.lineWidth = 1.3
        rim.mask = rimMask
        front.layer?.addSublayer(rim)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard bounds.width >= radius * 2, bounds.height >= radius * 2 else { return }
        effect.frame = bounds
        front.frame = bounds
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let shape = CGPath(roundedRect: bounds, cornerWidth: radius, cornerHeight: radius, transform: nil), around = CGMutablePath()
        around.addRect(bounds.insetBy(dx: -height * 4, dy: -height * 4))
        around.addPath(shape)
        [shade, hole, inside, rim, rimMask].forEach { $0.frame = bounds }
        grain.frame = bounds.insetBy(dx: -128, dy: -128)
        // 빛이 새어 드는 곳: 왼쪽 아래의 자홍, 오른쪽 위의 청록, 가운데 아래의 보라
        let w = bounds.width, h = bounds.height
        leaks[0].frame = CGRect(x: -w * 0.35, y: -h * 0.55, width: w * 0.95, height: h * 1.15)
        leaks[1].frame = CGRect(x: w * 0.5, y: h * 0.4, width: w * 0.9, height: h * 1.1)
        leaks[2].frame = CGRect(x: w * 0.25, y: -h * 0.6, width: w * 1.0, height: h * 1.1)
        shade.shadowPath = shape
        hole.path = around
        rimMask.path = CGPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), cornerWidth: radius - 0.5, cornerHeight: radius - 0.5, transform: nil)
        CATransaction.commit()
    }

    func roll(_ on: Bool) {
        (leaks + [rim, grain]).forEach { $0.removeAllAnimations() }
        guard on, !Look.still, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for (l, (x, y, seconds)) in zip(leaks, [(0.22, 0.12, 9.0), (-0.25, -0.1, 11.0), (-0.2, 0.18, 7.5)]) {
            let a = CABasicAnimation(keyPath: "transform.translation")
            a.toValue = NSValue(size: NSSize(width: bounds.width * x, height: bounds.height * y))
            a.duration = seconds
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
            l.add(a, forKey: "drift")
        }
        let g = CAKeyframeAnimation(keyPath: "transform.translation")
        g.values = (0..<18).map { _ in NSValue(size: NSSize(width: .random(in: -120...120), height: .random(in: -120...120))) }
        g.calculationMode = .discrete
        g.duration = 1.5
        g.repeatCount = .infinity
        g.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 12, preferred: 12)
        grain.add(g, forKey: "grain")
        for (key, x, y) in [("startPoint", 0.1, 1.0), ("endPoint", 0.9, 0.0)] {
            let a = CABasicAnimation(keyPath: key)
            a.fromValue = NSValue(point: NSPoint(x: x, y: y))
            a.toValue = NSValue(point: NSPoint(x: 1 - x, y: y))
            a.duration = 7
            a.autoreverses = true
            a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
            rim.add(a, forKey: key)
        }
    }

    /// 필름 입자. 밝은 점과 어두운 점이 반반이라 바탕의 밝기는 그대로다. (미리 곱한 알파)
    private static let noise: NSImage = {
        let n = 256
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32)!
        for i in 0..<n * n {
            let light = Bool.random(), alpha = UInt8.random(in: 0...(light ? 26 : 46))
            for k in 0..<3 { rep.bitmapData![i * 4 + k] = light ? alpha : 0 }
            rep.bitmapData![i * 4 + 3] = alpha
        }
        rep.size = NSSize(width: 128, height: 128)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }()
}

/// 유리 안에서 비스듬히 누워 도는 눈금 고리. 목록보다 뒤에 있다.
@MainActor final class Orbit: NSView {
    private let tilt = CATransformLayer(), rings = (0..<3).map { _ in CAShapeLayer() }
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.addSublayer(tilt)
        for (l, (width, dash, color, alpha)) in zip(rings, [(1.0, [150, 26, 60, 40], Look.cyan, 0.32), (7.0, [1.5, 9], Look.soft, 0.18), (2.0, [90, 210], Look.pink, 0.5)] as [(CGFloat, [NSNumber], NSColor, CGFloat)]) {
            l.fillColor = nil
            l.strokeColor = color.withAlphaComponent(alpha).cgColor
            l.lineWidth = width
            l.lineDashPattern = dash
            tilt.addSublayer(l)
        }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func layout() {
        super.layout()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        tilt.frame = bounds
        var t = CATransform3DIdentity
        t.m34 = -1 / 700
        t = CATransform3DRotate(t, -.pi / 9, 0, 0, 1)
        tilt.transform = CATransform3DRotate(t, .pi / 2.9, 1, 0, 0)
        for (l, inset) in zip(rings, [0.0, 16, 34]) {
            l.frame = bounds
            l.path = CGPath(ellipseIn: bounds.insetBy(dx: inset, dy: inset), transform: nil)
        }
        CATransaction.commit()
    }
    func roll(_ on: Bool) {
        rings.forEach { $0.removeAllAnimations() }
        guard on, !Look.still, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        for (l, seconds) in zip(rings, [70.0, -110, 26]) {
            let a = CABasicAnimation(keyPath: "transform.rotation.z")
            a.byValue = seconds > 0 ? CGFloat.pi * 2 : -CGFloat.pi * 2
            a.duration = abs(seconds)
            a.repeatCount = .infinity
            a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
            l.add(a, forKey: "turn")
        }
    }
}

/// 유리에 파인 자리. 위쪽 안에 그늘이 진다.
final class Well: NSView {
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    override func draw(_ dirtyRect: NSRect) {
        let p = NSBezierPath(roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5), xRadius: 6, yRadius: 6)
        NSColor.black.withAlphaComponent(0.34).setFill()
        p.fill()
        NSGraphicsContext.saveGraphicsState()
        p.addClip()
        NSGradient(starting: NSColor.black.withAlphaComponent(0.4), ending: .clear)?.draw(in: NSRect(x: 0, y: bounds.maxY - 18, width: bounds.width, height: 18), angle: -90)
        NSGraphicsContext.restoreGraphicsState()
        NSGradient(starting: NSColor.white.withAlphaComponent(0.2), ending: NSColor.white.withAlphaComponent(0.03))?
            .draw(in: { let ring = NSBezierPath(); ring.append(p); ring.append(NSBezierPath(roundedRect: bounds.insetBy(dx: 1.5, dy: 1.5), xRadius: 5, yRadius: 5)); ring.windingRule = .evenOdd; return ring }(), angle: 90)
    }
}

/// 고른 줄의 빛. 맨 앞에 떠서 유리 밖까지 나온다. 목록 아래에 깔려 글자를 가리지 않는다.
@MainActor final class Plate: NSView {
    private let far = CALayer(), near = CALayer(), body = CAGradientLayer(), top = CAGradientLayer(), light = CAGradientLayer(), glow = CALayer()
    private let radius: CGFloat = 5
    private var lean = CGPoint.zero

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        for (l, blur, alpha) in [(far, 24.0, 0.65), (near, 4.0, 0.5)] as [(CALayer, CGFloat, Float)] {
            l.shadowColor = NSColor.black.cgColor
            l.shadowRadius = blur
            l.shadowOpacity = alpha
        }
        glow.shadowColor = Look.pink.cgColor
        glow.shadowRadius = 20
        glow.shadowOpacity = 0.6
        glow.shadowOffset = .zero
        // 왼쪽에서 타올라 오른쪽으로 식는다. 흰 글자가 읽힐 만큼 어둡게.
        body.colors = [Look.rgb(0xCF3F16), Look.rgb(0xC4185F), Look.rgb(0x7A1F8E), Look.rgb(0x35206E)].map { $0.withAlphaComponent(0.88).cgColor }
        body.locations = [0, 0.3, 0.68, 1]
        body.startPoint = CGPoint(x: 0, y: 0.7)
        body.endPoint = CGPoint(x: 1, y: 0.3)
        body.cornerRadius = radius
        body.masksToBounds = true
        // 위아래 가장자리가 가장 뜨겁다
        top.colors = [Look.rgb(0xFFE0B0), Look.rgb(0xFF9A5A), Look.rgb(0xFF5FA8), Look.cyan].map(\.cgColor)
        top.startPoint = CGPoint(x: 0, y: 0.5)
        top.endPoint = CGPoint(x: 1, y: 0.5)
        light.type = .radial
        light.colors = [Look.rgb(0xFFC27A).withAlphaComponent(0.85).cgColor, Look.orange.withAlphaComponent(0).cgColor]
        light.startPoint = CGPoint(x: 0, y: 0.5)
        light.endPoint = CGPoint(x: 0.16, y: 1.6)
        [far, near, glow, body].forEach { layer?.addSublayer($0) }
        [light, top].forEach(body.addSublayer)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    /// 고른 줄이 바뀌면 미끄러지고, 목록을 굴릴 때는 바로 따라간다.
    func place(_ r: NSRect, animated: Bool) {
        let from = frame, moved = animated && !isHidden && !from.isEmpty && !Look.still && from.size == r.size && abs(from.minY - r.minY) > 0.5
        frame = r
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let b = CGRect(origin: .zero, size: r.size), shape = CGPath(roundedRect: b, cornerWidth: radius, cornerHeight: radius, transform: nil)
        [far, near, glow, body, light].forEach { $0.frame = b }
        [far, near].forEach { $0.shadowPath = shape }
        glow.shadowPath = shape
        top.frame = CGRect(x: 0, y: r.height - 1.5, width: r.width, height: 1.5)
        CATransaction.commit()
        cast()
        guard moved, let layer else { return }
        let a = CASpringAnimation(keyPath: "sublayerTransform.translation.y")
        a.fromValue = from.minY - r.minY
        a.toValue = 0
        a.mass = 1
        a.stiffness = 620
        a.damping = 36
        a.duration = 0.3
        layer.add(a, forKey: "slide")
    }

    /// 빛이 비치는 쪽(-1…1)의 반대로 그림자가 눕는다.
    func lean(_ p: CGPoint) { lean = p; cast() }
    private func cast() {
        far.shadowOffset = CGSize(width: -lean.x * 12, height: -14 - lean.y * 6)
        near.shadowOffset = CGSize(width: -lean.x * 3, height: -3)
    }

    /// 창이 열릴 때 눈앞에서 내려앉는다.
    func land() {
        guard !Look.still, let layer else { return }
        let a = CABasicAnimation(keyPath: "sublayerTransform")
        a.fromValue = NSValue(caTransform3D: .scale(1.07, about: CGPoint(x: bounds.midX, y: bounds.midY)))
        a.toValue = NSValue(caTransform3D: CATransform3DIdentity)
        a.duration = 0.26
        a.timingFunction = CAMediaTimingFunction(controlPoints: 0.2, 0.9, 0.3, 1)
        layer.add(a, forKey: "land")
    }

    func roll(_ on: Bool) {
        glow.removeAnimation(forKey: "breath")
        guard on, !Look.still, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
        let a = CABasicAnimation(keyPath: "shadowOpacity")
        a.fromValue = 0.45
        a.toValue = 0.95
        a.duration = 2.4
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
        glow.add(a, forKey: "breath")
    }
}

extension CATransform3D {
    /// AppKit 이 만든 레이어의 기준점은 왼쪽 아래라, 가운데를 두고 줄이려면 옮겼다가 되돌린다.
    static func scale(_ s: CGFloat, about c: CGPoint) -> CATransform3D {
        var t = CATransform3DMakeTranslation(c.x * (1 - s), c.y * (1 - s), 0)
        t = CATransform3DScale(t, s, s, 1)
        return t
    }
}
