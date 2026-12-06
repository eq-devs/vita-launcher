import Foundation

/// The keys that open the system's launcher (Launchpad, "Apps" on macOS 26), as they reach an
/// event tap. Pure decoding, so it can be tested without a keyboard.
public enum LaunchKey {
    /// `NX_KEYTYPE_LAUNCH_PANEL` (IOKit ev_keymap.h): the 🚀 key, sent as a system-defined event.
    public static let launchPanelAuxCode = 13
    /// The Launchpad key on keyboards that send it as an ordinary key (key code 131).
    public static let launchpadKeyCode = 131
    /// `NX_SUBTYPE_AUX_CONTROL_BUTTONS`: the subtype of system-defined events for media keys.
    public static let auxControlSubtype = 8

    /// A system-defined (NX_SYSDEFINED) event's `data1`: which special key, and down or up.
    public struct Aux: Equatable {
        public var code: Int
        public var isDown: Bool
        public var isRepeat: Bool
    }

    public static func decode(data1: Int) -> Aux {
        let code = (data1 & 0xFFFF_0000) >> 16
        let flags = data1 & 0xFFFF
        return Aux(code: code, isDown: (flags & 0xFF00) >> 8 == 0x0A, isRepeat: flags & 0x1 == 1)
    }

    /// `data1` for a special key, as the system sends it (for tests and synthetic events).
    public static func encode(code: Int, down: Bool) -> Int { (code << 16) | ((down ? 0x0A : 0x0B) << 8) }
}

/// A key the user chose to open the launcher (recorded in setup): an ordinary key with
/// modifiers, or a special (system-defined) key such as 🚀, Spotlight or Dictation.
public struct ChosenKey: Codable, Equatable {
    public enum Kind: String, Codable { case key, aux }
    public var kind: Kind
    public var code: Int
    /// Device-independent modifier flags (command, option, control, shift), raw values.
    public var modifiers: UInt
    public init(kind: Kind, code: Int, modifiers: UInt = 0) { self.kind = kind; self.code = code; self.modifiers = modifiers }
}

/// Four-finger pinch (open) and spread (close) from raw trackpad contacts. One gesture fires
/// at most once; it ends when fewer than three fingers are down.
public struct PinchDetector {
    public enum Event: Equatable { case pinchIn, spreadOut }
    /// The fingers' mean distance from their centre, as a fraction of where the gesture
    /// started, that counts as a pinch (closer) or a spread (wider).
    public var pinchRatio: Double = 0.62
    public var spreadRatio: Double = 1.5
    public var minFingers = 4

    private var startSpread: Double?
    private var fired = false

    public init() {}

    /// One frame of contacts (normalized trackpad coordinates, 0…1).
    public mutating func frame(_ points: [(x: Double, y: Double)]) -> Event? {
        if points.count < 3 { startSpread = nil; fired = false; return nil }
        guard points.count >= minFingers else { return nil }
        let cx = points.map(\.x).reduce(0, +) / Double(points.count)
        let cy = points.map(\.y).reduce(0, +) / Double(points.count)
        let spread = points.map { hypot($0.x - cx, $0.y - cy) }.reduce(0, +) / Double(points.count)
        guard let s0 = startSpread else { startSpread = spread; return nil }
        guard !fired, s0 > 0.02 else { return nil }
        let r = spread / s0
        if r < pinchRatio { fired = true; return .pinchIn }
        if r > spreadRatio { fired = true; return .spreadOut }
        return nil
    }
}

/// A corner of the screen that opens the launcher when the pointer rests in it.
public enum HotCorner: String, CaseIterable, Codable {
    case off, topLeft, topRight, bottomLeft, bottomRight

    /// Whether `p` (screen coordinates, y up) is in this corner of `frame`, within `margin`.
    public func contains(_ p: CGPoint, in frame: CGRect, margin: CGFloat = 2) -> Bool {
        let left = p.x <= frame.minX + margin, right = p.x >= frame.maxX - margin - 1
        let bottom = p.y <= frame.minY + margin, top = p.y >= frame.maxY - margin - 1
        switch self {
        case .off: return false
        case .topLeft: return left && top
        case .topRight: return right && top
        case .bottomLeft: return left && bottom
        case .bottomRight: return right && bottom
        }
    }
}
