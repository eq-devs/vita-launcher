import AppKit
import QuartzCore
import VitaCore

/// An open folder: the folder's bubble grows past the screen into a big
/// clear glass ring, the home screen zooms away, and the folder's apps stand on the wallpaper
/// as a page of their own, under the folder's name, with a back button at the bottom left.
/// Only layers and geometry live here; HomeView drives it.
///
/// Measured in reference footage (30 fps): no dimming; the name is
/// centred 0.095 of the height down; the apps sit in the Vita's home-page slots (rows of 3, 4
/// and 3, ten in all, filled from the top left), 1.61 diameters apart in a row; the ring is
/// 0.85 of the screen's width across, centred on the screen.
final class FolderPanel {
    let key: String
    private(set) var entry: AppEntry
    /// Everything; spans the scene.
    let root = CALayer()
    /// The folder's bubble grown into a ring around the page.
    let ring = CALayer()
    /// The page: the name and the apps. It zooms out of the folder bubble when opening and
    /// back into it when closing. Spans the scene.
    let card = CALayer()
    let title = CALayer()
    let hint = CALayer()
    let content = CALayer()
    /// The back button, bottom left.
    let back = CALayer()
    private(set) var nodes: [BubbleNode] = []

    // Geometry, in scene coordinates (the page spans the scene, so card coordinates are the same).
    private(set) var cardFrame = CGRect.zero
    private(set) var d: CGFloat = 100
    /// The widest row (arrow keys).
    let cols = 4
    /// The slots: rows of 3, 4 and 3, as on a Vita home page.
    static let rows = [3, 4, 3]
    private(set) var slots: [CGPoint] = []
    private(set) var pitch = CGSize.zero
    private(set) var ringFrame = CGRect.zero
    private(set) var backFrame = CGRect.zero
    /// The name's own text (a click on it renames the folder).
    private(set) var nameRect = CGRect.zero
    var focus: Int?
    var hovered: Int?
    var pressed: Int?
    var dragging: Int?
    /// The name was pressed.
    var pressedHeader = false
    /// The back button was pressed.
    var pressedBack = false
    var closing = false
    /// The folder bubble's centre and size when it opened (scene coordinates): it opens from there.
    let origin: CGPoint
    let originD: CGFloat

    // Proportions measured in the footage (fractions of the screen; diameters for spacing).
    enum Vita {
        static let titleY: CGFloat = 0.095          // name centre, of the height
        static let firstRowY: CGFloat = 0.27        // first row's centres, of the height
        static let diameter: CGFloat = 0.19         // of the height (0.23 on the Vita's 16:9 with its smaller names; fits a Mac's labels)
        static let columnPitch: CGFloat = 1.61      // diameters, centre to centre in a row
        static let rowPitch: CGFloat = 1.16         // diameters, row to row
        static let ringWidth: CGFloat = 0.85        // of the width
        static let ringMinHeight: CGFloat = 1.3     // of the height, at least (wide screens aside, it runs off top and bottom)
        static let backSize: CGFloat = 0.085        // of the height
    }

    init(key: String, entry: AppEntry, origin: CGPoint, originD: CGFloat) {
        self.key = key
        self.entry = entry
        self.origin = origin
        self.originD = originD
        for l in [root, ring, card, title, hint, content, back] { l.actions = HomeView.noActions }
        root.addSublayer(ring)
        root.addSublayer(card)
        root.addSublayer(back)
        card.addSublayer(title)
        card.addSublayer(hint)
        card.addSublayer(content)
        setMembers(entry.members.map(BubbleNode.init))
    }

    /// The folder's apps changed (reordered, one added or removed): reuses the bubbles it has.
    func update(entry e: AppEntry) {
        let old = Dictionary(nodes.map { ($0.app.path, $0) }, uniquingKeysWith: { a, _ in a })
        entry = e
        setMembers(e.members.map { old[$0.path] ?? BubbleNode(app: $0) })
    }

    private func setMembers(_ list: [BubbleNode]) {
        for n in nodes where !list.contains(where: { $0 === n }) { n.container.removeFromSuperlayer() }
        nodes = list
        for n in nodes where n.container.superlayer !== content { content.addSublayer(n.container) }
    }

