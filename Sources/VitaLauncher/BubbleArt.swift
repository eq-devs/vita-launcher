import AppKit
import CoreImage

/// Renders bubble bitmaps. Each app's icon is drawn once into a circle at the display's scale,
/// bulged like glass, with the gloss baked in, and cached by app path.
final class BubbleArt {
    private var cache: [String: CGImage] = [:]
    /// The bubbles of the size used before, kept so moving the launcher back and forth between
    /// two displays doesn't redraw every icon (and show empty balls meanwhile) each time.
    private var previous: (px: Int, cache: [String: CGImage]) = (0, [:])
    private let lock = NSLock()
    private(set) var pixelSize = 0

    /// Call when the diameter or the display scale changes.
    func prepare(diameter: CGFloat, scale: CGFloat) {
        let px = Int((diameter * scale).rounded())
        guard px != pixelSize else { return }
        lock.lock()
        let old = (pixelSize, cache)
        cache = previous.px == px ? previous.cache : [:]
        previous = old
        lock.unlock()
        pixelSize = px
    }

    func cached(_ app: AppEntry) -> CGImage? {
        lock.lock(); defer { lock.unlock() }
        return cache[app.artKey]
    }

    /// Thread-safe; renders and stores the bubble for `app` at the current size.
    @discardableResult
    func render(_ app: AppEntry) -> CGImage? {
        if let c = cached(app) { return c }
        let px = pixelSize
        guard px > 0, let img = autoreleasepool(invoking: { Self.renderBubble(app: app, px: px) }) else { return nil }
        lock.lock(); if px == pixelSize { cache[app.artKey] = img }; lock.unlock()
        return img
    }

    /// Drops the art of apps that are gone (uninstalled while the launcher runs). Keys are
    /// `AppEntry.artKey`s.
    func keepOnly(_ paths: Set<String>) {
        lock.lock()
        cache = cache.filter { paths.contains($0.key) }
        previous.cache = previous.cache.filter { paths.contains($0.key) }
        lock.unlock()
    }

    var cachedCount: Int { lock.lock(); defer { lock.unlock() }; return cache.count }

    // MARK: Drawing

    static func renderBubble(app: AppEntry, px: Int) -> CGImage? {
        if app.isFolder { return renderFolder(app.members, px: px) }
        guard let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let rect = CGRect(x: 0, y: 0, width: s, height: s)
        let icon = NSWorkspace.shared.icon(forFile: app.path)

        // Fill behind the icon with its average colour, so a squircle never shows corners.
        let fill = averageColor(of: icon) ?? CGColor(srgbRed: 0.25, green: 0.5, blue: 0.95, alpha: 1)
        ctx.addEllipse(in: rect)
        ctx.clip()
        ctx.setFillColor(fill)
        ctx.fill(rect)

        // macOS icons put the squircle in the middle ~80% of the canvas (the rest is margin
        // and shadow). Scale so the squircle itself is ~4% wider than the circle, which
        // hides its corners and the margin; plain "15% larger" left a grey ring.
        let iconSide = s * 1.30
        let iconRect = CGRect(x: (s - iconSide) / 2, y: (s - iconSide) / 2, width: iconSide, height: iconSide)
        // Draw the icon flat, then bulge it like an image seen through a glass sphere.
        guard let flat = CGContext.bitmap(px, px) else { return nil }
        let ns = NSGraphicsContext(cgContext: flat, flipped: false)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = ns
        ns.imageInterpolation = .high
        icon.draw(in: iconRect, from: .zero, operation: .sourceOver, fraction: 1,
                  respectFlipped: false, hints: [.ctm: AffineTransform.identity])
        NSGraphicsContext.restoreGraphicsState()
        if let flatImage = flat.makeImage() {
            ctx.draw(sphere(flatImage, size: s) ?? flatImage, in: rect)
        }
        // The glass shading is baked into the same bitmap: one image, one clean circular edge.
        if let gloss = gloss(px: px) { ctx.draw(gloss, in: rect) }
        return ctx.makeImage()
    }

