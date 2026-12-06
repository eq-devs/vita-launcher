import CoreGraphics

/// Honeycomb page layout: rows of alternating length, bubbles sized as a fraction of
/// screen height. Coordinates are y-down, relative to the page.
public struct GridLayout: Equatable, Sendable {
    public enum Density: String, CaseIterable, Sendable {
        /// The classic layout: 4-5-4-5-4, 22 a page, names under every bubble.
        case classic
        /// Proportions: 4-5-4, 13 a page, ~20% of screen height.
        case large
    }

    public var rows: [Int]
    /// Bubble diameter as a fraction of the page height.
    public var diameterFraction: CGFloat
    /// Horizontal centre-to-centre distance between bubbles in a row, in diameters.
    public var pitchX: CGFloat
    /// Vertical centre-to-centre distance between rows, in diameters.
    public var pitchY: CGFloat
    /// Where the middle of the grid sits, as a fraction of page height.
    public var verticalCenter: CGFloat
    /// Fraction of the page width the widest row may use (the left edge holds the page dots).
    public var maxWidthFraction: CGFloat = 0.88
    /// Room under the last row for its names, in diameters.
    public var labelRoom: CGFloat = 0.6

    /// Sizes from the design measurements (classic): every distance is the reference pixel value at
    /// 1080 px screen height, scaled by the screen height (or by the width on a narrow screen).
    public var video = false
    public static let phi: CGFloat = 1.618

    /// The reference numbers, in pixels of a 1920×1080 frame.
    public enum Video {
        public static let height: CGFloat = 1080
        public static let diameter: CGFloat = 116
        public static let columnPitch: CGFloat = 320      // centre to centre within a row
        public static let rowPitch: CGFloat = 185.25      // row centres 137, 325, 507, 690, 878
        public static let firstRowY: CGFloat = 137
        public static let labelBelowCentre: CGFloat = 100 // name centre under the bubble centre
        public static let labelFont: CGFloat = 18         // cap height about 13 px
        public static let dotX: CGFloat = 27
        public static let dotPitch: CGFloat = 31
        public static let dotActive: CGFloat = 14
        public static let dotInactive: CGFloat = 10
        /// Widest the grid may get, in video pixels: widest row plus a margin each side.
        public static let minWidth: CGFloat = 4 * 320 + 116 + 2 * 102
    }

    /// Name size for a bubble of diameter d (video: 18 px at 116 px), at least 11 pt.
    public static func labelFontSize(diameter d: CGFloat) -> CGFloat { max(11, d * Video.labelFont / Video.diameter) }
    /// Name centre below the bubble centre (video: 100 px at 116 px).
    public static func labelOffset(diameter d: CGFloat) -> CGFloat { d * Video.labelBelowCentre / Video.diameter }

    public init(rows: [Int], diameterFraction: CGFloat, pitchX: CGFloat, pitchY: CGFloat, verticalCenter: CGFloat) {
        self.rows = rows
        self.diameterFraction = diameterFraction
        self.pitchX = pitchX
        self.pitchY = pitchY
        self.verticalCenter = verticalCenter
    }

    public init(density: Density) {
        switch density {
        case .classic:
            // The reference sizes, scaled by screen height from 1080.
            let v = Video.self
            self.init(rows: [4, 5, 4, 5, 4], diameterFraction: v.diameter / v.height, pitchX: v.columnPitch / v.diameter,
                      pitchY: v.rowPitch / v.diameter, verticalCenter: (v.firstRowY + 2 * v.rowPitch) / v.height)
            video = true
        case .large:
            self.init(rows: [4, 5, 4], diameterFraction: 0.20, pitchX: 1.32, pitchY: 1.16, verticalCenter: 0.53)
        }
    }

    public var perPage: Int { rows.reduce(0, +) }

    public func pageCount(for items: Int) -> Int { max(1, Int((Double(items) / Double(perPage)).rounded(.up))) }

