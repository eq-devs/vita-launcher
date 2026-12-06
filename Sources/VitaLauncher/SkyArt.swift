import CoreGraphics

/// The sky wallpaper: deep navy at the top, a bright soft cloud band a little
/// below the middle, lighter sky blue underneath. Drawn once per screen size.
enum SkyArt {
    private static func color(_ hex: UInt32, _ a: CGFloat = 1) -> CGColor {
        CGColor(srgbRed: CGFloat((hex >> 16) & 0xff) / 255, green: CGFloat((hex >> 8) & 0xff) / 255,
                blue: CGFloat(hex & 0xff) / 255, alpha: a)
    }

    /// Base gradient plus the static part of the cloud band. Rendered at 1/2 scale; it is soft anyway.
    static func sky(width: CGFloat, height: CGFloat, extra: CGFloat = 1.3) -> CGImage? {
        let w = max(2, Int(width)), h = max(2, Int(height))
        guard let ctx = CGContext.bitmap(w, h) else { return nil }
        let space = CGColorSpace.sRGBSpace
        // CG is y-up: location 0 = bottom of the screen.
        // Measured on the reference at x = 100 (docs/design/measurements.md), y-down
        // pixel rows of a 1080 frame converted to y-up locations.
        let stops: [(CGFloat, UInt32)] = [
            (0.000, 0x006fb5), (0.056, 0x0979bb), (0.111, 0x2989c3), (0.167, 0x5aaad6), (0.222, 0x9cd0e9),
            (0.278, 0x96cce4), (0.333, 0x6cb1d8), (0.389, 0x95cbe8), (0.444, 0x83b8dc), (0.500, 0x2c65ab),
            (0.556, 0x01398a), (0.611, 0x00307e), (0.722, 0x002366), (0.833, 0x001b55), (0.944, 0x001648),
            (1.000, 0x001648),
        ]
        // The picture is `extra` screens tall and centred (room for the page lean), so screen
        // locations are squeezed into its middle; outside them the end colours carry on.
        let toImage = { (l: CGFloat) in 0.5 + (l - 0.5) / extra }
        let g = CGGradient(colorsSpace: space, colors: stops.map { color($0.1) } as CFArray,
                           locations: stops.map { toImage($0.0) })!
        ctx.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: CGFloat(h)), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        // The cloud band is a little brighter on the right in the reference.
        let glow = CGGradient(colorsSpace: space, colors: [color(0xffffff, 0.10), color(0xffffff, 0)] as CFArray, locations: [0, 1])!
        ctx.saveGState()
        ctx.translateBy(x: CGFloat(w) * 0.82, y: CGFloat(h) * toImage(0.30))
        ctx.scaleBy(x: 2.4, y: 1)
        ctx.drawRadialGradient(glow, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: CGFloat(h) * 0.16, options: [])
        ctx.restoreGState()
        // Streaks are thin: the base gradient already carries the measured brightness.
        drawStreaks(ctx, w: CGFloat(w), h: CGFloat(h), seed: 7, count: 18, alpha: 0.16, band: toImage(0.185)...toImage(0.463))
        return ctx.makeImage()
    }

    /// A second, sparser streak layer that drifts slowly over the base.
    static func drift(width: CGFloat, height: CGFloat) -> CGImage? {
        let w = max(2, Int(width)), h = max(2, Int(height))
        guard let ctx = CGContext.bitmap(w, h) else { return nil }
        drawStreaks(ctx, w: CGFloat(w), h: CGFloat(h), seed: 31, count: 10, alpha: 0.16, band: 0.185...0.463)
        return ctx.makeImage()
    }

    /// Long, thin, soft white ellipses across the cloud band (`band`: fractions up from the bottom;
    /// the reference's band is y 580–880 of 1080).
    private static func drawStreaks(_ ctx: CGContext, w: CGFloat, h: CGFloat, seed: UInt64, count: Int, alpha: CGFloat,
                                    band: ClosedRange<CGFloat>) {
        var rng = seed
        func rand() -> CGFloat {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return CGFloat((rng >> 33) % 10_000) / 10_000
        }
        let space = CGColorSpace.sRGBSpace
        for _ in 0..<count {
            let cy = h * (band.lowerBound + rand() * (band.upperBound - band.lowerBound))
            let cx = w * (rand() * 1.2 - 0.1)
            let rw = w * (0.25 + rand() * 0.55)
            let rh = h * (0.012 + rand() * 0.05)
            let a = alpha * (0.35 + rand() * 0.65)
            let g = CGGradient(colorsSpace: space, colors: [color(0xffffff, a), color(0xe6f4ff, a * 0.4), color(0xffffff, 0)] as CFArray,
                               locations: [0, 0.45, 1])!
            ctx.saveGState()
            ctx.translateBy(x: cx, y: cy)
            ctx.scaleBy(x: rw / rh, y: 1)
            ctx.drawRadialGradient(g, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: rh, options: [])
            ctx.restoreGState()
        }
    }
}
