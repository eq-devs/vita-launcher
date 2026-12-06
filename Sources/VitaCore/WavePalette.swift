import Foundation

/// Background colours for the animated wave: one tone per page, cycling through twelve, in the
/// spirit of a monthly colour theme. While the pages scroll the colour blends continuously with
/// the scroll position, so a swipe (and its spring overshoot) fades from one page's tone to the
/// next. Colours are original values, sRGB 0…1.
public enum WavePalette {
    public struct RGB: Equatable {
        public var r: Double, g: Double, b: Double
        public init(_ r: Double, _ g: Double, _ b: Double) { self.r = r; self.g = g; self.b = b }
        public static func mix(_ a: RGB, _ b: RGB, _ t: Double) -> RGB {
            RGB(a.r + (b.r - a.r) * t, a.g + (b.g - a.g) * t, a.b + (b.b - a.b) * t)
        }
    }

    public static let tones: [(name: String, rgb: RGB)] = [
        ("silver", RGB(0.60, 0.63, 0.68)),
        ("gold", RGB(0.80, 0.64, 0.24)),
        ("lime", RGB(0.52, 0.71, 0.18)),
        ("pink", RGB(0.87, 0.46, 0.64)),
        ("green", RGB(0.18, 0.56, 0.30)),
        ("purple", RGB(0.52, 0.30, 0.72)),
        ("sky blue", RGB(0.22, 0.60, 0.86)),
        ("blue", RGB(0.12, 0.30, 0.76)),
        ("deep purple", RGB(0.33, 0.16, 0.52)),
        ("yellow", RGB(0.86, 0.75, 0.20)),
        ("brown", RGB(0.54, 0.35, 0.20)),
        ("red", RGB(0.78, 0.18, 0.18)),
    ]

    public static func tone(page: Int) -> RGB {
        let n = tones.count
        return tones[((page % n) + n) % n].rgb
    }

    /// The colour at a scroll position. `offset` is in pages (1.5 = halfway between the second
    /// and third page). A pull past the first or last page keeps that page's colour.
    public static func color(offset: Double, pageCount: Int) -> RGB {
        let o = min(max(offset, 0), Double(max(0, pageCount - 1)))
        let i = Int(o.rounded(.down))
        let f = o - Double(i)
        let a = tone(page: i)
        guard f > 0 else { return a }
        return RGB.mix(a, tone(page: i + 1), f)       // linear, so even the spring overshoot shows
    }
}