    /// Diameter in points for a page of the given size, shrunk if the grid would not fit.
    public func diameter(for size: CGSize) -> CGFloat {
        if video { return Video.diameter * videoScale(for: size) }
        let byHeight = size.height * diameterFraction
        let widest = CGFloat(rows.max() ?? 1)
        let rowSpan = (widest - 1) * pitchX + 1
        let byWidth = size.width * maxWidthFraction / rowSpan
        let colSpan = CGFloat(rows.count - 1) * pitchY + 1 + labelRoom
        let byRows = size.height * 0.94 / colSpan
        return floor(min(byHeight, byWidth, byRows))
    }

    /// Centres of every slot on a page, row by row, left to right.
    public func centers(for size: CGSize) -> [CGPoint] {
        let d = diameter(for: size)
        let total = CGFloat(rows.count - 1) * pitchY * d
        if video {
            // Rows where the reference has them; on a width-limited screen the smaller grid is
            // centred vertically at the same fraction of the height.
            let k = videoScale(for: size)
            let mid = size.height * verticalCenter
            var out: [CGPoint] = []
            out.reserveCapacity(perPage)
            for (r, count) in rows.enumerated() {
                let y = mid + (CGFloat(r) - CGFloat(rows.count - 1) / 2) * Video.rowPitch * k
                let rowW = CGFloat(count - 1) * Video.columnPitch * k
                let x0 = size.width / 2 - rowW / 2
                for i in 0..<count { out.append(CGPoint(x: x0 + CGFloat(i) * Video.columnPitch * k, y: y)) }
            }
            return out
        }
        var midY = size.height * verticalCenter
        // Keep the top row and the last row's names on screen.
        midY = max(midY, total / 2 + d * 0.55)
        midY = min(midY, size.height - total / 2 - d * (0.5 + labelRoom))
        var out: [CGPoint] = []
        out.reserveCapacity(perPage)
        for (r, count) in rows.enumerated() {
            let y = midY - total / 2 + CGFloat(r) * pitchY * d
            let rowW = CGFloat(count - 1) * pitchX * d
            let x0 = size.width / 2 - rowW / 2
            for i in 0..<count { out.append(CGPoint(x: x0 + CGFloat(i) * pitchX * d, y: y)) }
        }
        return out
    }

    /// Video pixels → points: the screen height over 1080, or less if the grid would not fit the width.
    public func videoScale(for size: CGSize) -> CGFloat {
        min(size.height / Video.height, size.width / Video.minWidth)
    }

    /// Centres for a screen whose top `topInset` points are not safe (the camera housing on a
    /// MacBook display; 0 elsewhere). If the grid already clears it (with the idle bob and a
    /// small margin) nothing moves; otherwise the same layout is computed inside the safe area
    /// below it. The wallpaper still fills the whole screen; only the icons keep clear.
    public func centers(for size: CGSize, topInset: CGFloat) -> [CGPoint] {
        let full = centers(for: size)
        guard topInset > 0, let first = full.first else { return full }
        let d = diameter(for: size)
        let clearance = topInset + d / pow(GridLayout.phi, 4) + d * 0.031
        guard first.y - d / 2 < clearance else { return full }
        let safe = CGSize(width: size.width, height: max(1, size.height - topInset))
        return centers(for: safe).map { CGPoint(x: $0.x, y: $0.y + topInset) }
    }

    /// The diameter for a screen with an unsafe top band (see `centers(for:topInset:)`).
    public func diameter(for size: CGSize, topInset: CGFloat) -> CGFloat {
        let full = centers(for: size), d = diameter(for: size)
        guard topInset > 0, let first = full.first,
              first.y - d / 2 < topInset + d / pow(GridLayout.phi, 4) + d * 0.031 else { return d }
        return diameter(for: CGSize(width: size.width, height: max(1, size.height - topInset)))
    }

    /// Row index of each slot.
    public var rowOfSlot: [Int] { rows.enumerated().flatMap { r, n in Array(repeating: r, count: n) } }
}
