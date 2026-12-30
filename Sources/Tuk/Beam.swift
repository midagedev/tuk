import AppKit
import Metal
import MetalPerformanceShaders
import QuartzCore

/// 그려 둔 두 장(다이얼, 목록)을 빛으로 비춘다: 번짐, 볼록한 휨, 색수차, 주사선, 찢긴 줄.
/// 글과 선은 `Scene` 이 그리고, 바뀔 때만 다시 올린다. 매 틱에는 여기 셰이더만 돈다.
@MainActor final class Beam {
    static let bend: CGFloat = 0.05
    struct Uniforms {
        var size = SIMD2<Float>(1, 1), dial = SIMD2<Float>()      // 점 단위. dial 은 다이얼 가운데
        var dialRect = SIMD4<Float>(), listRect = SIMD4<Float>(), sideRect = SIMD4<Float>()  // 화면에 대한 비율: x, y, w, h
        var chosen = SIMD4<Float>()                               // 고른 줄. 점 단위. 폭이 0 이면 목록이 날아들지 않는다
        var tube = SIMD4<Float>()                                 // 터미널 화면. 점 단위. 폭이 0 이면 없다
        var lean = SIMD2<Float>()
        var time: Float = 0, bend: Float = 0, glitch: Float = 0, open: Float = 1
        var ambient: Float = 0, zoom: Float = 1, scale: Float = 2
        var enter: Float = 9, swap: Float = 9, ping: Float = 9    // 열린 지, 탭을 바꾼 지, 글자를 친 지 몇 초
        var leave: Float = 0, launch: Float = 0                   // 닫히는 정도 0…1, 무엇을 열면서 닫히는가
    }