    /// Takes a bubble out (it was dragged out of the folder) without touching the others.
    func detach(_ i: Int) -> BubbleNode {
        let n = nodes.remove(at: i)
        n.container.removeFromSuperlayer()
        return n
    }

    // MARK: Layout

    /// Lays the page out on a screen of `size` (its top `topInset` points unsafe).
    func layout(size: CGSize, homeD: CGFloat, scale: CGFloat, topInset: CGFloat = 0, labelFont: (CGFloat) -> CGFloat) {
        let top = min(topInset, size.height / 2)
        let h = size.height - top
        // The Vita's proportions by height, smaller only if four in a row wouldn't fit the width.
        let widest = CGFloat(Self.rows.max() ?? 4)
        d = max(homeD, min(h * Vita.diameter, size.width * 0.86 / ((widest - 1) * Vita.columnPitch + 1)))
        pitch = CGSize(width: d * Vita.columnPitch, height: d * Vita.rowPitch)
        cardFrame = CGRect(origin: .zero, size: size)
        slots = []
        for (r, count) in Self.rows.enumerated() {
            let y = top + h * Vita.firstRowY + CGFloat(r) * pitch.height
            let x0 = size.width / 2 - CGFloat(count - 1) * pitch.width / 2
            for c in 0..<count { slots.append(CGPoint(x: x0 + CGFloat(c) * pitch.width, y: y)) }
        }
        // The apps' layer covers just the apps (bubbles and names), with scene coordinates
        // inside: its blur, while the page opens and closes, works on that area only.
        var area = CGRect.null
        for p in slots.prefix(max(nodes.count, 1)) { area = area.union(CGRect(x: p.x - pitch.width / 2, y: p.y - d * 0.62, width: pitch.width, height: d * 1.62)) }
        content.bounds = area.integral
        content.position = CGPoint(x: area.midX, y: area.midY)
        root.frame = CGRect(origin: .zero, size: size)
        card.bounds = CGRect(origin: .zero, size: size)
        card.position = CGPoint(x: size.width / 2, y: size.height / 2)
        // The ring.
        let rd = max(size.width * Vita.ringWidth, size.height * Vita.ringMinHeight)
        ringFrame = CGRect(x: size.width / 2 - rd / 2, y: size.height / 2 - rd / 2, width: rd, height: rd)
        ring.bounds = CGRect(x: 0, y: 0, width: rd, height: rd)
        ring.position = CGPoint(x: ringFrame.midX, y: ringFrame.midY)
        // A large ring needs no more than ~1500 px of art: it is soft.
        ring.contents = BubbleArt.ringImage(px: Int(min(rd * scale, 1500)))
        ring.contentsGravity = .resize
        // The name, centred near the top.
        let font = labelFont(d) * 1.45
        let titleSize = CGSize(width: size.width * 0.6, height: ceil(font * 1.6))
        title.bounds = CGRect(origin: .zero, size: titleSize)
        title.position = CGPoint(x: size.width / 2, y: top + h * Vita.titleY)
        title.contentsScale = scale
        title.contents = BubbleArt.labelImage(entry.name, fontSize: font, size: titleSize, scale: scale)
        let textW = min(titleSize.width, Self.textWidth(entry.name, font: font) + font)
        nameRect = CGRect(x: size.width / 2 - textW / 2, y: title.position.y - titleSize.height / 2, width: textW, height: titleSize.height)
        // The back button.
        let bs = max(36, h * Vita.backSize)
        backFrame = CGRect(x: bs * 0.35, y: size.height - bs * 1.35, width: bs, height: bs)
        back.frame = backFrame
        back.contentsScale = scale
        back.contents = BubbleArt.backImage(px: Int((bs * scale).rounded()))
        // An empty folder ("New Folder") says what to do.
        hint.isHidden = !nodes.isEmpty
        if nodes.isEmpty {
            let hs = CGSize(width: size.width * 0.6, height: ceil(labelFont(d) * 1.6))
            hint.bounds = CGRect(origin: .zero, size: hs)
            hint.position = CGPoint(x: size.width / 2, y: slots[0].y)
            let zh = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
            hint.contents = BubbleArt.labelImage(zh ? "把应用拖到这里" : "Drag apps here", fontSize: labelFont(d), size: hs, scale: scale)
            hint.opacity = 0.75
        }
        let shadow = BubbleArt.shadowImage(diameter: d, scale: scale)
        let labelSize = CGSize(width: pitch.width * 0.94, height: ceil(labelFont(d) * 1.6))
        for n in nodes {
            n.layout(diameter: d, labelSize: labelSize)
            n.shade.contents = shadow
            let key = "\(n.app.name)|\(labelFont(d))|\(scale)|\(labelSize.width)"
            if n.labelKey != key {
                n.label.contents = BubbleArt.labelImage(n.app.name, fontSize: labelFont(d), size: labelSize, scale: scale)
                n.labelKey = key
            }
            n.dot.isHidden = true
        }
    }