    /// A folder: a clear glass ball (the wallpaper shows through it, a little
    /// brighter toward its rim) with its first apps as small round icons in a row across its
    /// upper part (measured in reference footage: each ~0.22 of the ball, centres ~0.27 of the
    /// way down; up to three, a fourth tucked lower on the arc).
    static func renderFolder(_ members: [AppEntry], px: Int) -> CGImage? {
        guard let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let rect = CGRect(x: 0, y: 0, width: s, height: s)
        let space = CGColorSpace.sRGBSpace
        func w(_ a: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: a) }
        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()
        // Clear glass: almost nothing in the middle, a soft bright band inside the rim.
        let c = CGPoint(x: s / 2, y: s / 2)
        let body = CGGradient(colorsSpace: space, colors: [w(0.10), w(0.13), w(0.30), w(0.52)] as CFArray,
                              locations: [0, 0.68, 0.92, 1])!
        ctx.drawRadialGradient(body, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2, options: [])
        // The icons (CG is y-up: "down from the top" is s minus).
        let mini = s * 0.22
        let spots: [CGPoint] = [CGPoint(x: 0.24, y: 0.30), CGPoint(x: 0.50, y: 0.25), CGPoint(x: 0.76, y: 0.30), CGPoint(x: 0.17, y: 0.52)]
        let ns = NSGraphicsContext(cgContext: ctx, flipped: false)
        for (k, m) in members.prefix(spots.count).enumerated() {
            let p = spots[k]
            let r = CGRect(x: p.x * s - mini / 2, y: s - p.y * s - mini / 2, width: mini, height: mini)
            let icon = NSWorkspace.shared.icon(forFile: m.path)
            ctx.saveGState()
            ctx.addEllipse(in: r)
            ctx.clip()
            ctx.setFillColor(averageColor(of: icon) ?? CGColor(srgbRed: 0.3, green: 0.5, blue: 0.9, alpha: 1))
            ctx.fill(r)
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = ns
            ns.imageInterpolation = .high
            icon.draw(in: r.insetBy(dx: -mini * 0.15, dy: -mini * 0.15), from: .zero, operation: .sourceOver, fraction: 1,
                      respectFlipped: false, hints: [.ctm: AffineTransform.identity])
            NSGraphicsContext.restoreGraphicsState()
            ctx.restoreGState()
        }
        // A soft highlight at the top left (no dark edge: the glass is clear).
        ctx.saveGState()
        ctx.translateBy(x: s * 0.34, y: s * 0.76)
        ctx.scaleBy(x: 1, y: 0.62)
        let hl = CGGradient(colorsSpace: space, colors: [w(0.42), w(0)] as CFArray, locations: [0, 1])!
        ctx.drawRadialGradient(hl, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: s * 0.24, options: [])
        ctx.restoreGState()
        ctx.restoreGState()
        // The fine bright rim.
        ctx.addEllipse(in: rect.insetBy(dx: s * 0.01, dy: s * 0.01))
        ctx.setStrokeColor(w(0.6))
        ctx.setLineWidth(max(1, s * 0.014))
        ctx.strokePath()
        return ctx.makeImage()
    }

    /// The open folder's big glass ring (the folder's bubble grown past the screen): clear, with
    /// a soft bright band inside its rim and a fine edge. Drawn once per size, at `px` across.
    private static var ringCache: (px: Int, image: CGImage?)?
    private static let ringLock = NSLock()
    static func ringImage(px: Int) -> CGImage? {
        ringLock.lock(); defer { ringLock.unlock() }
        if let r = ringCache, r.px == px { return r.image }
        guard px > 0, let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let space = CGColorSpace.sRGBSpace
        func w(_ a: CGFloat) -> CGColor { CGColor(srgbRed: 1, green: 1, blue: 1, alpha: a) }
        let c = CGPoint(x: s / 2, y: s / 2)
        let g = CGGradient(colorsSpace: space, colors: [w(0.02), w(0.035), w(0.14), w(0.30), w(0)] as CFArray,
                           locations: [0, 0.86, 0.975, 0.996, 1])!
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2, options: [])
        ctx.addEllipse(in: CGRect(x: 0, y: 0, width: s, height: s).insetBy(dx: s * 0.003, dy: s * 0.003))
        ctx.setStrokeColor(w(0.32))
        ctx.setLineWidth(max(1, s * 0.0016))
        ctx.strokePath()
        let img = ctx.makeImage()
        ringCache = (px, img)
        return img
    }

    /// The back button (bottom left while a folder is open): a dark glass disc with a white
    /// curved arrow, as on the Vita.
    static func backImage(px: Int) -> CGImage? {
        guard px > 0, let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let rect = CGRect(x: 0, y: 0, width: s, height: s)
        let space = CGColorSpace.sRGBSpace
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.42, green: 0.36, blue: 0.62, alpha: 0.95),
                                                        CGColor(srgbRed: 0.20, green: 0.16, blue: 0.34, alpha: 0.95)] as CFArray,
                           locations: [0, 1])!
        ctx.saveGState()
        ctx.addEllipse(in: rect.insetBy(dx: s * 0.04, dy: s * 0.04))
        ctx.clip()
        ctx.drawLinearGradient(g, start: CGPoint(x: 0, y: s), end: .zero, options: [])
        ctx.restoreGState()
        ctx.addEllipse(in: rect.insetBy(dx: s * 0.05, dy: s * 0.05))
        ctx.setStrokeColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 0.5))
        ctx.setLineWidth(max(1, s * 0.03))
        ctx.strokePath()
        // ↶: an arc open at the bottom left, an arrowhead at its left end (CG is y-up).
        ctx.setStrokeColor(.white)
        ctx.setFillColor(.white)
        ctx.setLineWidth(s * 0.085)
        ctx.setLineCap(.round)
        // ↶ : over the top from the left, down the right into a short tail; the arrowhead
        // points down at the left end.
        let c = CGPoint(x: s * 0.52, y: s * 0.47), r = s * 0.17
        ctx.move(to: CGPoint(x: c.x + r, y: c.y - s * 0.14))
        ctx.addLine(to: CGPoint(x: c.x + r, y: c.y))
        ctx.addArc(center: c, radius: r, startAngle: 0, endAngle: .pi, clockwise: false)
        ctx.strokePath()
        let tip = CGPoint(x: c.x - r, y: c.y - s * 0.17)
        ctx.move(to: tip)
        ctx.addLine(to: CGPoint(x: tip.x - s * 0.12, y: tip.y + s * 0.13))
        ctx.addLine(to: CGPoint(x: tip.x + s * 0.12, y: tip.y + s * 0.13))
        ctx.closePath()
        ctx.fillPath()
        return ctx.makeImage()
    }

    // MARK: Pre-baked shadow and names (no live shadows or text layout per frame)

    private static var shadowCache: (key: String, image: CGImage)?

    /// Soft navy shadow under a ball, drawn once per size. The layer is 1.3 diameters square.
    static func shadowImage(diameter d: CGFloat, scale: CGFloat) -> CGImage? {
        let key = "\(d)|\(scale)"
        if let c = shadowCache, c.key == key { return c.image }
        let px = Int((d * 1.3 * scale).rounded())
        guard px > 0, let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let space = CGColorSpace.sRGBSpace
        let g = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0, green: 0.05, blue: 0.2, alpha: 0.45),
                                                        CGColor(srgbRed: 0, green: 0.05, blue: 0.2, alpha: 0)] as CFArray,
                           locations: [0.62, 1])!
        let c = CGPoint(x: s / 2, y: s / 2)
        ctx.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: s / 2, options: [])
        let img = ctx.makeImage()
        if let img { shadowCache = (key, img) }
        return img
    }

    /// An app's name in white rounded type with a soft navy shadow, centred, truncated to fit.
    static func labelImage(_ name: String, fontSize: CGFloat, size: CGSize, scale: CGFloat) -> CGImage? {
        let w = Int((size.width * scale).rounded()), h = Int((size.height * scale).rounded())
        guard w > 0, h > 0, let ctx = CGContext.bitmap(w, h) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let base = NSFont.systemFont(ofSize: fontSize, weight: .medium)
        let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: fontSize) ?? base
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: NSColor.white]
        var line = CTLineCreateWithAttributedString(NSAttributedString(string: name, attributes: attrs))
        let room = Double(size.width - 8)
        if CTLineGetTypographicBounds(line, nil, nil, nil) > room,
           let t = CTLineCreateTruncatedLine(line, room, .end, CTLineCreateWithAttributedString(NSAttributedString(string: "…", attributes: attrs))) {
            line = t
        }
        let lw = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2.5,
                      color: CGColor(srgbRed: 0, green: 0.04, blue: 0.18, alpha: 0.85))
        ctx.textPosition = CGPoint(x: (size.width - lw) / 2, y: (size.height - fontSize) / 2 + fontSize * 0.2)
        CTLineDraw(line, ctx)
        return ctx.makeImage()
    }

    // The Core Image context holds ~70 MB of GPU resources once used, so it lives only while
    // a batch of bubbles renders (`beginBatch`/`endBatch`), not for the life of the app.
    private static let ciLock = NSLock()
    private static var ciShared: CIContext?
    private static var ciUsers = 0

    static func beginBatch() {
        ciLock.lock(); defer { ciLock.unlock() }
        if ciShared == nil { ciShared = CIContext(options: [.cacheIntermediates: false]) }
        ciUsers += 1
    }

    static func endBatch() {
        ciLock.lock(); defer { ciLock.unlock() }
        ciUsers = max(0, ciUsers - 1)
        if ciUsers == 0 { ciShared = nil }
    }

    private static func ciContext() -> CIContext {
        ciLock.lock(); defer { ciLock.unlock() }
        return ciShared ?? CIContext(options: [.cacheIntermediates: false])
    }

    /// The gloss is the same for every bubble of one size: drawn once per size.
    private static var glossCache: (px: Int, image: CGImage?)?
    private static func gloss(px: Int) -> CGImage? {
        ciLock.lock()
        if let g = glossCache, g.px == px { ciLock.unlock(); return g.image }
        ciLock.unlock()
        let img = renderGloss(px: px)
        ciLock.lock(); glossCache = (px, img); ciLock.unlock()
        return img
    }

    /// Fisheye: magnifies the middle and squeezes the edge, as a glass dome would.
    private static func sphere(_ image: CGImage, size s: CGFloat) -> CGImage? {
        let input = CIImage(cgImage: image)
        guard let f = CIFilter(name: "CIBumpDistortion") else { return nil }
        f.setValue(input, forKey: kCIInputImageKey)
        f.setValue(CIVector(x: s / 2, y: s / 2), forKey: kCIInputCenterKey)
        f.setValue(s * 0.5, forKey: kCIInputRadiusKey)
        f.setValue(0.32, forKey: kCIInputScaleKey)
        guard let out = f.outputImage else { return nil }
        return ciContext().createCGImage(out, from: CGRect(x: 0, y: 0, width: s, height: s))
    }

    private static func averageColor(of image: NSImage) -> CGColor? {
        var px = [UInt8](repeating: 0, count: 4)
        guard let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                  space: CGColorSpace.sRGBSpace,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        ctx.interpolationQuality = .medium
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        let a = CGFloat(px[3]) / 255
        guard a > 0.05 else { return nil }
        // Un-premultiply.
        return CGColor(srgbRed: CGFloat(px[0]) / 255 / a, green: CGFloat(px[1]) / 255 / a,
                       blue: CGFloat(px[2]) / 255 / a, alpha: 1)
    }

    /// Shared glass: darker toward the edge (more so at the bottom), a strong specular highlight
    /// top-left and a soft sheen over the top. Baked into every bubble bitmap.
    static func renderGloss(px: Int) -> CGImage? {
        guard let ctx = CGContext.bitmap(px, px) else { return nil }
        let s = CGFloat(px)
        let rect = CGRect(x: 0, y: 0, width: s, height: s)
        let space = CGColorSpace.sRGBSpace
        func c(_ w: CGFloat, _ a: CGFloat) -> CGColor { CGColor(srgbRed: w, green: w, blue: w, alpha: a) }
        func grad(_ cs: [CGColor], _ ls: [CGFloat]) -> CGGradient {
            CGGradient(colorsSpace: space, colors: cs as CFArray, locations: ls)!
        }

        ctx.saveGState()
        ctx.addEllipse(in: rect)
        ctx.clip()

        // Edge falloff, centred a little high so the bottom edge is darker (CG is y-up).
        let edgeC = CGPoint(x: s / 2, y: s * 0.56)
        ctx.drawRadialGradient(grad([c(0, 0), c(0, 0.06), c(0, 0.26)], [0.55, 0.82, 1]),
                               startCenter: edgeC, startRadius: 0, endCenter: edgeC, endRadius: s * 0.56, options: [.drawsAfterEndLocation])

        // Soft sheen over the top (golden: d/φ tall, its top d/φ⁴ under the bubble's top; CG is y-up).
        let phi: CGFloat = 1.618
        let capH = s / phi, capTop = s - s / pow(phi, 4)
        let cap = CGRect(x: s * 0.12, y: capTop - capH, width: s * 0.76, height: capH)
        ctx.saveGState()
        ctx.addEllipse(in: cap)
        ctx.clip()
        ctx.drawLinearGradient(grad([c(1, 0.42), c(1, 0)], [0, 1]),
                               start: CGPoint(x: 0, y: cap.maxY), end: CGPoint(x: 0, y: cap.minY), options: [])
        ctx.restoreGState()

        // Specular highlight, top-left: a tilted soft oval.
        ctx.saveGState()
        ctx.translateBy(x: s * 0.33, y: s * 0.74)
        ctx.rotate(by: .pi / 6)
        ctx.scaleBy(x: 1.7, y: 1)
        ctx.drawRadialGradient(grad([c(1, 0.95), c(1, 0.5), c(1, 0)], [0, 0.35, 1]),
                               startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: s * 0.12, options: [])
        ctx.restoreGState()
        ctx.restoreGState()
        // No rim stroke or rim light: a separate outline aliased and slipped during the tilt.
        return ctx.makeImage()
    }
}