    /// CoreGraphics 로 그리고 텍스처로 올리는 한 장.
    final class Sheet {
        let rect: CGRect, context: CGContext, texture: MTLTexture
        init?(_ device: MTLDevice, rect: CGRect, scale: CGFloat) {
            let w = Int(ceil(rect.width * scale)), h = Int(ceil(rect.height * scale))
            let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: w, height: h, mipmapped: false)
            guard w > 0, h > 0, let t = device.makeTexture(descriptor: d),
                  let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
            (self.rect, context, texture) = (rect, c, t)
            c.translateBy(x: 0, y: CGFloat(h))
            c.scaleBy(x: scale, y: -scale)
            c.translateBy(x: -rect.minX, y: -rect.minY)
        }
        func draw(_ body: (CGContext) -> Void) {
            context.clear(rect)
            context.saveGState()
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
            body(context)
            NSGraphicsContext.restoreGraphicsState()
            context.restoreGState()
            texture.replace(region: MTLRegionMake2D(0, 0, texture.width, texture.height), mipmapLevel: 0, withBytes: context.data!, bytesPerRow: context.bytesPerRow)
        }
    }

    let layer = CAMetalLayer()
    private let device: MTLDevice, queue: MTLCommandQueue, main: MTLRenderPipelineState, shrink: MTLRenderPipelineState
    private let near: MPSImageGaussianBlur, wide: MPSImageGaussianBlur
    private(set) var dial: Sheet?, list: Sheet?, side: Sheet?, tube: Sheet?
    private var small: MTLTexture?, glow: MTLTexture?, haze: MTLTexture?
    var uniforms = Uniforms()

    init?() {
        guard let d = MTLCreateSystemDefaultDevice(), let q = d.makeCommandQueue() else { return nil }
        func pipe(_ lib: MTLLibrary, _ name: String) throws -> MTLRenderPipelineState {
            let p = MTLRenderPipelineDescriptor()
            p.vertexFunction = lib.makeFunction(name: "corner")
            p.fragmentFunction = lib.makeFunction(name: name)
            p.colorAttachments[0].pixelFormat = .bgra8Unorm
            return try d.makeRenderPipelineState(descriptor: p)
        }
        do {
            let lib = try d.makeLibrary(source: Self.source, options: nil)
            (main, shrink) = (try pipe(lib, "beam"), try pipe(lib, "shrink"))
        } catch { NSLog("셰이더 준비 실패: %@", "\(error)"); return nil }
        (device, queue) = (d, q)
        near = MPSImageGaussianBlur(device: d, sigma: 2)
        wide = MPSImageGaussianBlur(device: d, sigma: 8)
        layer.device = d
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.isOpaque = false
        layer.framebufferOnly = true
    }

    /// 창이 열릴 때 만들고 닫힐 때 버린다. 닫혀 있는 동안에는 메모리를 쥐지 않는다.
    func open(size: CGSize, zoom: CGFloat, scale: CGFloat, dialRect: CGRect, listRect: CGRect, sideRect: CGRect, tubeRect: CGRect) {
        let px = CGSize(width: (size.width * zoom * scale).rounded(), height: (size.height * zoom * scale).rounded())
        guard dial == nil || layer.drawableSize != px else { return }
        layer.contentsScale = scale
        layer.drawableSize = px
        dial = Sheet(device, rect: dialRect, scale: zoom * scale)
        list = Sheet(device, rect: listRect, scale: zoom * scale)
        side = Sheet(device, rect: sideRect, scale: zoom * scale)
        tube = Sheet(device, rect: tubeRect, scale: zoom * scale)
        let t = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: Int(px.width) / 4, height: Int(px.height) / 4, mipmapped: false)
        t.usage = [.shaderRead, .shaderWrite, .renderTarget]
        t.storageMode = .private
        (small, glow, haze) = (device.makeTexture(descriptor: t), device.makeTexture(descriptor: t), device.makeTexture(descriptor: t))
        func part(_ r: CGRect) -> SIMD4<Float> { SIMD4(Float(r.minX / size.width), Float(r.minY / size.height), Float(r.width / size.width), Float(r.height / size.height)) }
        uniforms.size = SIMD2(Float(size.width), Float(size.height))
        uniforms.dialRect = part(dialRect)
        uniforms.listRect = part(listRect)
        uniforms.sideRect = part(sideRect)
        uniforms.zoom = Float(zoom)
        uniforms.scale = Float(scale)
        uniforms.bend = Float(Self.bend)
    }
    func close() { (dial, list, side, tube, small, glow, haze) = (nil, nil, nil, nil, nil, nil, nil) }

    func render(fresh: Bool) {
        guard let dial, let list, let side, let tube, let small, let glow, let haze, let out = layer.nextDrawable(), let b = queue.makeCommandBuffer() else { return }
        func pass(_ to: MTLTexture, _ p: MTLRenderPipelineState, _ textures: [MTLTexture]) {
            let d = MTLRenderPassDescriptor()
            d.colorAttachments[0].texture = to
            d.colorAttachments[0].loadAction = .clear
            d.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
            d.colorAttachments[0].storeAction = .store
            guard let e = b.makeRenderCommandEncoder(descriptor: d) else { return }
            e.setRenderPipelineState(p)
            e.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
            e.setFragmentTextures(textures, range: 0..<textures.count)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding()
        }
        if fresh {
            pass(small, shrink, [dial.texture, list.texture, side.texture, tube.texture])
            near.encode(commandBuffer: b, sourceTexture: small, destinationTexture: glow)
            wide.encode(commandBuffer: b, sourceTexture: small, destinationTexture: haze)
        }
        pass(out.texture, main, [dial.texture, list.texture, side.texture, tube.texture, glow, haze])
        b.present(out)
        b.commit()
    }

    private static let source = "#define TILT \(Scene.tilt)\n" + """
    #include <metal_stdlib>
    using namespace metal;
    struct U { float2 size, dial; float4 dialRect, listRect, sideRect, chosen, tube; float2 lean; float time, bend, glitch, open, ambient, zoom, scale, enter, swap, ping, leave, launch; };
    struct V { float4 at [[position]]; float2 uv; };
    vertex V corner(uint i [[vertex_id]]) {
        float2 p = float2((i << 1) & 2, i & 2);
        return { float4(p.x * 2 - 1, 1 - p.y * 2, 0, 1), p };
    }
    constexpr sampler S(filter::linear, address::clamp_to_zero);
    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    /// 화면의 한 점(0…1)에 비치는 터미널 속 자리(0…1). `Scene.tube` 와 같은 식이다.
    static float2 glass(constant U& u, float2 s) {
        float2 p = (s - u.lean * 0.0016) * u.size;
        p.y -= TILT * (p.x - u.tube.x - u.tube.z * 0.5);
        float2 c = (p - u.tube.xy) / u.tube.zw * 2 - 1;
        c *= 1 + float2(0.030, 0.045) * c.yx * c.yx;
        return c * 0.5 + 0.5;
    }
    /// 유리 가장자리까지의 거리. 안쪽이 음수. 모서리는 둥글다.
    static float rim(constant U& u, float2 g) {
        if (u.tube.z < 1) return 999;
        float2 q = abs((g - 0.5) * u.tube.zw) - u.tube.zw * 0.5 + 22;
        return length(max(q, 0.0)) + min(max(q.x, q.y), 0.0) - 22;
    }
    static float inside(constant U& u, float2 g) { return 1 - smoothstep(-0.8, 0.8, rim(u, g)); }
    static float4 pick(texture2d<float> d, texture2d<float> l, texture2d<float> m, texture2d<float> v, constant U& u, float2 s) {
        float2 at = s * u.size, hub = u.dial / u.size;
        float gone = u.leave * u.launch;
        // 다이얼: 가운데서 퍼지며 켜진다. 무엇을 열 때는 안으로 오므라든다.
        float2 sd = hub + (s - hub) / (1 - 0.22 * gone * gone);
        float4 a = d.sample(S, (sd + u.lean * 0.0030 - u.dialRect.xy) / u.dialRect.zw);
        a *= smoothstep(0.0, 70.0, u.enter * 2300 + 90 - distance(at, u.dial)) * (1 - smoothstep(0.1, 0.8, gone));
        // 목록: 고른 줄부터 위아래로 번지며 다이얼에서 미끄러져 나온다.
        float middle = u.chosen.y + u.chosen.w * 0.5, fly = step(1.0, u.chosen.z);
        float t = 1 - pow(1 - saturate((min(u.enter - 0.03, u.swap) - abs(at.y - middle) * 0.00036) / 0.2), 3.0);
        float mine = fly * step(u.chosen.x - 4, at.x - 190 * gone * gone) * step(abs(at.y - middle), u.chosen.w * 0.5 + 6);
        float slide = (1 - t) * 64 * fly - 190 * gone * gone * mine;
        float4 b = l.sample(S, (s + float2(slide / u.size.x, 0) - u.lean * 0.0016 - u.listRect.xy) / u.listRect.zw);
        b *= t * mix(1 - smoothstep(0.0, 0.45, gone), 1 - smoothstep(0.45, 1.0, gone), mine);
        b.rgb *= 1 + 0.9 * gone * mine;
        // 계기판: 위에서 아래로 켜진다.
        float w = 1 - pow(1 - saturate((min(u.enter - 0.07, u.swap) - at.y * 0.00026) / 0.2), 3.0);
        float4 e = m.sample(S, (s - float2((1 - w) * 46 / u.size.x, 0) - u.lean * 0.0034 - u.sideRect.xy) / u.sideRect.zw);
        e *= w * (1 - smoothstep(0.0, 0.5, gone));
        e.rgb *= 1 + 0.8 * (1 - w);
        a = e + a * (1 - e.a);
        float4 o = b + a * (1 - b.a);
        float2 g = glass(u, s);
        float in_ = inside(u, g);
        if (in_ > 0) {
            // 켜질 때는 가로줄에서 위아래로 펼쳐진다. 세 색은 가장자리로 갈수록 어긋난다.
            float on = smoothstep(0.02, 0.24, min(u.enter - 0.06, u.swap)), far = dot(g - 0.5, g - 0.5);
            float2 h = float2(g.x, (g.y - 0.5) / max(on, 0.004) + 0.5), gap = float2(0.0005 + 0.0034 * far, 0);
            float3 light = float3(v.sample(S, h + gap).r, v.sample(S, h).g, v.sample(S, h - gap).b);
            light *= step(0.0, h.y) * step(h.y, 1.0) * (1 + 3 * (1 - on));
            o = mix(o, float4(light, 1), in_ * step(0.001, on));
        }
        return o;
    }
    /// 그냥 닫을 때: 브라운관이 꺼지듯 가로줄로 접히고, 그 줄이 다이얼 가운데로 모인다.
    static float2 fold(float2 s, constant U& u) {
        float n = u.leave * (1 - u.launch);
        float2 hub = u.dial / u.size, by = float2(1 - pow(smoothstep(0.45, 1.0, n), 2.0) * 0.96, max(0.006, 1 - smoothstep(0.0, 0.6, n)));
        return hub + (s - hub) / by;
    }
    fragment float4 shrink(V in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> d [[texture(0)]], texture2d<float> l [[texture(1)]], texture2d<float> side [[texture(2)]], texture2d<float> tube [[texture(3)]]) {
        float2 e = 1 / (u.size * u.zoom * u.scale);
        return (pick(d, l, side, tube, u, in.uv + e * float2(-1, -1)) + pick(d, l, side, tube, u, in.uv + e * float2(1, -1))
              + pick(d, l, side, tube, u, in.uv + e * float2(-1, 1)) + pick(d, l, side, tube, u, in.uv + e * float2(1, 1))) / 4;
    }
    fragment float4 beam(V in [[stage_in]], constant U& u [[buffer(0)]], texture2d<float> d [[texture(0)]], texture2d<float> l [[texture(1)]], texture2d<float> side [[texture(2)]], texture2d<float> tube [[texture(3)]],
                         texture2d<float> glow [[texture(4)]], texture2d<float> haze [[texture(5)]]) {
        float2 q = in.uv * 2 - 1;
        float r2 = q.x * q.x * 0.8 + q.y * q.y * 0.6;
        float k = (1 + u.bend * r2) / (1 + u.bend * 0.3);
        k *= 1 + 0.05 * (1 - u.open);
        float2 mid = fold(q * k * 0.5 + 0.5, u), at = mid * u.size;
        // 찢긴 줄. 여닫거나 탭을 바꿀 때는 어디든, 평소에는 다이얼 고리에서만.
        float away = distance(at, u.dial), ring = step(124, away) * step(away, 262);
        float beat = floor(u.time * 14), row = floor(at.y / 5), tear = 0;
        float full = step(1 - u.glitch * 0.34, hash(float2(row, beat)));
        float few = step(0.965, hash(float2(floor(at.y / 7), beat))) * ring * u.ambient;
        tear = max(full, few);
        float shift = (hash(float2(row + 7, beat)) - 0.5) * tear * (full > 0 ? 70 * u.glitch : 46) / u.size.x;
        float split = 0.0018 * r2 + 0.0004 + 0.004 * tear + 0.006 * u.glitch;
        float4 c = 0;
        float2 s0 = fold(q * (k - split) * 0.5 + 0.5, u), s2 = fold(q * (k + split) * 0.5 + 0.5, u);
        s0.x += shift - tear * 0.0022; s2.x += shift + tear * 0.0022;
        float4 a = pick(d, l, side, tube, u, s0), b = pick(d, l, side, tube, u, mid + float2(shift, 0)), e = pick(d, l, side, tube, u, s2);
        c = float4(a.r, b.g, e.b, (a.a + b.a + e.a) / 3);
        // 주사선은 두 점마다 한 줄. 훑고 지나가는 띠와 다이얼을 도는 빛.
        float line = 0.86 + 0.14 * sin(in.at.y / u.scale * M_PI_F);
        float roll = exp(-pow((fract(in.uv.y - u.time * 0.07) - 0.5) / 0.03, 2.0)) * u.ambient;
        float turn = fract((atan2(at.y - u.dial.y, at.x - u.dial.x) / (2 * M_PI_F)) - u.time * 0.09);
        float sweep = pow(turn, 9.0) * smoothstep(0.0, 0.03, 1 - turn) * step(126, away) * (1 - smoothstep(255, 300, away)) * u.ambient;
        float grain = (hash(in.at.xy + fract(u.time) * 91) - 0.5) * 0.16;
        // 브라운관: 굵은 주사선, 세로로 갈린 삼색 막, 어두워지는 구석, 위로 흐르는 띠, 유리에 비친 빛.
        float2 tv = glass(u, mid);
        float crt = inside(u, tv);
        if (crt > 0) {
            float2 e = tv - 0.5;
            float scan = 0.80 + 0.20 * cos(tv.y * u.tube.w / 3.0 * 2 * M_PI_F);
            float3 mask = 0.90 + 0.10 * cos((in.at.x / u.scale / 1.5 + float3(0, 1, 2) / 3) * 2 * M_PI_F);
            float pass = fract(tv.y + u.time * 0.11), band = pow(pass, 14.0) * smoothstep(1.0, 0.95, pass) * u.ambient;
            float corner = 1.06 - 0.80 * pow(dot(e, e) * 1.6, 1.5);
            float hum = 1 + 0.012 * sin(u.time * 47) * u.ambient;
            float shine = smoothstep(0.75, 0.0, tv.x * 0.7 + tv.y * 1.5) * 0.045;
            float3 lit = c.rgb * scan * mask * 1.34 * corner * hum * (1 + 0.16 * band) + float3(1.0, 0.62, 0.30) * (0.018 * band + shine) + grain * 0.12;
            c.rgb = mix(c.rgb * line * 1.08, lit, crt);
        } else c.rgb *= line * (1.08 + 0.10 * roll + 0.75 * sweep + grain);
        float4 g = glow.sample(S, mid), h = haze.sample(S, mid);
        float breath = 1 + 0.05 * sin(u.time * 1.7) * u.ambient;
        float3 light = (g.rgb * 0.34 + h.rgb * 0.62) * breath * (1 + 0.6 * sweep);
        // 열릴 때 퍼져 나가는 빛 한 겹, 글자를 칠 때 가운데 팔각형에서 고리로 번지는 잔물결.
        float front = (away - u.enter * 2300) / 11, wave = exp(-front * front) * pow(saturate(1 - u.enter / 0.38), 1.5) * 0.5;
        float edge = (away - 118 - u.ping * 420) / 9, ripple = exp(-edge * edge) * saturate(1 - u.ping / 0.32) * step(116, away) * 0.5;
        // 유리의 테: 가는 선 하나와 그 둘레의 옅은 빛.
        float side_ = rim(u, tv), shown = smoothstep(0.10, 0.26, min(u.enter - 0.06, u.swap));
        light += float3(1.0, 0.60, 0.24) * (exp(-side_ * side_ / 1.6) * 1.1 + exp(-abs(side_) / 9) * 0.20) * shown * step(side_, 200.0);
        light += float3(1.0, 0.52, 0.16) * (wave + ripple) * (1 - u.leave);
        float off = u.leave * (1 - u.launch);
        c.rgb *= 1 + 1.4 * off; light *= 1 + 1.2 * off;
        // 뒤 화면은 `Night` 가 통째로 어둡게 한다. 여기서는 빛 둘레만 조금 더 가라앉힌다.
        float2 m = abs(q);
        float shade = min(0.62, h.a * 1.5) * (1 - smoothstep(0.9, 1.0, max(m.x, m.y)));
        float3 dark = float3(0.030, 0.012, 0.004) * shade + (grain * 0.05) * shade;
        float4 o = float4(c.rgb + dark * (1 - c.a), c.a + shade * (1 - c.a));
        o.rgb += light * mix(1 - c.a * 0.72, 0.55, crt);
        o.a = min(1.0, o.a + max(light.r, light.g) * 0.35);
        // 접힌 자리에 남는 빛줄기.
        float2 p = (q * k * 0.5 + 0.5) * u.size - u.dial;
        float len = mix(620.0, 14.0, smoothstep(0.5, 1.0, off)), thin = exp(-p.y * p.y / 5) + 0.35 * exp(-p.y * p.y / 90);
        float ray = smoothstep(0.3, 0.6, off) * thin * exp(-p.x * p.x / (len * len));
        o = min(o + float4(float3(1.0, 0.80, 0.50) * ray, ray), float4(1));
        return o * (1 - smoothstep(0.82, 1.0, u.leave));
    }
    """
}