    static func textWidth(_ s: String, font size: CGFloat) -> CGFloat {
        let base = NSFont.systemFont(ofSize: size, weight: .medium)
        let font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: size) ?? base
        return (s as NSString).size(withAttributes: [.font: font]).width
    }

    /// Where app `i` sits.
    func slotCenter(_ i: Int) -> CGPoint {
        guard !slots.isEmpty else { return .zero }
        return slots[min(max(i, 0), slots.count - 1)]
    }

    /// The app under a scene point.
    func index(at p: CGPoint) -> Int? {
        for i in nodes.indices {
            let c = slotCenter(i)
            if hypot(p.x - c.x, p.y - c.y) <= d / 2 { return i }
        }
        return nil
    }

    /// The slot nearest a scene point (for reordering inside).
    func nearestSlot(to p: CGPoint) -> Int {
        var best = 0, bestD = CGFloat.greatestFiniteMagnitude
        for i in 0..<max(nodes.count, 1) {
            let c = slotCenter(i)
            let dd = hypot(p.x - c.x, p.y - c.y)
            if dd < bestD { bestD = dd; best = i }
        }
        return best
    }

    /// The app beside `i` in a direction (arrow keys): along the row, or the nearest one in the
    /// row above or below.
    func neighbor(of i: Int, dx: Int, dy: Int) -> Int {
        guard !nodes.isEmpty else { return 0 }
        if dy == 0 { return min(max(i + dx, 0), nodes.count - 1) }
        let c = slotCenter(i)
        var best = i, bestD = CGFloat.greatestFiniteMagnitude
        for k in nodes.indices where k != i {
            let s = slotCenter(k)
            guard dy > 0 ? s.y > c.y + 1 : s.y < c.y - 1 else { continue }
            let dd = abs(s.y - c.y) * 4 + abs(s.x - c.x)
            if dd < bestD { bestD = dd; best = k }
        }
        return best
    }

    /// Inside the ring (an app dragged past it leaves the folder).
    func contains(_ p: CGPoint) -> Bool {
        hypot(p.x - ringFrame.midX, p.y - ringFrame.midY) <= ringFrame.width / 2
    }
    func onName(_ p: CGPoint) -> Bool { nameRect.insetBy(dx: -6, dy: -4).contains(p) }
    func onBack(_ p: CGPoint) -> Bool {
        hypot(p.x - backFrame.midX, p.y - backFrame.midY) <= backFrame.width * 0.6
    }

    // MARK: The zoom (opening and closing)

    /// The ring's transform that puts it on a folder bubble at `o`, `od` across.
    func ringOnBubble(_ o: CGPoint, _ od: CGFloat) -> CATransform3D {
        let s = od / max(ringFrame.width, 1)
        return CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation(o.x - ringFrame.midX, o.y - ringFrame.midY, 0))
    }

    /// The page's transform when it is inside a folder bubble at `o`, `od` across: shrunk
    /// about the bubble so the apps sit where its little icons are.
    func pageInBubble(_ o: CGPoint, _ od: CGFloat) -> CATransform3D {
        let s = max(0.05, od * 1.8 / max(cardFrame.width, 1))
        let c = CGPoint(x: cardFrame.midX, y: cardFrame.midY)
        // Scale about the bubble: the page's middle moves toward it.
        return CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation((o.x - c.x) * (1 - s), (o.y - c.y) * (1 - s), 0))
    }

    var ringCollapsed: CATransform3D { ringOnBubble(origin, originD) }
    var collapsed: CATransform3D { pageInBubble(origin, originD) }
}
