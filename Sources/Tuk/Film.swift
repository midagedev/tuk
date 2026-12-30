import AppKit

/// 창 맨 위에 덮는 영상 후보정. 누르거나 읽는 데 끼어들지 않는다.
/// 반복하는 움직임은 화면 서버가 그리고, 창이 닫히면 모두 멈춘다.
@MainActor final class Film: NSView {
    /// 찢어지는 효과에 쓸 화면. nil 이면 그 차례는 건너뛴다.
    var source: () -> NSView? = { nil }

    private let clip = CAShapeLayer(), lines = CALayer(), grain = CALayer(), vignette = CAGradientLayer()
    private let band = CAGradientLayer(), flicker = CALayer(), runner = CAShapeLayer(), glow = CAShapeLayer()
    private let torn = CALayer()
    private var timer: Timer?

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.mask = clip
        lines.backgroundColor = NSColor(patternImage: Self.scanlines).cgColor
        grain.backgroundColor = NSColor(patternImage: Self.noise).cgColor
        vignette.type = .radial
        vignette.colors = [NSColor.clear.cgColor, NSColor.clear.cgColor, NSColor.black.withAlphaComponent(0.24).cgColor]
        vignette.locations = [0, 0.7, 1]
        vignette.startPoint = CGPoint(x: 0.5, y: 0.5)
        vignette.endPoint = CGPoint(x: 1.12, y: 1.12)
        let c = Look.cyan
        band.colors = [c.withAlphaComponent(0).cgColor, c.withAlphaComponent(0.055).cgColor, c.withAlphaComponent(0.09).cgColor, c.withAlphaComponent(0).cgColor]
        band.locations = [0, 0.7, 0.96, 1]
        band.startPoint = CGPoint(x: 0.5, y: 1)
        band.endPoint = CGPoint(x: 0.5, y: 0)
        band.opacity = 0
        flicker.backgroundColor = NSColor.black.cgColor
        flicker.opacity = 0
        for (l, width, alpha) in [(glow, 7.0, 0.22), (runner, 2.0, 1.0)] {
            l.fillColor = nil
            l.strokeColor = c.withAlphaComponent(alpha).cgColor
            l.lineWidth = width
            l.lineCap = .round
            l.strokeEnd = 0
        }
        torn.isHidden = true
        [torn, band, glow, runner, lines, grain, vignette, flicker].forEach { layer?.addSublayer($0) }
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func layout() {
        super.layout()
        guard !bounds.isEmpty else { return }
        let path = Look.slab(bounds.insetBy(dx: 0.5, dy: 0.5), top: Frame.top, bottom: Frame.bottom).cgPath
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for l in [clip, runner, glow] { l.frame = bounds; l.path = path }
        [lines, vignette, flicker, torn].forEach { $0.frame = bounds }
        grain.frame = bounds.insetBy(dx: -Self.tile, dy: -Self.tile)
        band.frame = NSRect(x: 0, y: bounds.height, width: bounds.width, height: 130)
        CATransaction.commit()
    }

    // MARK: 켜고 끄기

    func roll() {
        stop()
        let info = ProcessInfo.processInfo
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion, !info.isLowPowerModeEnabled else { return }
        // 입자: 1초에 12번 자리를 옮긴다.
        let spots = (0..<24).map { _ in NSValue(point: NSPoint(x: .random(in: -Self.tile...Self.tile), y: .random(in: -Self.tile...Self.tile))) }
        loop(grain, "transform.translation", spots, 2, step: true, rate: 12)
        loop(band, "transform.translation.y", [0, -(bounds.height + 130)], 6.5)
        loop(band, "opacity", [1, 1], 6.5)
        loop(flicker, "opacity", (0..<60).map { _ in Double.random(in: 0...1) > 0.93 ? 0.075 : Double.random(in: 0...0.02) }, 5, step: true, rate: 12)
        for l in [runner, glow] {
            loop(l, "strokeStart", [0, 0.9, 1], 7.5, times: [0, 0.92, 1])
            loop(l, "strokeEnd", [0, 0.1, 1, 1], 7.5, times: [0, 0.08, 0.95, 1])
        }
        schedule()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
        for l in [grain, band, flicker, runner, glow] { l.removeAllAnimations() }
        clearTear()
    }

    private func loop(_ l: CALayer, _ key: String, _ values: [Any], _ seconds: Double, step: Bool = false, times: [NSNumber]? = nil, rate: Float = 30) {
        let a = CAKeyframeAnimation(keyPath: key)
        a.values = values
        a.keyTimes = times
        a.duration = seconds
        a.repeatCount = .infinity
        a.calculationMode = step ? .discrete : .linear
        a.preferredFrameRateRange = CAFrameRateRange(minimum: min(rate, 12), maximum: rate, preferred: rate)
        l.add(a, forKey: key)
    }

    // MARK: 찢어짐

