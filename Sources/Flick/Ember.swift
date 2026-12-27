import AppKit
import MetalKit
import SwiftUI

/// What the flame should look like. The renderer glides towards it.
@MainActor
final class Flame {
    /// Middle and size in points, from the top left.
    var at = CGPoint(x: 450, y: 250), size: CGFloat = 230
    /// How much of the spark burns, bottom to top, 0 to 1.
    var heat: Float = 0
    /// Sound, 0 to 1: the hum or the user's voice.
    var level: () -> Float = { 0 }
    /// Download ring around it, below 0 for none.
    var ring: Float = -1
    /// Jumps instead of gliding, for the first frame.
    var jump = true
    /// The intro begins with a dark coal that catches fire.
    var cold = false
    fileprivate var burst = -100.0
    func flare() { burst = CACurrentMediaTime() }
}

/// The logo as a living flame, drawn by the GPU: heat, glow, sound rings and rising sparks.
struct EmberView: NSViewRepresentable {
    let flame: Flame
    func makeNSView(context: Context) -> MTKView {
        let v = MTKView(frame: .zero, device: context.coordinator.device)
        v.colorPixelFormat = .bgra8Unorm; v.preferredFramesPerSecond = 60
        v.delegate = context.coordinator
        v.setAccessibilityElement(false)
        return v
    }
    func updateNSView(_: MTKView, context _: Context) {}
    func makeCoordinator() -> Painter { Painter(flame) }

    @MainActor final class Painter: NSObject, MTKViewDelegate {
        let device = MTLCreateSystemDefaultDevice()
        private let flame: Flame
        private let queue: MTLCommandQueue?
        private var pipe: MTLRenderPipelineState?, shape: MTLTexture?
        private var now = Dials(), last = CACurrentMediaTime(), lit = 0.0, clock: Float = 0

        struct Dials { var at = SIMD2<Float>(), size: Float = 1, time: Float = 0, heat: Float = 0, level: Float = 0, ring: Float = -1, burst: Float = 100, calm: Float = 1, px: Float = 2 }

        init(_ f: Flame) {
            flame = f; queue = device?.makeCommandQueue()
            super.init()
            guard let device else { return }
            Task.detached {
                let s = EmberView.distances(device)
                let d = MTLRenderPipelineDescriptor()
                do {
                    let lib = try await device.makeLibrary(source: EmberView.shader, options: nil)
                    d.vertexFunction = lib.makeFunction(name: "corner"); d.fragmentFunction = lib.makeFunction(name: "ember")
                    d.colorAttachments[0].pixelFormat = .bgra8Unorm
                    let p = try await device.makeRenderPipelineState(descriptor: d)
                    await MainActor.run { self.shape = s; self.pipe = p; self.last = CACurrentMediaTime() }
                } catch { NSLog("Flick: the flame can't be drawn here. %@", "\(error)") }
            }
        }

        func mtkView(_: MTKView, drawableSizeWillChange _: CGSize) {}
        func draw(in v: MTKView) {
            guard let pipe, let shape, let w = v.window, w.occlusionState.contains(.visible), v.bounds.width > 0,
                  let pass = v.currentRenderPassDescriptor, let show = v.currentDrawable, let b = queue?.makeCommandBuffer(), let e = b.makeRenderCommandEncoder(descriptor: pass) else { return }
            let t = CACurrentMediaTime(), dt = Float(min(0.05, t - last)); last = t
            let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
            func glide(_ a: Float, _ b: Float, _ speed: Float) -> Float { flame.jump ? b : a + (b - a) * (1 - exp(-dt * speed)) }
            now.at = [glide(now.at.x, Float(flame.at.x), 3.4), glide(now.at.y, Float(flame.at.y), 3.4)]
            now.size = glide(now.size, Float(flame.size), 3.4)
            if flame.cold { now.heat = 0; flame.cold = false; lit = t + 0.7 }
            else if t > lit { now.heat = glide(now.heat, flame.heat, 1.9) }
            let l = min(1, max(0, flame.level())); now.level += (l - now.level) * (1 - exp(-dt * (l > now.level ? 14 : 5)))
            now.ring = flame.ring < 0 ? -1 : now.ring < 0 ? flame.ring : glide(now.ring, flame.ring, 5)
            clock += dt * (still ? 0.12 : 1)
            now.time = clock; now.burst = still ? 100 : Float(t - flame.burst); now.calm = still ? 0.2 : 1
            now.px = Float(v.drawableSize.width / v.bounds.width)
            flame.jump = false
            e.setRenderPipelineState(pipe); e.setFragmentTexture(shape, index: 0)
            e.setFragmentBytes(&now, length: MemoryLayout<Dials>.stride, index: 0)
            e.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            e.endEncoding(); b.present(show); b.commit()
        }
    }

