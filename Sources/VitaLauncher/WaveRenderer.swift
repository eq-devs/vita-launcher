import AppKit
import Metal
import QuartzCore
import VitaCore

/// The animated wave wallpaper: an original, procedural take on the classic console wave. Over a
/// soft vertical gradient in the page's colour, three translucent light ribbons made of layered
/// sine waves drift slowly left to right, with a faint twinkling dust around them. One
/// full-screen fragment shader on the GPU, drawn at half the Retina resolution (it is soft
/// anyway), so the main thread only encodes one draw call a frame.
final class WaveRenderer {
    let layer = CAMetalLayer()
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState

    private struct Uniforms {
        var res: SIMD2<Float>
        var time: Float
        var style: Float
        var base: SIMD4<Float>
        var scroll: Float
        var pad0: Float = 0, pad1: Float = 0, pad2: Float = 0
    }

    /// What to draw: the shader style (see `Wallpaper`), its colour, and how far the pattern
    /// has scrolled with the pages (0 when parallax is off).
    struct Params: Equatable {
        var style = 0
        var color = WavePalette.RGB(0.6, 0.63, 0.68)
        var scroll = 0.0
    }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        do {
            let lib = try device.makeLibrary(source: Self.shader, options: nil)
            let d = MTLRenderPipelineDescriptor()
            d.vertexFunction = lib.makeFunction(name: "waveVertex")
            d.fragmentFunction = lib.makeFunction(name: "waveFragment")
            d.colorAttachments[0].pixelFormat = .bgra8Unorm
            pipeline = try device.makeRenderPipelineState(descriptor: d)
        } catch {
            NSLog("wave shader: \(error)")
            return nil
        }
        self.device = device
        self.queue = queue
        layer.device = device
        layer.pixelFormat = .bgra8Unorm
        layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        layer.framebufferOnly = true
        layer.isOpaque = true
        layer.maximumDrawableCount = 3
        layer.contentsScale = 1                   // half resolution on Retina
        layer.actions = HomeView.noActions
    }

    // Frames are drawn on their own queue: waiting for a free drawable (the window server holds
    // them while it composites) must never stall the main thread, where it delayed the bubbles.
    private let drawQueue = DispatchQueue(label: "vita.wave.draw", qos: .userInteractive)
    private var drawing = false                     // main thread only
    /// Headless runs draw in step with their virtual clock, so every frame is deterministic.
    static var synchronous = false
    private var pending: (time: Double, params: Params)?

    /// What the layer shows (the last frame presented): headless checks composite with it.
    private(set) var shown: (time: Double, params: Params)?
    /// Headless: a frame asked for with `draw` reaches the layer one frame later, as on screen.
    private var queued: (time: Double, params: Params)?

    private func sizeDrawable() -> Bool {
        let size = layer.bounds.size
        guard size.width > 1, size.height > 1 else { return false }
        let px = CGSize(width: (size.width * layer.contentsScale).rounded(), height: (size.height * layer.contentsScale).rounded())
        if layer.drawableSize != px { layer.drawableSize = px }
        return true
    }

    /// Draws one frame into the layer. `time` drives the drift; `color` is the page tone.
    /// If the previous frame is still being drawn, this one follows it (the latest wins).
    /// The frame appears a frame or so later (it is drawn off the main thread).
    func draw(time: Double, _ p: Params) {
        guard sizeDrawable() else { return }
        if Self.synchronous { queued = (time, p); return }
        if layer.presentsWithTransaction { layer.presentsWithTransaction = false }
        shown = (time, p)
        if drawing { pending = (time, p); return }
        drawing = true
        drawQueue.async { [self] in
            render(time: time, p)
            DispatchQueue.main.async { [self] in
                drawing = false
                if let next = pending { pending = nil; draw(time: next.time, next.params) }
            }
        }
    }

    /// Headless: the frame asked for last frame reaches the layer now.
    func presentQueued() {
        guard let q = queued else { return }
        queued = nil
        render(time: q.time, q.params)
        shown = q
    }

    /// Draws a frame now, on the main thread, and shows it in the same Core Animation
    /// transaction as the layer changes made with it (unhiding, swapping, fading). For the first
    /// frame of a wallpaper that was not showing: drawn the usual way, the layer would show its
    /// old picture (another wallpaper, or nothing) for a frame, which flashed between pages
    /// with different wallpapers. Any frame still being drawn is finished first and dropped.
    func drawNow(time: Double, _ p: Params) {
        guard sizeDrawable() else { return }
        shown = (time, p)
        if Self.synchronous { queued = nil; render(time: time, p); return }
        pending = nil
        layer.presentsWithTransaction = true          // reset by the next `draw`, after this transaction
        // Wait for a frame being drawn on the draw queue, so it can't land after this one.
        let drawable: CAMetalDrawable? = drawQueue.sync { [self] in
            let wait = CACurrentMediaTime()
            guard let drawable = layer.nextDrawable(), let cb = queue.makeCommandBuffer() else { return nil }
            WaveTiming.shared.drew(waitMs: (CACurrentMediaTime() - wait) * 1000, now: true)
            let id = ObjectIdentifier(self)
            drawable.addPresentedHandler { WaveTiming.shared.presented(id, at: $0.presentedTime) }
            encode(cb, target: drawable.texture, time: time, p)
            cb.commit()
            cb.waitUntilScheduled()
            return drawable
        }
        drawable?.present()                            // on the main thread, with its transaction
    }

    private func render(time: Double, _ p: Params) {
        let wait = CACurrentMediaTime()
        guard let drawable = layer.nextDrawable(), let cb = queue.makeCommandBuffer() else { return }
        let id = ObjectIdentifier(self)
        WaveTiming.shared.drew(waitMs: (CACurrentMediaTime() - wait) * 1000)
        drawable.addPresentedHandler { WaveTiming.shared.presented(id, at: $0.presentedTime) }
        encode(cb, target: drawable.texture, time: time, p)
        cb.present(drawable)
        cb.commit()
    }

    /// Renders a frame off screen (for headless checks and screenshots).
    func image(width: Int, height: Int, time: Double, _ p: Params) -> CGImage? {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget]
        td.storageMode = .managed
        guard let tex = device.makeTexture(descriptor: td), let cb = queue.makeCommandBuffer() else { return nil }
        encode(cb, target: tex, time: time, p)
        if let blit = cb.makeBlitCommandEncoder() { blit.synchronize(resource: tex); blit.endEncoding() }
        cb.commit()
        cb.waitUntilCompleted()
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        tex.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        guard let ctx = CGContext(data: &bytes, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                  space: CGColorSpace.sRGBSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        return ctx.makeImage()
    }

    /// GPU time of one frame at this size, ms (for `--perf`). Uses a private texture, like the screen.
    func gpuFrameMs(width: Int, height: Int, time: Double, _ p: Params) -> Double? {
        let td = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        td.usage = [.renderTarget]
        td.storageMode = .private
        guard let tex = device.makeTexture(descriptor: td), let cb = queue.makeCommandBuffer() else { return nil }
        encode(cb, target: tex, time: time, p)
        cb.commit()
        cb.waitUntilCompleted()
        return (cb.gpuEndTime - cb.gpuStartTime) * 1000
    }

    private func encode(_ cb: MTLCommandBuffer, target: MTLTexture, time: Double, _ p: Params) {
        let rp = MTLRenderPassDescriptor()
        rp.colorAttachments[0].texture = target
        rp.colorAttachments[0].loadAction = .dontCare
        rp.colorAttachments[0].storeAction = .store
        guard let enc = cb.makeRenderCommandEncoder(descriptor: rp) else { return }
        // Wrap the clock so float precision never degrades (the motion has no exact period, so
        // the wrap point is chosen far away: once every ~2.8 hours).
        var u = Uniforms(res: SIMD2(Float(target.width), Float(target.height)),
                         time: Float(time.truncatingRemainder(dividingBy: 10_000)), style: Float(p.style),
                         base: SIMD4(Float(p.color.r), Float(p.color.g), Float(p.color.b), 1), scroll: Float(p.scroll))
        enc.setRenderPipelineState(pipeline)
        enc.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        enc.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        enc.endEncoding()
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms { float2 res; float time; float style; float4 base; float scroll; float pad0, pad1, pad2; };
    struct VOut { float4 pos [[position]]; float2 uv; };

    vertex VOut waveVertex(uint vid [[vertex_id]]) {
        float2 p = float2((vid << 1) & 2, vid & 2);          // one triangle covering the screen
        VOut o;
        o.pos = float4(p * 2.0 - 1.0, 0.0, 1.0);
        o.uv = p;                                            // y = 0 at the bottom
        return o;
    }

    static float hash21(float2 p) {
        p = fract(p * float2(123.34, 456.21));
        p += dot(p, p + 45.32);
        return fract(p.x * p.y);
    }

    // The centre line of a ribbon: three sines of different length and speed.
    static float wave(float x, float t, float k) {
        return 0.070 * sin(x * 1.90 + t * 0.21 + k * 1.70)
             + 0.042 * sin(x * 3.70 - t * 0.29 + k * 2.90)
             + 0.018 * sin(x * 7.30 + t * 0.43 + k * 0.60);
    }

    // Twinkling dust: sparse points drifting right; `band` limits them to around y = centre.
    static float dust(float x, float y, float t, float scale, float centre, float band) {
        float2 q = float2(x - t * 0.018, y) * scale;
        float2 id = floor(q);
        float2 f = fract(q);
        float r = hash21(id);
        if (r < 0.82) return 0.0;
        float2 p = float2(hash21(id + 1.31), hash21(id + 7.17)) * 0.8 + 0.1;
        float tw = 0.5 + 0.5 * sin(t * (0.8 + r * 2.0) + r * 60.0);
        float near = band > 0.0 ? exp(-pow((y - centre) / band, 2.0)) : 1.0;
        return smoothstep(0.09, 0.0, length(f - p)) * tw * near;
    }

    // Styles 0 (wave) and 1 (night wave): light ribbons over a gradient.
    static float3 ribbons(float2 uv, float x, float t, float3 base, float scroll, bool night) {
        float3 top = night ? base * 1.25 : mix(base, float3(1.0), 0.12);
        float3 bottom = night ? base * 0.22 : base * 0.38;
        float3 col = mix(bottom, top, smoothstep(-0.1, 1.05, uv.y));
        float2 gc = float2(0.2, 0.9);
        float glow = exp(-dot(uv - gc, uv - gc) * 2.2);
        col = mix(col, mix(base, float3(1.0), 0.45), glow * (night ? 0.08 : 0.22));
        float3 light = night ? float3(0.70, 0.82, 1.0) : mix(float3(1.0), base, 0.18);
        float centre = 0.44 + scroll;
        float sum = 0.0;
        for (int k = 0; k < 3; k++) {
            float fk = float(k);
            float xs = x - t * (0.030 + 0.012 * fk);                 // drifts left to right
            float shift = (fk - 1.0) * 0.045;
            float ya = centre + shift + wave(xs, t, fk);
            float yb = centre + shift - 0.035 + wave(xs * 1.13 + 0.7, t * 1.08, fk + 3.1);
            float lo = min(ya, yb), hi = max(ya, yb);
            float inside = smoothstep(lo - 0.004, lo + 0.004, uv.y) * (1.0 - smoothstep(hi - 0.004, hi + 0.004, uv.y));
            float sheet = inside * (0.05 + 0.10 * (1.0 - smoothstep(0.0, 0.12, hi - lo)));
            float edges = 0.30 * exp(-abs(uv.y - ya) * 260.0) + 0.16 * exp(-abs(uv.y - yb) * 220.0);
            float halo = 0.05 * exp(-pow((uv.y - (ya + yb) * 0.5) / 0.10, 2.0));
            sum += (sheet + edges + halo) * (0.85 - 0.2 * fk);
        }
        col += light * sum * (night ? 0.65 : 1.0);
        col += light * dust(x, uv.y, t, 26.0, centre, night ? 0.0 : 0.22) * (night ? 0.55 : 0.45);
        return col;
    }

    // Style 2: soft light. A pastel gradient with big, blurred glowing dots floating upward.
    static float3 softLight(float2 uv, float x, float t, float3 base, float scroll) {
        // Pastel, but deep enough that white names stay readable.
        float3 top = mix(base, float3(1.0), 0.38) * 0.92;
        float3 bottom = mix(base.gbr * 0.6 + base * 0.4, float3(1.0), 0.12) * 0.80;
        float3 col = mix(bottom, top, smoothstep(0.0, 1.0, uv.y));
        for (int layer = 0; layer < 3; layer++) {
            float fl = float(layer);
            float cell = 0.20 + fl * 0.10;
            float2 q = float2(x + fl * 3.7, uv.y - scroll * (0.6 + fl * 0.4) - t * (0.010 + fl * 0.006)) / cell;
            float2 id = floor(q);
            float2 f = fract(q) - 0.5;
            float r = hash21(id + fl * 11.0);
            if (r < 0.55) continue;
            float2 c = (float2(hash21(id + 2.1), hash21(id + 5.3)) - 0.5) * 0.5;
            float2 sway = float2(sin(t * 0.3 + r * 20.0), cos(t * 0.23 + r * 13.0)) * 0.06;
            float rad = 0.16 + 0.18 * hash21(id + 8.8);
            float d = length(f - c - sway);
            float glow = exp(-pow(d / rad, 2.0) * 2.5);
            float pulse = 0.75 + 0.25 * sin(t * 0.5 + r * 30.0);
            col += mix(float3(1.0), base, 0.25) * glow * pulse * (0.22 - fl * 0.05);
        }
        return col;
    }

    // Style 3: liquid gradient. Large, saturated colour fields that flow into each other.
    static float3 liquid(float2 uv, float x, float t, float3 base, float scroll) {
        float2 p = float2(x, uv.y - scroll);
        p += 0.10 * float2(sin(p.y * 2.6 + t * 0.19), cos(p.x * 2.2 - t * 0.15));     // slow warp
        p += 0.05 * float2(sin(p.y * 5.3 - t * 0.23), cos(p.x * 4.7 + t * 0.21));
        float3 c0 = mix(base, float3(1.0), 0.10);
        float3 c1 = mix(base, float3(0.32, 0.20, 0.95), 0.75);
        float3 c2 = mix(base, float3(0.98, 0.30, 0.60), 0.70);
        float3 c3 = mix(base, float3(0.10, 0.80, 0.95), 0.65);
        float3 c4 = base * 0.35;
        float2 b0 = float2(0.30 + 0.25 * sin(t * 0.11), 0.78 + 0.12 * cos(t * 0.13));
        float2 b1 = float2(1.25 + 0.30 * cos(t * 0.09), 0.35 + 0.20 * sin(t * 0.12));
        float2 b2 = float2(0.55 + 0.35 * sin(t * 0.07 + 2.0), 0.18 + 0.10 * cos(t * 0.10));
        float2 b3 = float2(1.55 + 0.20 * sin(t * 0.13 + 1.0), 0.90 + 0.08 * sin(t * 0.08));
        float2 b4 = float2(0.95 + 0.30 * cos(t * 0.06 + 0.5), 0.55 + 0.15 * sin(t * 0.09 + 1.3));
        float w0 = exp(-dot(p - b0, p - b0) * 4.0);
        float w1 = exp(-dot(p - b1, p - b1) * 3.2);
        float w2 = exp(-dot(p - b2, p - b2) * 4.5);
        float w3 = exp(-dot(p - b3, p - b3) * 5.0);
        float w4 = exp(-dot(p - b4, p - b4) * 6.0) * 0.8;
        float3 col = (c0 * w0 + c1 * w1 + c2 * w2 + c3 * w3 + c4 * w4 + base * 0.02) / (w0 + w1 + w2 + w3 + w4 + 0.02);
        float sheen = pow(max(0.0, sin(p.x * 1.6 + p.y * 2.4 + t * 0.18)), 12.0);
        col = mix(col, float3(1.0), sheen * 0.10);
        return col * (0.80 + 0.25 * uv.y);
    }

    // Style 4: geometric facets. A low-poly sheet of triangles shaded like folded glass.
    static float3 facets(float2 uv, float x, float3 base, float scroll) {
        float2 p = float2(x, uv.y - scroll) / 0.16;
        float2 id = floor(p);
        float2 f = fract(p);
        bool upper = f.x + f.y > 1.0;                        // each square splits into two triangles
        float r = hash21(id * 1.7 + (upper ? 0.37 : 0.0));
        float light = 0.78 + 0.34 * r;
        float3 grad = mix(base * 0.45, mix(base, float3(1.0), 0.25), smoothstep(-0.2, 1.2, uv.y * 0.8 + (1.0 - uv.x) * 0.4));
        float3 col = grad * light;
        float edge = min(min(f.x, f.y), abs(f.x + f.y - 1.0) * 0.7071);
        col += float3(1.0) * (1.0 - smoothstep(0.0, 0.018, edge)) * 0.035;   // faint seams
        return col;
    }

    // Style 5: aurora. Glowing curtains with vertical rays over a night sky.
    static float3 aurora(float2 uv, float x, float t, float3 base, float scroll) {
        float y = uv.y - scroll;
        float3 col = mix(float3(0.01, 0.02, 0.05), float3(0.03, 0.06, 0.14), smoothstep(0.0, 1.0, uv.y));
        for (int k = 0; k < 2; k++) {
            float fk = float(k);
            float y0 = 0.52 + fk * 0.12 + 0.08 * sin(x * 1.3 + t * 0.07 + fk * 2.0) + 0.04 * sin(x * 3.1 - t * 0.11 + fk);
            float above = y - y0;
            float body = above > 0.0 ? exp(-above * (5.0 + fk * 3.0)) : exp(above * 60.0);
            float rays = 0.62 + 0.22 * sin(x * (23.0 + fk * 7.0) + 3.0 * sin(x * 1.7 + t * 0.10 + fk))
                       + 0.16 * sin(x * (57.0 - fk * 11.0) + 2.0 * sin(x * 4.1 - t * 0.13) + t * 0.07);
            float3 tint = mix(base, float3(0.55, 0.30, 0.95), smoothstep(0.05, 0.45, above));
            col += tint * body * rays * (0.50 - fk * 0.18);
            col += tint * 0.10 * exp(-pow((y - y0 - 0.12) / 0.22, 2.0));      // soft wash around it
        }
        col += float3(0.9, 0.95, 1.0) * dust(x * 1.7, uv.y, t * 0.3, 40.0, 0.0, 0.0) * 0.6 * smoothstep(0.35, 0.8, uv.y);
        return col;
    }

    // Style 6: plain dark gradient with a soft vignette.
    static float3 plain(float2 uv, float3 base) {
        float3 col = mix(base * 0.45, base * 1.35, smoothstep(0.0, 1.0, uv.y));
        float v = 1.0 - 0.35 * dot(uv - 0.5, uv - 0.5);
        return col * v;
    }

    // Style 7: a single-colour gradient swatch (the wave's background without the wave).
    static float3 solid(float2 uv, float3 base) {
        float3 col = mix(base * 0.40, mix(base, float3(1.0), 0.14), smoothstep(-0.1, 1.05, uv.y));
        float2 gc = float2(0.2, 0.9);
        float glow = exp(-dot(uv - gc, uv - gc) * 2.2);
        return mix(col, mix(base, float3(1.0), 0.45), glow * 0.22);
    }

    fragment float4 waveFragment(VOut in [[stage_in]], constant Uniforms& u [[buffer(0)]]) {
        float2 uv = in.uv;
        float x = uv.x * (u.res.x / u.res.y);
        float t = u.time;
        float3 base = u.base.rgb;
        int style = int(u.style + 0.5);
        float3 col;
        switch (style) {
            case 1: col = ribbons(uv, x, t, base, u.scroll, true); break;
            case 2: col = softLight(uv, x, t, base, u.scroll); break;
            case 3: col = liquid(uv, x, t, base, u.scroll); break;
            case 4: col = facets(uv, x, base, u.scroll); break;
            case 5: col = aurora(uv, x, t, base, u.scroll); break;
            case 6: col = plain(uv, base); break;
            case 7: col = solid(uv, base); break;
            default: col = ribbons(uv, x, t, base, u.scroll, false); break;
        }
        col += (hash21(in.pos.xy) - 0.5) / 255.0;                  // dither: no banding
        return float4(saturate(col), 1.0);
    }
    """
}

/// When each frame of the moving wallpaper actually reached the screen, and how long drawing it
/// waited for a free drawable: what someone looking at the wallpaper sees (for `stats`).
final class WaveTiming {
    static let shared = WaveTiming()
    private let lock = NSLock()
    private var shown: [ObjectIdentifier: [Double]] = [:]
    private var waits: [Double] = []
    private var dropped = 0
    private var drawnNow = 0

    func reset() { lock.lock(); shown = [:]; waits = []; dropped = 0; drawnNow = 0; lock.unlock() }
    func drew(waitMs: Double, now: Bool = false) { lock.lock(); waits.append(waitMs); if now { drawnNow += 1 }; lock.unlock() }
    func presented(_ id: ObjectIdentifier, at t: Double) {
        lock.lock(); defer { lock.unlock() }
        if t > 0 { shown[id, default: []].append(t) } else { dropped += 1 }
    }

    /// Gaps between frames that reached the screen (per wallpaper layer), p50/p99/max, and how
    /// many 60 Hz frames were missed.
    var summary: String {
        lock.lock(); defer { lock.unlock() }
        var gaps: [Double] = []
        for ts in shown.values where ts.count > 1 {
            let s = ts.sorted()
            for k in 1..<s.count { gaps.append((s[k] - s[k - 1]) * 1000) }
        }
        let g = gaps.sorted(), w = waits.sorted()
        func pct(_ a: [Double], _ q: Double) -> Double { a.isEmpty ? 0 : a[min(a.count - 1, Int(Double(a.count) * q))] }
        let missed = g.reduce(0) { $0 + max(0, Int(($1 / (1000.0 / 60)).rounded()) - 1) }
        let span = g.reduce(0, +) / 1000
        return String(format: "WAVE %d frames shown · %.1f fps · gap p50 %.1f p99 %.1f max %.1f ms · missed 60 Hz frames %d · not shown %d · drawable wait p50 %.2f p99 %.2f max %.2f ms · %d layers · drawn at once %d",
                      g.count, span > 0 ? Double(g.count) / span : 0, pct(g, 0.5), pct(g, 0.99), g.last ?? 0, missed, dropped,
                      pct(w, 0.5), pct(w, 0.99), w.last ?? 0, shown.count, drawnNow)
    }
}