    private func schedule() {
        timer = Timer.scheduledTimer(withTimeInterval: .random(in: 5...10), repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                // 무언가 치고 있으면 건너뛴다.
                if CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .keyDown) > 2.5 { self.tear() }
                self.schedule()
            }
        }
    }

    /// 지금 화면을 한 장 떠서 빨강과 시안으로 가르고, 가로로 몇 줄을 밀었다가 놓는다.
    func tear() {
        guard let view = source(), let image = capture(view) else { return }
        DispatchQueue.global(qos: .userInitiated).async {
            let red = Self.tinted(image, CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1)), cyan = Self.tinted(image, CGColor(srgbRed: 0, green: 1, blue: 1, alpha: 1))
            DispatchQueue.main.async { if self.timer != nil, let red, let cyan { self.play(red, cyan) } }
        }
    }

    /// 후보정을 뺀 화면. 넣고 뜨면 두 번 겹친다.
    func capture(_ view: NSView) -> CGImage? {
        // 0.2초만 보이는 그림이라 1배로 뜬다. 입력을 멈칫하게 하지 않는다.
        let size = view.bounds.size
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width), pixelsHigh: Int(size.height), bitsPerSample: 8, samplesPerPixel: 4,
                                         hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = size
        isHidden = true
        view.cacheDisplay(in: view.bounds, to: rep)
        isHidden = false
        return rep.cgImage
    }

    nonisolated private static func tinted(_ image: CGImage, _ color: CGColor) -> CGImage? {
        let r = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.draw(image, in: r)
        c.setBlendMode(.multiply)
        c.setFillColor(color)
        c.fill(r)
        return c.makeImage()
    }

    private func play(_ red: CGImage, _ cyan: CGImage) {
        clearTear()
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self] in MainActor.assumeIsolated { self?.clearTear() } }
        torn.isHidden = false
        torn.backgroundColor = NSColor.black.cgColor
        // 위에서부터 높이가 제각각인 조각으로 나누고, 몇 개만 크게 민다.
        var top: CGFloat = 0
        while top < 1 {
            let h = min(.random(in: 0.025...0.16), 1 - top), y = 1 - top - h
            let push: CGFloat = Bool.random() ? .random(in: -26...26) : .random(in: -2...2)
            for (image, side) in [(red, 1.0), (cyan, -1.0)] {
                let l = CALayer()
                l.contents = image
                l.contentsRect = CGRect(x: 0, y: y, width: 1, height: h)
                l.frame = CGRect(x: 0, y: y * bounds.height, width: bounds.width, height: h * bounds.height)
                l.compositingFilter = side < 0 ? "screenBlendMode" : nil
                torn.addSublayer(l)
                let a = CAKeyframeAnimation(keyPath: "transform.translation.x")
                a.values = [push + side * 5, -push * 0.5 + side * 2, push * 0.25 + side * 6, side * 1.5]
                a.calculationMode = .discrete
                a.duration = 0.22
                l.add(a, forKey: "tear")
            }
            top += h
        }
        CATransaction.commit()
    }

    private func clearTear() {
        torn.isHidden = true
        torn.sublayers?.forEach { $0.removeFromSuperlayer() }
    }

    // MARK: 무늬

    private static let tile: CGFloat = 128
    private static let scanlines = NSImage(size: NSSize(width: 4, height: 3), flipped: false) { _ in
        NSColor.black.withAlphaComponent(0.14).setFill()
        NSRect(x: 0, y: 0, width: 4, height: 1).fill()
        return true
    }
    private static let noise: NSImage = {
        let n = 256   // 2배 화면에서 한 점이 한 픽셀
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: n, pixelsHigh: n, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: n * 4, bitsPerPixel: 32)!
        for i in 0..<n * n {
            // 밝은 점은 드물게, 어두운 점은 옅게. 검은 바탕이 회색으로 뜨지 않는다. (미리 곱한 알파)
            let light = Int.random(in: 0..<5) == 0, alpha = UInt8.random(in: 0...(light ? 22 : 34))
            for k in 0..<3 { rep.bitmapData![i * 4 + k] = light ? alpha : 0 }
            rep.bitmapData![i * 4 + 3] = alpha
        }
        rep.size = NSSize(width: tile, height: tile)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }()
}

/// 고른 줄 뒤에서 번지는 빛. 목록 아래에 깔려 글자를 가리지 않는다.
@MainActor final class Halo: NSView {
    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = false
        layer?.shadowColor = Look.yellow.cgColor
        layer?.shadowOffset = .zero
        layer?.shadowRadius = 16
        layer?.shadowOpacity = 0.5
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }
    func place(_ r: NSRect) {
        frame = r
        layer?.shadowPath = CGPath(rect: CGRect(origin: .zero, size: r.size), transform: nil)
    }
    func roll(_ on: Bool) {
        layer?.removeAnimation(forKey: "breath")
        guard on, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        let a = CABasicAnimation(keyPath: "shadowOpacity")
        a.fromValue = 0.32
        a.toValue = 0.7
        a.duration = 1.9
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        a.preferredFrameRateRange = CAFrameRateRange(minimum: 12, maximum: 30, preferred: 30)
        layer?.add(a, forKey: "breath")
    }
}
