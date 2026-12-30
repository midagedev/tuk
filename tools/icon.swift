// 앱 아이콘을 그린다: swift tools/icon.swift resources/Tuk.icns
import AppKit

func draw(_ px: Int) -> Data {
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let c = NSGraphicsContext.current!.cgContext
    c.scaleBy(x: CGFloat(px) / 1024, y: CGFloat(px) / 1024)
    func rgb(_ v: Int, _ a: CGFloat = 1) -> CGColor { CGColor(srgbRed: CGFloat(v >> 16 & 255) / 255, green: CGFloat(v >> 8 & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: a) }
    func arc(_ r: CGFloat, _ w: CGFloat, _ a: CGFloat, _ b: CGFloat, _ color: CGColor, glow: CGFloat = 0) {
        c.saveGState()
        if glow > 0 { c.setShadow(offset: .zero, blur: glow * CGFloat(px) / 1024, color: color) }
        c.setStrokeColor(color); c.setLineWidth(w)
        c.addArc(center: .zero, radius: r, startAngle: a * .pi / 180, endAngle: b * .pi / 180, clockwise: true)
        c.strokePath(); c.restoreGState()
    }
    // macOS 아이콘의 자리: 1024 안에 824
    let tile = CGPath(roundedRect: CGRect(x: 100, y: 100, width: 824, height: 824), cornerWidth: 186, cornerHeight: 186, transform: nil)
    c.addPath(tile); c.clip()
    let g = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [rgb(0x3A1604), rgb(0x0B0402)] as CFArray, locations: [0, 1])!
    c.drawRadialGradient(g, startCenter: CGPoint(x: 512, y: 540), startRadius: 0, endCenter: CGPoint(x: 512, y: 512), endRadius: 560, options: .drawsAfterEndLocation)
    c.translateBy(x: 512, y: 512)
    c.concatenate(CGAffineTransform(a: 0.94, b: 0.05, c: 0, d: 1, tx: 0, ty: 0))
    arc(330, 10, 360, 0.01, rgb(0xFF7A1E, 0.35))
    for i in 0..<9 { let a = 150 - CGFloat(i) * 23; arc(330, 46, a, a - 17, rgb(0xFF8A2A, 0.35 + 0.07 * CGFloat(i))) }
    arc(330, 46, 262, 172, rgb(0xFF8A2A), glow: 30)
    arc(248, 56, 250, -40, rgb(0x5A1C08))
    arc(248, 56, 250, 20, rgb(0xFFB347), glow: 60)
    arc(248, 16, 250, 20, rgb(0xFFF6DC), glow: 24)
    c.setFillColor(rgb(0xFFF6DC)); c.setShadow(offset: .zero, blur: 46 * CGFloat(px) / 1024, color: rgb(0xFF9A3A))
    // t
    c.fill([CGRect(x: -88, y: 34, width: 176, height: 40), CGRect(x: -34, y: -104, width: 44, height: 226), CGRect(x: -34, y: -104, width: 116, height: 40)])
    NSGraphicsContext.current!.flushGraphics()
    return rep.representation(using: .png, properties: [:])!
}
let out = URL(fileURLWithPath: CommandLine.arguments[1])
let set = FileManager.default.temporaryDirectory.appending(path: "tuk-\(getpid()).iconset")
try FileManager.default.createDirectory(at: set, withIntermediateDirectories: true)
for s in [16, 32, 128, 256, 512] { try draw(s).write(to: set.appending(path: "icon_\(s)x\(s).png")); try draw(s * 2).write(to: set.appending(path: "icon_\(s)x\(s)@2x.png")) }
let p = try Process.run(URL(fileURLWithPath: "/usr/bin/iconutil"), arguments: ["-c", "icns", set.path, "-o", out.path])
p.waitUntilExit()
try FileManager.default.removeItem(at: set)
exit(p.terminationStatus)