    // MARK: Shape

    /// How far every point is from the edge of the spark (red) and of the pointer in it (green). 1 is the width of the logo, the picture reaches half a logo further on each side.
    nonisolated private static func distances(_ device: MTLDevice) -> MTLTexture? {
        let n = 1024, k = CGFloat(n) / 2
        func field(_ paint: (CGContext) -> Void) -> [Float] {
            var px = [UInt8](repeating: 0, count: n * n)
            px.withUnsafeMutableBytes { m in
                let c = CGContext(data: m.baseAddress, width: n, height: n, bitsPerComponent: 8, bytesPerRow: n, space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0)!
                c.setFillColor(gray: 1, alpha: 1); c.setStrokeColor(gray: 1, alpha: 1)
                c.translateBy(x: k / 2, y: k / 2)
                paint(c)
            }
            let out = spread(px.map { $0 > 127 ? 0 : 1e9 }, n), inn = spread(px.map { $0 > 127 ? 1e9 : 0 }, n)
            return zip(out, inn).map { ($0.squareRoot() - $1.squareRoot()) / Float(k) }
        }
        let body = field { $0.addPath(Look.spark(k)); $0.fillPath() }
        let tip = field { c in
            // The same place and size as in Resources/mark.svg.
            c.translateBy(x: (418 - 182) / 660 * k, y: k - (476 - 188) / 660 * k)
            c.setLineJoin(.round); c.setLineWidth(88 * 0.84 / 660 * k)
            c.addPath(Look.pointer(250 * 0.84 / 660 * k, flip: true)); c.drawPath(using: .fillStroke)
        }
        let d = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg32Float, width: n, height: n, mipmapped: false)
        guard let t = device.makeTexture(descriptor: d) else { return nil }
        var both = [Float](repeating: 0, count: n * n * 2)
        for i in 0..<(n * n) { both[i * 2] = body[i]; both[i * 2 + 1] = tip[i] }
        t.replace(region: MTLRegionMake2D(0, 0, n, n), mipmapLevel: 0, withBytes: both, bytesPerRow: n * 8)
        return t
    }

    /// Squared distance to the nearest zero, rows first and then columns (Felzenszwalb and Huttenlocher).
    nonisolated private static func spread(_ f: [Float], _ n: Int) -> [Float] {
        var g = f, v = [Int](repeating: 0, count: n), z = [Float](repeating: 0, count: n + 1), line = [Float](repeating: 0, count: n)
        for pass in 0..<2 {
            for r in 0..<n {
                func at(_ i: Int) -> Int { pass == 0 ? r * n + i : i * n + r }
                for i in 0..<n { line[i] = g[at(i)] }
                var k = 0; v[0] = 0; z[0] = -.infinity; z[1] = .infinity
                for q in 1..<n {
                    func cross() -> Float { ((line[q] + Float(q * q)) - (line[v[k]] + Float(v[k] * v[k]))) / Float(2 * (q - v[k])) }
                    var s = cross()
                    while k > 0, s <= z[k] { k -= 1; s = cross() }
                    k += 1; v[k] = q; z[k] = s; z[k + 1] = .infinity
                }
                k = 0
                for q in 0..<n { while z[k + 1] < Float(q) { k += 1 }; let d = Float(q - v[k]); g[at(q)] = d * d + line[v[k]] }
            }
        }
        return g
    }

    nonisolated private static let shader = """
    #include <metal_stdlib>
    using namespace metal;
    struct Dials { float2 at; float size, time, heat, level, ring, burst, calm, px; };

    vertex float4 corner(uint i [[vertex_id]]) { return float4(float2((i << 1) & 2, i & 2) * 2 - 1, 0, 1); }

    static float hash(float2 p) { p = fract(p * float2(123.34, 456.21)); p += dot(p, p + 45.32); return fract(p.x * p.y); }
    static float noise(float2 p) {
        float2 i = floor(p), f = fract(p); f = f * f * (3 - 2 * f);
        return mix(mix(hash(i), hash(i + float2(1, 0)), f.x), mix(hash(i + float2(0, 1)), hash(i + 1), f.x), f.y);
    }
    static float cloud(float2 p) { float s = 0, a = .5; for (int i = 0; i < 4; i++) { s += a * noise(p); p = p * 2.03 + 17.1; a *= .5; } return s; }

    fragment float4 ember(float4 pos [[position]], constant Dials &u [[buffer(0)]], texture2d<float> shape [[texture(0)]]) {
        constexpr sampler s(filter::linear, address::clamp_to_edge);
        const float3 gold = float3(1, .86, .5), orange = float3(1, .478, .227), red = float3(.93, .19, .25), wine = float3(.62, .08, .27);
        float2 p = pos.xy / u.px, off = (p - u.at) / u.size;      // 0,0 is the middle of the spark, 1 is its width
        float2 q = off + .5;
        float t = u.time, r = length(off), sound = u.level;

        // The tip dances, the belly barely moves.
        float up = smoothstep(.8, -.05, q.y), wild = u.calm * (.25 + .75 * u.heat + .7 * sound);
        float2 w = q;
        w.x += (noise(float2(q.y * 2.4 + t * 1.45, t * .5)) - .5) * .17 * up * up * wild;
        w.y += (noise(float2(q.x * 3.1 - t * .3, t * 1.7)) - .5) * .08 * up * wild;
        w = (w - .5) * (1 - .025 * sound) + .5;
        float2 c = (w + .5) / 2, in = clamp(c, .004, .996);
        float d = shape.sample(s, in).r + length(c - in) * 2;
        float2 c2 = (q + .5) / 2;
        float dp = shape.sample(s, clamp(c2, .004, .996)).g;
        float soft = 1.1 / (u.size * u.px);

        // Behind everything: almost black, a little warm around the fire.
        float3 col = float3(.034, .033, .036) + orange * .055 * exp(-r * r * .55) * (.35 + .65 * u.heat);
        float outside = max(d, 0.);
        col += orange * (.42 * exp(-outside * 7.5) + .15 * exp(-outside * 2.3)) * (.10 + .75 * u.heat) * (.72 + .6 * sound);
        col += red * .10 * exp(-outside * 1.2) * u.heat;

        // The hum, travelling outwards.
        float2 dir = off / max(r, .001);
        float rr = r + (noise(dir * 2.2 + float2(t * .5, -t * .35)) - .5) * (.05 + .16 * sound);
        float ph = rr * 5.2 - t * .55, edge = fwidth(ph);
        float ring = 1 - smoothstep(0., edge * 1.5, abs(fract(ph) - .5));
        col += mix(orange, gold, .3) * ring * smoothstep(.62, .9, r) * exp(-max(r - .75, 0.) * 1.75) * (.02 + .5 * sound);

        // Sparks on their way up.
        for (int i = 0; i < 3; i++) {
            float k = 5. + i * 2.6;
            float2 g = float2(off.x * k + sin(t * .5 + off.y * 3 + i) * .35, off.y * k + t * (.75 + .3 * i)), id = floor(g);
            float h = hash(id + i * 31.7);
            if (h < .66) continue;
            float2 at = .5 + .56 * (float2(hash(id + 3.1), hash(id + 7.7)) - .5);
            float dd = length(fract(g) - at) * u.size / k;
            float high = smoothstep(.45, -.1, off.y) * smoothstep(-1.75, -.55, off.y) * exp(-off.x * off.x * 2.6);
            float dot_ = exp(-dd * dd / (.5 + 1.4 * hash(id + 1.3)));
            col += mix(orange, gold, h) * dot_ * high * (.25 + .75 * u.heat) * u.heat * (.55 + .45 * sin(t * 5 + h * 40)) * step(0., d) * u.calm;
        }

        // A step was finished.
        if (u.burst < 3) {
            float wave = u.burst * 1.5 + .45, wide = .02 + u.burst * .06;
            col += mix(gold, orange, saturate(u.burst)) * exp(-pow((r - wave) / wide, 2.)) * .8 * exp(-u.burst * 2.1);
            col += orange * .4 * exp(-outside * 3.) * exp(-u.burst * 3.);
        }

        // The spark itself. It fills with fire from the bottom, the rest is glowing coal.
        float swirl = cloud(float2(q.x * 2.6, q.y * 2.2 + t * .55) + cloud(q * 3. + float2(0, t * .3)) * .9);
        float g = saturate(q.y * .92 + (swirl - .5) * .55 + (q.x - .5) * -.12);
        float3 fire = mix(gold, float3(1, .62, .26), smoothstep(.02, .3, g));
        fire = mix(fire, float3(1, .36, .2), smoothstep(.28, .66, g));
        fire = mix(fire, mix(red, wine, .25), smoothstep(.62, 1.02, g));
        fire += float3(1, .72, .38) * smoothstep(.055, 0., -d) * .34 * (1 - .5 * q.y);
        fire += float3(1, .6, .25) * smoothstep(-.05, -.3, d) * .10 + fire * .22 * sound;
        float crack = smoothstep(.52, .78, swirl);
        float3 coal = float3(.075, .05, .048) + red * .16 * crack + orange * .10 * crack * (.6 + .4 * sin(t * 1.3 + q.x * 5.)) + orange * .30 * smoothstep(.035, 0., -d);
        float line = q.y - (1.04 - 1.10 * u.heat) + (noise(float2(q.x * 4.5 + t * .8, t * .6)) - .5) * .11 * u.calm * (1 - smoothstep(.93, 1., u.heat));
        float lit = smoothstep(-.035, .045, line);
        float3 body = mix(coal, fire, lit) + gold * .55 * exp(-pow(line / .022, 2.)) * smoothstep(.03, .12, u.heat) * (1 - smoothstep(.9, 1., u.heat));
        col = mix(col, body, smoothstep(soft, -soft, d));

        // The pointer, cut out of the fire.
        float inP = smoothstep(soft, -soft, dp) * smoothstep(soft, -soft, d);
        float3 dark = float3(.085, .035, .04) + orange * .16 * smoothstep(-.06, 0., dp) * lit;
        col = mix(col, dark, inP);

        // Download ring.
        if (u.ring >= 0) {
            float R = .86, a = fract(atan2(off.x, -off.y) / 6.2831853), band = 1 - smoothstep(.0045, .0045 + soft * 2, abs(r - R));
            float full = step(a, u.ring);
            col += band * mix(float3(.13), mix(orange, gold, .25), full);
            float2 head = float2(sin(u.ring * 6.2831853), -cos(u.ring * 6.2831853)) * R;
            col += gold * exp(-pow(length(off - head) * 34, 2.)) * .9 + orange * exp(-length(off - head) * 14) * .3;
        }
        col += (hash(pos.xy + fract(t)) - .5) / 200;               // hides steps in the dark parts
        return float4(saturate(col), 1);
    }
    """
}
