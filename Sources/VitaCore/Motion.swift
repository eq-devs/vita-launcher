import Foundation

/// Motion curves.
public enum Motion {
    /// Ease-out cubic (the fly-in).
    public static func easeOut(_ x: Double) -> Double { let p = 1 - min(max(x, 0), 1); return 1 - p * p * p }
}
