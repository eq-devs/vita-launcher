import Foundation

/// Vertical paging model. `offset` is measured in pages (0 = first page, 1.5 = halfway
/// between the second and third). Trackpad gestures move it 1:1 with the fingers and snap
/// on release with the gesture's velocity; a mouse-wheel notch moves exactly one page.
/// Momentum events are ignored: the snap spring replaces them.
public struct PageSnapper: Sendable {
    public private(set) var offset: Double = 0
    public private(set) var velocity: Double = 0        // pages per second
    public private(set) var target: Int = 0
    public private(set) var isTracking = false
    public var pageCount: Int { didSet { if pageCount < 1 { pageCount = 1 }; target = target.clamped(0, pageCount - 1) } }

    /// Spring fitted to the reference motion (docs/design/motion.md): every bubble tracked frame by
    /// frame through five paging gestures, and the free motion after release fitted jointly
    /// (rms 6.4 px at 1080p, was 8.5 with k 140, c 18). Page changes overshoot 27–66 px
    /// depending on the flick; the edge pull returns with an 8 px overshoot. ω 12.6/s, damping ratio 0.77.
    public var stiffness: Double = 160
    public var damping: Double = 19.5

    // Gesture state
    private var gestureStartPage = 0
    private var trackVelocity: Double = 0                // EMA of finger velocity, pages/s
    private var lastTrackTime: Double?
    private var landedReported = true

    public init(pageCount: Int) { self.pageCount = max(1, pageCount) }

    public var currentPage: Int { Int(offset.rounded()).clamped(0, pageCount - 1) }
    public var isSettled: Bool { !isTracking && abs(offset - Double(target)) < 0.0005 && abs(velocity) < 0.01 }

    // MARK: Trackpad (scroll phases)

    public mutating func trackBegan(time: Double) {
        isTracking = true
        gestureStartPage = target
        trackVelocity = 0
        lastTrackTime = time
        velocity = 0
    }

    /// `deltaPages` is how far the content moved, in pages; positive moves toward later pages.
    public mutating func trackChanged(deltaPages: Double, time: Double) {
        if !isTracking { trackBegan(time: time) }
        let d = deltaPages
        // Rubber band: movement past either end counts for a third.
        let hi = Double(pageCount - 1)
        var next = offset + d
        if next < 0 { next = min(offset, 0) + (next - min(offset, 0)) * 0.35 }
        if next > hi { next = max(offset, hi) + (next - max(offset, hi)) * 0.35 }
        offset = next
        if let last = lastTrackTime {
            let dt = max(time - last, 1.0 / 240)
            let v = d / dt
            trackVelocity = trackVelocity * 0.6 + v * 0.4
        }
        lastTrackTime = time
    }

    /// Ends the gesture and picks the page to snap to. At most one page from where the gesture began.
    public mutating func trackEnded(time: Double) {
        guard isTracking else { return }
        isTracking = false
        // Velocity is stale if the fingers rested before lifting.
        let stale = (lastTrackTime.map { time - $0 > 0.08 }) ?? true
        let v = stale ? 0 : trackVelocity
        let projected = offset + v * 0.18
        var page = Int(projected.rounded())
        page = min(max(page, gestureStartPage - 1), gestureStartPage + 1)
        target = page.clamped(0, pageCount - 1)
        velocity = v
        landedReported = false
    }

    public mutating func trackCancelled() {
        isTracking = false
        target = gestureStartPage.clamped(0, pageCount - 1)
        landedReported = false
    }

    // MARK: Discrete input

    /// One wheel notch, arrow key or Page Up/Down. Returns true if the page changed.
    @discardableResult
    public mutating func step(_ direction: Int) -> Bool { go(to: target + direction) }

    @discardableResult
    public mutating func go(to page: Int) -> Bool {
        let p = page.clamped(0, pageCount - 1)
        guard p != target else { return false }
        target = p
        landedReported = false
        return true
    }

    /// Jump with no animation (Reduce Motion).
    public mutating func jump(to page: Int) {
        target = page.clamped(0, pageCount - 1)
        offset = Double(target)
        velocity = 0
        landedReported = false
    }

    // MARK: Simulation

    /// Advances the spring. Returns true exactly once when the page lands.
    public mutating func advance(dt: Double) -> Bool {
        guard !isTracking else { return false }
        let h = min(dt, 1.0 / 30)
        // Two half steps keep the spring stable at low frame rates.
        for _ in 0..<2 {
            let s = h / 2
            let force = -stiffness * (offset - Double(target)) - damping * velocity
            velocity += force * s
            offset += velocity * s
        }
        if abs(offset - Double(target)) < 0.0005 && abs(velocity) < 0.01 {
            offset = Double(target)
            velocity = 0
        }
        // "Landed" fires when the strip first gets close, so the wobble overlaps the settle.
        if !landedReported && abs(offset - Double(target)) < 0.06 {
            landedReported = true
            return true
        }
        return false
    }

}

extension Comparable {
    func clamped(_ lo: Self, _ hi: Self) -> Self { min(max(self, lo), hi) }
}
