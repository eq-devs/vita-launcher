import AppKit
import QuartzCore
import VitaCore

/// One bubble: a container that carries position and hover scale; inside it a pre-baked
/// shadow, the glass ball (`body`: icon art, gloss, running dot) that tilts in 3D, and the name
/// as a pre-rendered bitmap. No live shadows, masks or text layout per frame.
final class BubbleNode {
    let container = CALayer()
    let shade = CALayer()
    /// Flat holder for the tilting ball. The ball turns in 3D inside it; the holder flattens that
    /// into one plane, so the ball can never cut through its own shadow or name (that cut showed
    /// as half the ball going dark for a few frames: the flicker).
    let ball = CALayer()
    let body = CALayer()
    let art = CALayer()
    let dot = CALayer()
    /// Darkens the ball ~15% while it is pressed (same edge as the art, so no ring).
    let pressShade = CALayer()
    let label = CALayer()
    /// The app, or the folder (whose apps can change).
    var app: AppEntry
    let phase = BubbleNode.random()
    var hover: CGFloat = 0
    var hoverV: CGFloat = 0
    var press: CGFloat = 0
    var page = 0
    var slot = 0
    /// Centre within its page. Eases to the slot on a spring after a reorder; the page itself
    /// moves rigidly, so paging never moves a ball off its slot.
    var pos = CGPoint.zero
    var vel = CGPoint.zero
    var placed = false
    var running = false
    /// In-place response: tilt about the horizontal (x) and vertical (y) axes, radians.
    var tiltX: CGFloat = 0, tiltXV: CGFloat = 0
    var tiltY: CGFloat = 0, tiltYV: CGFloat = 0
    var labelKey = ""
    /// What this app can be found by when typing (worked out off the main thread when the app
    /// list loads).
    var searchKey: AppSearch.Key?

    /// Each ball's own phase and period. Random in the app; the headless check seeds it, so its
    /// frames are the same on every run and can be compared pixel for pixel.
    static var random: () -> Double = { Double.random(in: 0..<1) }
    static func seed(_ s: UInt64) {
        var x = s
        random = { x = x &* 6364136223846793005 &+ 1442695040888963407; return Double(x >> 11) / Double(1 << 53) }
    }

    init(app: AppEntry) {
        self.app = app
        container.addSublayer(shade)
        container.addSublayer(ball)
        ball.addSublayer(body)
        for l in [art, pressShade, dot] as [CALayer] { body.addSublayer(l) }
        pressShade.opacity = 0
        container.addSublayer(label)
        // The circle touches the layer's edges; smooth them while the ball turns in 3D.
        art.allowsEdgeAntialiasing = true
        body.allowsEdgeAntialiasing = true
        dot.backgroundColor = .white
        dot.isHidden = true
        for l in [container, shade, ball, body, art, pressShade, dot, label] as [CALayer] { l.actions = HomeView.noActions }
    }

    var isSettled: Bool {
        abs(tiltX) < 0.002 && abs(tiltXV) < 0.01 && abs(tiltY) < 0.002 && abs(tiltYV) < 0.01
            && abs(vel.x) < 0.5 && abs(vel.y) < 0.5
    }

    func layout(diameter d: CGFloat, labelSize: CGSize) {
        let b = CGRect(x: 0, y: 0, width: d, height: d)
        container.bounds = b
        ball.bounds = b
        ball.position = CGPoint(x: d / 2, y: d / 2)
        body.bounds = b
        body.position = CGPoint(x: d / 2, y: d / 2)
        art.frame = b                       // the bitmap is already a circle: no mask needed
        pressShade.frame = b
        shade.bounds = CGRect(x: 0, y: 0, width: d * 1.3, height: d * 1.3)
        shade.position = CGPoint(x: d / 2, y: d / 2 + d * 0.06)
        let ds = max(4, d * 0.055)
        dot.bounds = CGRect(x: 0, y: 0, width: ds, height: ds)
        dot.cornerRadius = ds / 2
        dot.position = CGPoint(x: d / 2, y: d * 1.1)
        label.bounds = CGRect(origin: .zero, size: labelSize)
        // Name centred 100 px under the bubble centre at 1080p (video); the drawn text sits
        // 0.06 font sizes above its box's centre.
        label.position = CGPoint(x: d / 2, y: d / 2 + GridLayout.labelOffset(diameter: d) + GridLayout.labelFontSize(diameter: d) * 0.06)
    }

    /// Idle bob, measured from the reference at rest (7.8–9.9 s, sine fitted to every bubble, rms
    /// 0.03 px): the whole bubble (glass, icon, name) moves up and down only, ±3.2–3.9 px at 1080p
    /// (±3.0% of the diameter), a period of 4.5–5.1 s, each with its own phase and period. Additive on position.y, so it rides on top of
    /// paging, fly-in and drag, and runs in the render server: no main-thread work at rest.
    static let bobAmplitude: CGFloat = 0.030
    let bobPhase = BubbleNode.random()
    let bobHalf = 2.25 + 0.3 * BubbleNode.random()

    func setShimmer(_ on: Bool, diameter d: CGFloat) {
        container.removeAnimation(forKey: "bob")
        guard on else { return }
        let b = CABasicAnimation(keyPath: "position.y")
        b.isAdditive = true
        b.fromValue = -d * Self.bobAmplitude
        b.toValue = d * Self.bobAmplitude
        b.duration = bobHalf
        b.autoreverses = true
        b.repeatCount = .infinity
        // Started in the past by a random part of the cycle: each ball has its own phase.
        b.beginTime = container.convertTime(CACurrentMediaTime(), from: nil) - bobPhase * bobHalf * 2
        b.fillMode = .both
        b.timingFunction = CAMediaTimingFunction(controlPoints: 0.37, 0, 0.63, 1)   // half a sine wave
        container.add(b, forKey: "bob")
    }
}

final class HomeView: NSView {
    /// Hover: the bubble (and its name) grows 116 → 133 px in the reference.
    static let hoverGrowth: CGFloat = 133.0 / 116.0 - 1
    /// Hover spring: critically damped, ω 30/s. Fitted to the reference's hover at 4.72 s (Calculator):
    /// 12%, 25%, 44%, 56%, 69%, 81%, 94% of the growth in successive 1/60 s frames, done by ~0.14 s.
    static let hoverOmega: CGFloat = 30

    static let noActions: [String: CAAction] = [
        "position": NSNull(), "bounds": NSNull(), "transform": NSNull(), "opacity": NSNull(),
        "contents": NSNull(), "hidden": NSNull(), "frame": NSNull(), "string": NSNull(),
        "backgroundColor": NSNull(), "sublayers": NSNull(), "sublayerTransform": NSNull(), "cornerRadius": NSNull(),
        "borderColor": NSNull(), "borderWidth": NSNull(), "shadowPath": NSNull(),
        "shadowOpacity": NSNull(), "zPosition": NSNull(), "filters": NSNull(), "onOrderIn": NSNull(),
        "onOrderOut": NSNull(), "contentsScale": NSNull(),
    ]

    var onLaunch: ((AppEntry) -> Void)?
    var onLaunchAnimationDone: (() -> Void)?
    var onDismiss: (() -> Void)?
    var onReorder: (([AppEntry]) -> Void)?

    private(set) var apps: [AppEntry] = []
    private(set) var nodes: [BubbleNode] = []
    private(set) var layoutSpec = GridLayout(density: .classic)
    var snapper = PageSnapper(pageCount: 1)
    /// How many apps each page holds (pages can be empty or part-full after editing).
    private(set) var pages = PageModel(count: 0, perPage: 22)
    private let art = BubbleArt()
    private(set) var diameter: CGFloat = 100
    private(set) var centers: [CGPoint] = []

    // Layers
    /// Everything on screen; it shrinks in edit mode and eases forward when an app opens.
    private let scene = CALayer()
    /// The edit card's rounded corners: four small covers in the backdrop colour on top of the
    /// scene. Rounding the scene itself (cornerRadius + masksToBounds over the Metal wallpaper and
    /// every bubble) made the window server render the whole card off screen on every frame of the
    /// wobble and the wave, which is what made the wallpaper stutter in edit mode.
    private let corners = (0..<4).map { _ in CAShapeLayer() }
    static let editBackdropColor = CGColor(srgbRed: 0.03, green: 0.04, blue: 0.07, alpha: 1)
    /// Wallpapers: everything behind the pages. Two slots, the page showing and the next one,
    /// so pages with different wallpapers cross-fade (and slide, slower than the icons).
    private let backdrop = CALayer()
    private var slotA = BackgroundSlot()       // the page at or above the scroll position, below
    private var slotB = BackgroundSlot()       // the next page, above, faded in
    /// The user's folder ("Your Own"): page N shows image N, cycling.
    private(set) var wallpaperFolder: FolderImages?
    private var folderCount: Int { wallpaperFolder?.count ?? 0 }
    private var pagePhotos: [String: CGImage] = [:]
    /// The Bubble Sky pictures by screen size, drawn the first time a page shows that wallpaper
    /// (it takes ~20 ms, so not on every launch or display change), last two sizes kept.
    private var skyCache: [(size: CGSize, sky: CGImage?, drift: CGImage?)] = []
    private func skyPictures(_ size: CGSize) -> (sky: CGImage?, drift: CGImage?) {
        if let c = skyCache.first(where: { $0.size == size }) { return (c.sky, c.drift) }
        let c = (size: size, sky: SkyArt.sky(width: size.width, height: size.height * 1.3),
                 drift: SkyArt.drift(width: size.width * 1.4 / 2, height: size.height / 2))
        skyCache = [c] + skyCache.prefix(1)
        return (c.sky, c.drift)
    }
    private var waveLink: CADisplayLink?
    private let waveEpoch = CACurrentMediaTime() - 20       // start mid-motion, not at phase 0
    private lazy var offscreen = WaveRenderer()
    private let strip = CALayer()
    private var pageLayers: [CALayer] = []
    private let dotsLayer = CALayer()
    private var pageDots: [CALayer] = []
    private let meterLayer = CATextLayer()

    // Input and motion state
    private var link: CADisplayLink?
    private var lastTick: Double?
    private var pointer: CGPoint?
    private var hovered: Int?
    private var keyboardFocus: Int?
    private var pressed: Int?
    private var pressPoint: CGPoint = .zero
    private var pressedEmpty = false
    private var dragging: Int?
    private var edgeHoldStart: Double?
    private var arrivalStart: Double?
    private var lastWheelStep = -1.0
    private var renderGeneration = 0
    private var lastPointerTime: Double?
    private var lastStripV: CGFloat = 0
    private var idleFrames = 0
    private var launchStart: Double?
    private var shimmerOn = false
    private var skyY: CGFloat = 0
    private var pressStart: Double?
    /// The press turned into a long press (edit mode): its release does nothing else.
    private var pressConsumed = false
    private var lastReportedPage = -1
    private var skyV: CGFloat = 0

    // Folders
    /// Every folder (names and apps); the home screen holds a bubble for each.
    private(set) var folders = FolderSet()
    /// Every app known, by path, so a folder can find its apps.
    private var installed: [String: AppEntry] = [:]
    /// The folder open now (nil: none), and one still shrinking away.
    private(set) var openPanel: FolderPanel?
    private var closingPanel: FolderPanel?
    /// The page layer blurred behind an open folder.
    private var blurredPage: CALayer?
    /// Dragging an app onto another (edit mode): the bubble under it, since when, and whether
    /// it has been held there long enough (0.4 s) that letting go makes a folder.
    private var merge: (target: Int, since: Double, armed: Bool)?
    static let mergeHold = 0.4
    fileprivate static var blurWarmed = false
    /// The ring that shows a drop would make (or fill) a folder.
    private let mergeRing = CALayer()
    /// In edit mode a dragged app moves into an occupied slot only after resting beside it
    /// briefly, so it can reach the bubble's middle to make a folder.
    private var reorderHold: (slot: Int, since: Double)?
    /// Renaming a folder: the text field over its name.
    private var nameField: NSTextField?
    /// Apps running now (their bubbles show a dot), for bubbles made or changed later.
    private var runningPaths: Set<String> = []
    /// Folder changes, for saving.
    var onFoldersChanged: ((FolderSet) -> Void)?
    /// Main-thread time to open a folder, ms (logged).
    var onFolderTiming: ((Double) -> Void)?
    /// Folder names in Chinese when the system language is Chinese.
    var chineseNames = Locale.preferredLanguages.first?.hasPrefix("zh") ?? false
    fileprivate let renameDelegate = RenameDelegate()

    /// The response. The page slides as one rigid sheet; each glass ball reacts in
    /// place, tilting in 3D against the page's acceleration (its highlight sliding with it)
    /// and settling on a damped spring. Balls only leave their slot when dragged or reordered.
    enum Physics {
        // Measured in the reference: when the page brakes each disc tips about its horizontal
        // axis (height 0.80× its width, width unchanged: ~37°), then swings back 23°, 14° and
        // stops, a swing every ~0.29 s, all rows nearly in step.
        static let tiltStiffness: CGFloat = 118    // period ~0.58 s
        static let tiltZeta: CGFloat = 0.21        // each swing ~0.62 of the one before (with the page bounce)
        static let tiltSpread: CGFloat = 0.04      // ±4% per ball
        static let tiltGain: CGFloat = 1.9e-4      // rad per (pt/s²) of page acceleration
        static let maxTilt: CGFloat = 0.75
        static let maxDrive: CGFloat = 0.40
        // Reorder glide to a new slot, from the reference's drag at 5.5–7.5 s: neighbours slide
        // 320 px with no overshoot, 90% in ~0.2 s, settled by ~0.33 s (critically damped, ω 19/s).
        static let glideStiffness: CGFloat = 360
        static let glideZeta: CGFloat = 1.0
        static let dragStiffness: CGFloat = 300    // dragged ball follows the pointer
        static let dragZeta: CGFloat = 0.75
        static let restitution: CGFloat = 0.2      // soft collisions (off: the reference's dragged ball overlaps others)
        static let collisions = false
        static let pointerTilt: CGFloat = 0.00035  // rad/s per pt/s of a fast pointer pass
    }

    /// Steps the balls on pages [lo, hi] at 240 Hz. Returns true while anything still moves.
    private func simulate(dt: Double, lo: Int, hi: Int, pageVel: CGFloat, pageAccel: CGFloat, physics: Bool) -> Bool {
        let h = bounds.height, d = diameter
        let off = CGFloat(snapper.offset)
        let subs = max(1, Int((dt * 240).rounded(.up)))
        let hs = CGFloat(dt) / CGFloat(subs)
        var moving = false
        var active: [BubbleNode] = []
        for page in lo...hi {
            let r = pages.range(page)
            guard !r.isEmpty else { continue }
            let pageShift = CGFloat(page) * h
            for i in r {
                let n = nodes[i]
                let isDragged = dragging == i
                var target = centers[n.slot]
                if isDragged, let p = pointer { target = CGPoint(x: p.x, y: p.y - pageShift + off * h) }
                if !physics {
                    n.pos = target; n.vel = .zero
                    n.tiltX = 0; n.tiltXV = 0; n.tiltY = 0; n.tiltYV = 0
                    continue
                }
                // Glide (reorder / drag) in page coordinates: paging never moves this.
                let gk = isDragged ? Physics.dragStiffness : Physics.glideStiffness
                let gc = 2 * (isDragged ? Physics.dragZeta : Physics.glideZeta) * gk.squareRoot()
                // In-place tilt, driven by the page's acceleration.
                let var_ = CGFloat(1 + Physics.tiltSpread * 2 * (n.phase - 0.5))
                let tk = Physics.tiltStiffness * var_
                // Light damping for the big swings, firmer once a swing is under ~8° (the reference shows
                // nothing smaller), so it comes to rest like the reference instead of trembling on.
                let w = tk.squareRoot()
                let swing = max(hypot(n.tiltX, n.tiltXV / w), hypot(n.tiltY, n.tiltYV / w))
                let tc = 2 * (swing < 0.15 ? 0.7 : Physics.tiltZeta) * w
                // Only braking tips the discs (in the reference the page leaves with the balls upright and
                // they tip as it stops).
                let braking = pageVel * pageAccel < 0 ? pageAccel : 0
                let drive = Physics.maxDrive * tanh(braking * Physics.tiltGain / Physics.maxDrive) * tk   // soft limit: never pinned
                for _ in 0..<subs {
                    if n.pos != target || n.vel != .zero {
                        n.vel.x += (gk * (target.x - n.pos.x) - gc * n.vel.x) * hs
                        n.vel.y += (gk * (target.y - n.pos.y) - gc * n.vel.y) * hs
                        n.pos.x += n.vel.x * hs
                        n.pos.y += n.vel.y * hs
                    }
                    n.tiltXV += (-tk * n.tiltX - tc * n.tiltXV + drive) * hs
                    n.tiltX += n.tiltXV * hs
                    n.tiltYV += (-tk * n.tiltY - tc * n.tiltYV) * hs
                    n.tiltY += n.tiltYV * hs
                }
                n.tiltX = min(max(n.tiltX, -Physics.maxTilt), Physics.maxTilt)
                n.tiltY = min(max(n.tiltY, -Physics.maxTilt), Physics.maxTilt)
                if hypot(target.x - n.pos.x, target.y - n.pos.y) < 0.3, abs(n.vel.x) + abs(n.vel.y) < 2 {
                    n.pos = target; n.vel = .zero
                }
                if abs(n.tiltX) < 0.002, abs(n.tiltXV) < 0.01 { n.tiltX = 0; n.tiltXV = 0 }
                if abs(n.tiltY) < 0.002, abs(n.tiltYV) < 0.01 { n.tiltY = 0; n.tiltYV = 0 }
                if !n.isSettled || n.pos != target || isDragged { moving = true }
                if dragging != nil && n.page == page { active.append(n) }
            }
        }
        // Soft collisions while dragging: the dragged ball is heavy and shoves the others.
        guard physics, Physics.collisions, dragging != nil, active.count > 1 else { return moving }
        let minD = d * 1.02
        let dragged = dragging.map { nodes[$0] }
        for a in 0..<(active.count - 1) {
            let p = active[a]
            for b in (a + 1)..<active.count {
                let q = active[b]
                guard p.page == q.page else { continue }
                let dx = q.pos.x - p.pos.x, dy = q.pos.y - p.pos.y
                guard abs(dx) < minD, abs(dy) < minD else { continue }
                let dist2 = dx * dx + dy * dy
                guard dist2 < minD * minD, dist2 > 0.0001 else { continue }
                let dist = dist2.squareRoot()
                let nx = dx / dist, ny = dy / dist
                let overlap = minD - dist
                let wp: CGFloat = p === dragged ? 0 : (q === dragged ? 1 : 0.5)
                let wq: CGFloat = 1 - wp
                p.pos.x -= nx * overlap * wp; p.pos.y -= ny * overlap * wp
                q.pos.x += nx * overlap * wq; q.pos.y += ny * overlap * wq
                let rel = (q.vel.x - p.vel.x) * nx + (q.vel.y - p.vel.y) * ny
                if rel < 0 {
                    let j = -(1 + Physics.restitution) * rel
                    p.vel.x -= nx * j * wp; p.vel.y -= ny * j * wp
                    q.vel.x += nx * j * wq; q.vel.y += ny * j * wq
                }
            }
        }
        return true
    }

    /// A fast pointer pass sets the balls it brushes rocking in place (the Mac stand-in for a finger).
    private func pointerPush(from a: CGPoint, to b: CGPoint, dt: Double) {
        guard !reduceMotion, dt > 0, dragging == nil, launchStart == nil, openPanel == nil else { return }
        let vx = (b.x - a.x) / CGFloat(dt), vy = (b.y - a.y) / CGFloat(dt)
        guard hypot(vx, vy) > 200 else { return }
        let h = bounds.height
        let page = snapper.target
        let pageY = (CGFloat(page) - CGFloat(snapper.offset)) * h
        let reach = diameter / 2 * 1.2
        let r = pages.range(page)
        guard !r.isEmpty else { return }
        var touched = false
        for i in r {
            let n = nodes[i]
            let dist = hypot(n.pos.x - b.x, n.pos.y + pageY - b.y)
            guard dist < reach + diameter / 2 else { continue }
            let fall = 1 - max(0, dist - diameter / 2) / reach
            n.tiltXV += min(max(vy * Physics.pointerTilt * fall, -3), 3)
            n.tiltYV += min(max(vx * Physics.pointerTilt * fall, -3), 3)
            touched = true
        }
        if touched { wake() }
    }

    /// Reduce Motion can change while the launcher is open: the idle bob and the edit-mode
    /// wobble stop or start with it, as well as the wallpaper.
    var reduceMotion = false {
        didSet {
            resetSlots()
            setShimmer(shimmerWanted)
            if isEditing { for n in nodes { setWobble(n, !reduceMotion) } }
        }
    }
    var allowsMeterKey = true
    var showMeter = false { didSet { meterLayer.isHidden = !showMeter; wake() } }
    var meter = FrameMeter()
    /// Called once, on the first display-link frame after it is set, with that frame's target time.
    var onFirstFrame: ((Double) -> Void)?
    var isLaunching: Bool { launchStart != nil }
    /// A press, drag, search, open folder, rename or edit is in progress (the app list
    /// shouldn't change under it: indices into it are held).
    var isInteracting: Bool {
        pressed != nil || dragging != nil || search != nil || openPanel != nil || closingPanel != nil || nameField != nil || isEditing
    }
    /// Time source for animations; the headless check swaps in a virtual clock.
    var clock: () -> Double = { CACurrentMediaTime() }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layerUsesCoreImageFilters = true          // the open folder's frosted glass
        layerContentsRedrawPolicy = .never
        setupLayers()
    }

    required init?(coder: NSCoder) { fatalError() }

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    // MARK: Setup

    private func setupLayers() {
        guard let root = layer else { return }
        root.backgroundColor = Self.rootColor
        root.masksToBounds = true
        meterLayer.foregroundColor = .white
        meterLayer.backgroundColor = CGColor(gray: 0, alpha: 0.45)
        meterLayer.cornerRadius = 6
        meterLayer.fontSize = 12
        meterLayer.font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        meterLayer.isHidden = true
        backdrop.addSublayer(slotA.root)
        backdrop.addSublayer(slotB.root)
        for l in [backdrop, strip, dotsLayer] + corners as [CALayer] {
            l.actions = Self.noActions
            scene.addSublayer(l)
        }
        for c in corners { c.fillColor = Self.editBackdropColor; c.isHidden = true }
        for l in [scene, meterLayer] as [CALayer] {
            l.actions = Self.noActions
            root.addSublayer(l)
        }
    }

    // MARK: Data

    func setApps(_ newApps: [AppEntry]) {
        wake()
        guard newApps != apps else { return }
        endSearch(animated: false)
        endRename(commit: false)
        closePanel(animated: false)
        // Indices into the old list mean nothing now.
        dragging = nil; pressed = nil; hovered = nil; pressStart = nil
        pages = pages.reflowed(oldKeys: apps.map(\.path), newKeys: newApps.map(\.path))
        apps = newApps
        for a in newApps { if a.isFolder { for m in a.members { installed[m.path] = m } } else { installed[a.path] = a } }
        nodes.forEach { $0.container.removeFromSuperlayer() }
        nodes = apps.map(BubbleNode.init)
        let fresh = nodes
        DispatchQueue.global(qos: .utility).async {
            let keys = fresh.map { Self.searchKey(for: $0.app) }
            DispatchQueue.main.async { for (n, k) in zip(fresh, keys) where n.searchKey == nil { n.searchKey = k } }
        }
        art.keepOnly(Set(apps.map(\.artKey) + apps.flatMap { $0.members.map(\.artKey) }))
        if let k = keyboardFocus, k >= apps.count { keyboardFocus = nil }
        rebuildPages()
        renderArt()
    }

    func setDensity(_ d: GridLayout.Density) {
        wake()
        endSearch(animated: false)
        let g = GridLayout(density: d)
        guard g != layoutSpec else { return }
        let first = pages.range(snapper.target).lowerBound
        layoutSpec = g
        pages = PageModel(count: nodes.count, perPage: g.perPage)      // a new grid fills pages in order
        for n in nodes { n.placed = false }
        rebuildPages()
        snapper.jump(to: pages.page(of: first))
        savePages()
        renderArt()
    }

    func setRunning(_ paths: Set<String>) {
        wake()
        runningPaths = paths
        for n in nodes { n.running = paths.contains(n.app.path); n.dot.isHidden = !n.running }
    }

    /// Page sizes saved from an earlier edit (nil: fill pages in order).
    func setPageSizes(_ sizes: [Int]?) {
        endSearch(animated: false)
        pages = PageModel(count: nodes.count, perPage: layoutSpec.perPage, sizes: sizes)
        rebuildPages()
    }

    private func rebuildPages() {
        let pages = self.pages.pageCount
        syncPageWallpaperCount()
        while pageLayers.count < pages {
            let p = CALayer()
            p.actions = Self.noActions
            pageLayers.append(p)
            strip.addSublayer(p)
        }
        while pageLayers.count > pages { pageLayers.removeLast().removeFromSuperlayer() }
        snapper.pageCount = pages
        if snapper.offset > Double(pages - 1) { snapper.jump(to: pages - 1) }
        reassignSlots()
        rebuildDots()
        layoutAll()
    }

    /// Puts each node on its page and slot from its index. A node that changes page keeps its
    /// on-screen position, so the reflow animates across the page boundary.
    private func reassignSlots() {
        let h = bounds.height
        for (i, n) in nodes.enumerated() where i < pages.count {
            let page = pages.page(of: i)
            n.slot = pages.slot(of: i)
            if n.page != page && n.placed { n.pos.y += CGFloat(n.page - page) * h }
            n.page = page
            if n.container.superlayer !== pageLayers[page] { pageLayers[page].addSublayer(n.container) }
        }
    }

    private func rebuildDots() {
        pageDots.forEach { $0.removeFromSuperlayer() }
        pageDots = (0..<pageLayers.count).map { _ in
            let l = CALayer()
            l.shadowColor = .white
            l.shadowOffset = .zero
            l.shadowRadius = 4
            l.actions = Self.noActions
            dotsLayer.addSublayer(l)
            return l
        }
    }

    // MARK: Layout

    override func setFrameSize(_ newSize: NSSize) {
        let changed = newSize != frame.size
        if changed { endRename(commit: true) }       // the field is placed for the old size
        super.setFrameSize(newSize)
        if changed { for n in nodes { n.placed = false } }
        layoutAll()
        renderArt()
    }

    override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutAll()
        renderArt()
    }

    /// The top band of this display that isn't safe to draw controls in (the camera housing on
    /// a MacBook display; 0 elsewhere). The wallpaper still fills it; icons, the edit card and its
    /// controls stay below it. Set by the app for the display the launcher is on.
    var topInset: CGFloat = 0 {
        didSet {
            guard topInset != oldValue else { return }
            for n in nodes { n.placed = false }
            layoutAll()
            renderArt()
            if isEditing { scene.transform = editTransform }
        }
    }

    private var scale: CGFloat { window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2 }

    /// Sizes the ball and its name for its slot. A name never runs past the screen edge (edge
    /// bubbles on a narrow, portrait screen); the name image is redrawn only if it changed.
    private func fitLabel(_ n: BubbleNode) {
        let w = bounds.width
        let fontSize = GridLayout.labelFontSize(diameter: diameter)
        let cx = centers.isEmpty || n.slot >= centers.count ? w / 2 : centers[n.slot].x
        let room = max(diameter, 2 * min(cx, w - cx) - 8)
        let labelSize = CGSize(width: min(diameter * layoutSpec.pitchX * 0.92, room), height: ceil(fontSize * 1.6))
        n.layout(diameter: diameter, labelSize: labelSize)
        let key = "\(n.app.name)|\(fontSize)|\(scale)|\(labelSize.width)"
        if n.labelKey != key {
            n.label.contents = BubbleArt.labelImage(n.app.name, fontSize: fontSize, size: labelSize, scale: scale)
            n.labelKey = key
        }
    }

    private func layoutAll() {
        let b = bounds
        guard b.width > 0 else { return }
        backdrop.frame = b
        for slot in [slotA, slotB] { slot.layout(size: b.size) }
        resetSlots()
        strip.frame = b
        diameter = layoutSpec.diameter(for: b.size, topInset: topInset)
        centers = layoutSpec.centers(for: b.size, topInset: topInset)
        for (p, l) in pageLayers.enumerated() {
            l.frame = CGRect(x: 0, y: CGFloat(p) * b.height, width: b.width, height: b.height)
        }
        let shadow = BubbleArt.shadowImage(diameter: diameter, scale: scale)
        for n in nodes {
            fitLabel(n)
            n.shade.contents = shadow
            if !n.placed { n.pos = centers[n.slot]; n.placed = true }
            n.container.position = n.pos
            if shimmerOn { n.setShimmer(true, diameter: diameter) }    // new balls / new size
        }
        // bounds + position, not frame: the scene may be scaled into the edit card right now.
        scene.bounds = CGRect(origin: .zero, size: b.size)
        scene.position = CGPoint(x: b.midX, y: b.midY)
        layoutCorners()
        meterLayer.contentsScale = scale
        meterLayer.frame = CGRect(x: b.width - 430, y: 14, width: 410, height: 20)
        if let panel = openPanel { layoutPanel(panel) }
        layoutDots()
        updateStrip()
    }

    // Video: inactive rings 10 px, the current dot 14 px, 31 px apart, at x 27 (1080p), scaled with the bubbles.
    private var videoUnit: CGFloat { diameter / GridLayout.Video.diameter }
    private var dotSize: CGFloat { max(6, GridLayout.Video.dotInactive * videoUnit) }
    private var dotGap: CGFloat { max(14, GridLayout.Video.dotPitch * videoUnit) }

    private func layoutDots() {
        let b = bounds
        let total = CGFloat(pageDots.count - 1) * dotGap
        let x = max(14, GridLayout.Video.dotX * videoUnit)
        for (i, l) in pageDots.enumerated() {
            l.position = CGPoint(x: x, y: b.height * 0.47 - total / 2 + CGFloat(i) * dotGap)
        }
        updateDots()
    }

    /// Current page: solid white with a glow. Others: small hollow rings, as in the reference.
    private func updateDots() {
        let cur = snapper.target
        if search == nil, cur != lastReportedPage { lastReportedPage = cur; onPageChanged?(cur) }
        let s = dotSize
        for (i, l) in pageDots.enumerated() {
            let on = i == cur
            let size = on ? s * GridLayout.Video.dotActive / GridLayout.Video.dotInactive : s
            l.bounds = CGRect(x: 0, y: 0, width: size, height: size)
            l.cornerRadius = size / 2
            l.backgroundColor = on ? .white : CGColor(gray: 1, alpha: 0.12)
            l.borderColor = CGColor(gray: 1, alpha: on ? 1 : 0.75)
            l.borderWidth = on ? 0 : max(1, s * 0.14)
            l.shadowOpacity = on ? 0.9 : 0
        }
    }

    /// Renders bubble bitmaps off the main thread, current page first.
    private func renderArt() {
        guard bounds.width > 0, !nodes.isEmpty else { return }
        art.prepare(diameter: diameter, scale: scale)
        renderGeneration += 1
        let cur = snapper.target
        let order = nodes.indices.sorted { abs(nodes[$0].page - cur) < abs(nodes[$1].page - cur) }
        renderArt(order.map { nodes[$0] }, generation: renderGeneration)
        if let panel = openPanel { renderArt(panel.nodes, generation: renderGeneration) }
    }

    /// Bubble bitmaps for these nodes (an open folder's apps, search results from folders).
    private func renderArt(_ list: [BubbleNode], generation gen: Int) {
        for n in list { n.art.contents = art.cached(n.app) }
        let bubbleArt = self.art
        var seen = Set<String>()
        let items = list.filter { bubbleArt.cached($0.app) == nil && seen.insert($0.app.artKey).inserted }.map(\.app)
        guard !items.isEmpty else { return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            BubbleArt.beginBatch()
            defer { BubbleArt.endBatch() }
            DispatchQueue.concurrentPerform(iterations: items.count) { k in
                let app = items[k]
                guard let img = bubbleArt.render(app) else { return }
                DispatchQueue.main.async {
                    guard let self, gen == self.renderGeneration else { return }
                    for n in self.nodes where n.app == app { n.art.contents = img }
                    for n in (self.openPanel?.nodes ?? []) + (self.search?.extra ?? []) where n.app == app { n.art.contents = img }
                }
            }
        }
    }

    // MARK: Wallpaper

    /// The default wallpaper for every page (Settings).
    var wallpaper: Wallpaper = .named("vitaSky") { didSet { resetSlots() } }
    /// Per-page choices from edit mode: a wallpaper id, "image:<path>", or "" for the default.
    private(set) var pageWallpaperIDs: [String] = []
    /// The page tone tints the wallpapers that take it.
    var colorFollowsPage = true { didSet { resetSlots() } }
    /// The wallpaper slides a little with the pages.
    var wallpaperParallax = true { didSet { resetSlots() } }
    /// Saves page sizes and per-page wallpapers.
    var onPagesChanged: (([Int], [String]) -> Void)?

    /// The user's folder images ("Your Own": page N shows image N, cycling).
    func setWallpaperImages(_ images: [CGImage]) { setWallpaperFolder(images.isEmpty ? nil : FolderImages(images: images)) }

    func setWallpaperFolder(_ f: FolderImages?) {
        wallpaperFolder = f
        f?.onLoad = { [weak self] in self?.resetSlots() }
        resetSlots()
    }

    /// Photos picked for single pages, by path.
    func setPagePhotos(_ photos: [String: CGImage]) {
        pagePhotos = photos
        resetSlots()
    }

    func setPageWallpaperIDs(_ ids: [String]) {
        pageWallpaperIDs = ids
        syncPageWallpaperCount()
        resetSlots()
    }

    /// Sets one page's wallpaper ("" = back to the default). From the edit-mode picker.
    func setWallpaper(_ id: String, forPage p: Int) {
        syncPageWallpaperCount()
        guard p >= 0, p < pageWallpaperIDs.count else { return }
        pageWallpaperIDs[p] = id
        resetSlots()
        savePages()
    }

    /// Clears every page's own choice, so all pages show the default.
    func clearPageWallpapers() {
        pageWallpaperIDs = Array(repeating: "", count: realPages.pageCount)
        resetSlots()
        savePages()
    }

    func wallpaperID(forPage p: Int) -> String { p >= 0 && p < pageWallpaperIDs.count ? pageWallpaperIDs[p] : "" }

    private func syncPageWallpaperCount() {
        let n = realPages.pageCount
        if pageWallpaperIDs.count < n { pageWallpaperIDs += Array(repeating: "", count: n - pageWallpaperIDs.count) }
        if pageWallpaperIDs.count > n { pageWallpaperIDs.removeLast(pageWallpaperIDs.count - n) }
    }

    private func savePages() { onPagesChanged?(realPages.sizes, pageWallpaperIDs) }

    /// What page p actually shows: its own choice or the default, with fallbacks when the
    /// pictures are missing (no folder images or photo yet: the wave; no Metal: the sky).
    func effectiveWallpaper(page p: Int) -> Wallpaper {
        let id = wallpaperID(forPage: p)
        var w = id.isEmpty ? wallpaper : Wallpaper.named(id)
        if let path = w.imagePath, pagePhotos[path] == nil { w = id.isEmpty ? .named("wave") : (wallpaper.imagePath == nil ? wallpaper : .named("wave")) }
        if w.kind == .custom && w.imagePath == nil && folderCount == 0 { w = .named("wave") }
        if case .shader = w.kind, offscreen == nil { w = .named("vitaSky") }
        return w
    }

    /// Names exactly what page p shows, so equal neighbours share one slot.
    private func slotKey(page p: Int) -> String {
        let w = effectiveWallpaper(page: p)
        switch w.kind {
        case .shader: return "s:" + w.id
        case .vitaSky: return "sky"
        case .custom:
            if let path = w.imagePath { return "p:" + path }
            return "c:\(folderCount == 0 ? 0 : p % folderCount)"
        }
    }

    private func slotImage(page p: Int) -> CGImage? {
        let w = effectiveWallpaper(page: p)
        if let path = w.imagePath { return pagePhotos[path] }
        return folderCount == 0 ? nil : wallpaperFolder?.image(p % folderCount)
    }

    private var backgroundLayers: [CALayer] { [backdrop, dotsLayer] }

    /// Forces the slots to reload and redraw (a setting or the size changed).
    private func resetSlots() {
        for slot in [slotA, slotB] { slot.invalidate() }
        slotA.root.isHidden = true; slotB.root.isHidden = true
        lastSlotPages = (-1, -1)
        updateWallpaper(force: true)
        updateWaveLink()
    }
    private var lastSlotPages = (-1, -1)

    /// Shader wallpapers are drawn only from their own 60 Hz display link: while the launcher is
    /// shown for moving ones (not with Reduce Motion), and while the page moves for still ones
    /// (their colour and pattern follow the scroll). Drawing from the 120 Hz frame update as well
    /// asked for up to 180 frames a second while paging: the GPU queue waited ~8 ms for drawables,
    /// 43 of ~420 frames were never shown and gaps reached 50 ms (the stutter seen in edit mode,
    /// which pages the same way).
    private var wallpaperMoving = false
    private var shaderVisible: Bool { (slotA.isShader && !slotA.root.isHidden) || (slotB.isShader && !slotB.root.isHidden) }
    private var animatedVisible: Bool { (slotA.isAnimated && !slotA.root.isHidden) || (slotB.isAnimated && !slotB.root.isHidden) }
    private var waveLinkRunning: Bool { !(waveLink?.isPaused ?? true) }
    private func updateWaveLink() {
        let run = isShowing && ((!reduceMotion && animatedVisible) || (shaderVisible && wallpaperMoving))
        if run, waveLink == nil {
            let l = displayLink(target: self, selector: #selector(waveTick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            l.add(to: .main, forMode: .common)
            waveLink = l
        }
        waveLink?.isPaused = !run
    }

    @objc private func waveTick(_ link: CADisplayLink) {
        updateWallpaper(force: !reduceMotion && animatedVisible, draw: true)
    }

    /// Keeps the wallpaper in step with the scroll position: slot A shows the page at or above
    /// the scroll position, slot B the next page, faded in by how far the scroll has gone.
    private func updateWallpaper(force: Bool, draw: Bool = true) {
        let n = realPages.pageCount, size = bounds.size
        guard n > 0, size.width > 0 else { return }
        let o = search.map { Double($0.page) } ?? snapper.offset      // searching: the wallpaper stays
        let oc = min(max(o, 0), Double(n - 1))
        let i = Int(oc.rounded(.down))
        let j = min(i + 1, n - 1)
        let f = CGFloat(oc - Double(i))
        if folderCount > 0, wallpaper.kind == .custom || pageWallpaperIDs.contains("custom") {
            // Decode the folder images for this page and its neighbours.
            wallpaperFolder?.want(Set([i - 1, i, j, j + 1].map { (($0 % folderCount) + folderCount) % folderCount }))
        }
        for slot in [slotA, slotB] { slot.presentQueued() }
        let keyA = slotKey(page: i), keyB = slotKey(page: j)
        let wA = effectiveWallpaper(page: i), wB = effectiveWallpaper(page: j)
        let useB = keyB != keyA && f > 0.0001
        // The two slots trade places rather than reload: crossing a page boundary, the page
        // that was fading in on top is already drawn in its slot; reloading it in the other slot
        // showed its old picture (the page just left, or nothing) at full strength for a frame,
        // the flash between pages with different wallpapers.
        if slotA.key != keyA && (slotB.key == keyA || (useB && slotA.key == keyB)) {
            swap(&slotA, &slotB)
            backdrop.insertSublayer(slotA.root, below: slotB.root)
        }
        let wasHidden = (slotA.root.isHidden, slotB.root.isHidden)
        let sky = wA.kind == .vitaSky || (useB && wB.kind == .vitaSky) ? skyPictures(size) : (sky: nil, drift: nil)
        slotA.show(wA, key: keyA, image: slotImage(page: i), sky: sky.sky, driftImage: sky.drift, scale: scale, size: size)
        if useB { slotB.show(wB, key: keyB, image: slotImage(page: j), sky: sky.sky, driftImage: sky.drift, scale: scale, size: size) }
        let changed = slotA.root.isHidden || slotB.root.isHidden == useB || lastSlotPages != (i, j)
        slotA.root.isHidden = false
        slotB.root.isHidden = !useB
        if wasHidden.0 { slotA.markDirty() }
        if wasHidden.1 && useB { slotB.markDirty() }
        slotA.root.opacity = 1
        slotB.root.opacity = Float(f)
        lastSlotPages = (i, j)
        let parallax = wallpaperParallax && !reduceMotion
        slotA.place(delta: CGFloat(Double(i) - o), size: size, parallax: parallax, skyY: skyY)
        slotB.place(delta: CGFloat(Double(j) - o), size: size, parallax: parallax, skyY: skyY)
        // Shader wallpapers: the colour follows the scroll; the pattern scrolls 5% a page.
        let t = reduceMotion ? 20.0 : CACurrentMediaTime() - waveEpoch
        let clamped = min(max(o, -0.3), Double(n - 1) + 0.3)
        for (slot, w, on) in [(slotA, wA, true), (slotB, wB, useB)] where on {
            guard case .shader(let style) = w.kind else { continue }
            let p = WaveRenderer.Params(style: style, color: w.color(offset: o, pageCount: n, colorFollowsPage: colorFollowsPage),
                                        scroll: parallax ? -clamped * 0.05 : 0)
            // A new or uncovered picture is drawn now even when the wave link draws the rest.
            if !isShowing { slot.markDirty() } else if draw || slot.needsFirstFrame { slot.draw(time: t, params: p, force: force) }
        }
        if changed {
            for slot in [slotA, slotB] { slot.setDriftAnimation(!reduceMotion && !slot.root.isHidden && slot.wallpaper?.kind == .vitaSky, width: size.width) }
            updateWaveLink()
        }
    }

    /// The per-frame wallpaper bookkeeping without the GPU draw (for `--perf`).
    func wallpaperBookkeeping() { updateWallpaper(force: true) }

    /// Headless: draw the wallpaper as when shown (no display links are started).
    func headlessShowing(_ on: Bool) { isShowing = on; if on { updateWallpaper(force: true) } }

    /// For headless checks: the average colour of the wallpaper as composited now (the backdrop
    /// colour, then each slot showing, with its opacity), from what each slot's layer really
    /// holds. A slot whose shader has drawn nothing yet is see-through.
    func wallpaperComposite() -> (r: Double, g: Double, b: Double) {
        func mean(_ img: CGImage?) -> (Double, Double, Double)? {
            guard let img, let ctx = CGContext(data: nil, width: 16, height: 9, bitsPerComponent: 8, bytesPerRow: 64,
                                               space: CGColorSpace.sRGBSpace,
                                               bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 16, height: 9))
            let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
            var m = (0.0, 0.0, 0.0)
            for i in 0..<(16 * 9) { m.0 += Double(p[i * 4]); m.1 += Double(p[i * 4 + 1]); m.2 += Double(p[i * 4 + 2]) }
            return (m.0 / 144 / 255, m.1 / 144 / 255, m.2 / 144 / 255)
        }
        let rc = Self.rootColor.components ?? [0, 0, 0]
        var c = (Double(rc[0]), Double(rc[1]), Double(rc[2]))
        for slot in [slotA, slotB] where !slot.root.isHidden {
            let content = slot.shownContent
            var m: (Double, Double, Double)?
            if let s = content.shader { m = mean(offscreen?.image(width: 32, height: 18, time: s.time, s.params)) }
            else { m = mean(content.image) }
            guard let m else { continue }
            let a = Double(slot.root.opacity)
            c = (c.0 * (1 - a) + m.0 * a, c.1 * (1 - a) + m.1 * a, c.2 * (1 - a) + m.2 * a)
        }
        return c
    }

    /// For headless checks.
    var wallpaperDebug: (a: String, b: String, bOpacity: Float, bShown: Bool) {
        (slotA.key, slotB.key, slotB.root.opacity, !slotB.root.isHidden)
    }

    /// A frame of a shader wallpaper, off screen (thumbnails, previews, headless checks).
    func wallpaperImage(_ w: Wallpaper, width: Int, height: Int, offset: Double, time: Double, tone: Int? = nil) -> CGImage? {
        guard case .shader(let style) = w.kind, let r = offscreen else { return nil }
        let color = tone.map(WavePalette.tone(page:)) ?? w.color(offset: offset, pageCount: max(1, pages.pageCount), colorFollowsPage: colorFollowsPage)
        return r.image(width: width, height: height, time: time, .init(style: style, color: color, scroll: 0))
    }

    // MARK: Edit mode (Vita style)

    static let longPress = 0.5
    static let editScale: CGFloat = 0.9
    private(set) var isEditing = false
    var onEditingChanged: ((Bool) -> Void)?
    var onPageChanged: ((Int) -> Void)?

    /// The edit card's scale and how far its centre sits below the screen's: the page shrinks
    /// to 0.9 of the safe area (all of the screen unless it has a camera housing).
    private var editFit: (k: CGFloat, dy: CGFloat) {
        let h = bounds.height, inset = min(topInset, h / 2)
        guard inset > 0, h > 0 else { return (Self.editScale, 0) }
        return (Self.editScale * (h - inset) / h, inset / 2)
    }

    /// The page card on screen in edit mode, in this view's coordinates.
    var editCard: CGRect {
        let (k, dy) = editFit, b = bounds
        return CGRect(x: b.midX - b.width * k / 2, y: b.midY + dy - b.height * k / 2, width: b.width * k, height: b.height * k)
    }

    private var editTransform: CATransform3D {
        let (k, dy) = editFit
        let scale = CATransform3DMakeScale(k, k, 1)
        return dy == 0 ? scale : CATransform3DConcat(scale, CATransform3DMakeTranslation(0, dy, 0))
    }

    /// Puts the corner covers on the scene's corners (radius in scene units, as cornerRadius was).
    private func layoutCorners() {
        let r = max(14, diameter * 0.22), b = scene.bounds
        for (i, c) in corners.enumerated() {
            c.isHidden = !isEditing
            guard isEditing else { continue }
            let right = i % 2 == 1, bottom = i >= 2
            c.frame = CGRect(x: right ? b.maxX - r : 0, y: bottom ? b.maxY - r : 0, width: r, height: r)
            // In the cover's own square: the screen corner, and the two points where the curve starts.
            let corner = CGPoint(x: right ? r : 0, y: bottom ? r : 0)
            let path = CGMutablePath()
            path.move(to: CGPoint(x: right ? 0 : r, y: corner.y))
            path.addArc(tangent1End: corner, tangent2End: CGPoint(x: corner.x, y: bottom ? 0 : r), radius: r)
            path.addLine(to: corner)
            path.closeSubpath()
            c.path = path
        }
    }

    /// Pointer position in the scene's own coordinates (the scene shrinks in edit mode).
    private func toScene(_ p: CGPoint) -> CGPoint {
        guard isEditing else { return p }
        let (k, dy) = editFit
        return CGPoint(x: bounds.midX + (p.x - bounds.midX) / k, y: bounds.midY + (p.y - bounds.midY - dy) / k)
    }

    /// The page shrinks a little into a card with rounded corners and the icons wobble gently,
    /// like the Vita's edit mode. Drag icons to move them (to another page: hold at the top or
    /// bottom edge), add a page, delete an empty one, pick this page's wallpaper.
    func setEditing(_ on: Bool, animated: Bool = true) {
        guard on != isEditing else { return }
        if on { endSearch(animated: false) }
        if !on { closePanel(animated: false); settleFolders() }
        isEditing = on
        wake()
        let to = on ? editTransform : CATransform3DIdentity
        CATransaction.begin(); CATransaction.setDisableActions(true)
        scene.removeAnimation(forKey: "edit")
        if animated && !reduceMotion {
            let a = CASpringAnimation(keyPath: "transform")
            let w = 2 * Double.pi / 0.32
            a.mass = 1; a.stiffness = w * w; a.damping = 2 * 0.9 * w
            a.fromValue = NSValue(caTransform3D: scene.presentation()?.transform ?? scene.transform)
            a.toValue = NSValue(caTransform3D: to)
            a.duration = a.settlingDuration
            scene.add(a, forKey: "edit")
        }
        scene.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        scene.position = CGPoint(x: bounds.midX, y: bounds.midY)
        scene.transform = to
        scene.masksToBounds = on                 // a plain rectangle: no off-screen pass
        layoutCorners()
        layer?.backgroundColor = on ? Self.editBackdropColor : Self.rootColor
        CATransaction.commit()
        for n in nodes { setWobble(n, on && !reduceMotion) }
        if !on { savePages(); onReorder?(apps) }
        onEditingChanged?(on)
    }

    private func setWobble(_ n: BubbleNode, _ on: Bool) {
        n.ball.removeAnimation(forKey: "wobble")
        guard on else { return }
        let a = CABasicAnimation(keyPath: "transform.rotation.z")
        a.isAdditive = true
        a.fromValue = -0.028
        a.toValue = 0.028
        a.duration = 0.17 + 0.05 * n.phase
        a.autoreverses = true
        a.repeatCount = .infinity
        a.beginTime = n.ball.convertTime(CACurrentMediaTime(), from: nil) - n.phase * a.duration * 2
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        n.ball.add(a, forKey: "wobble")
    }

    func isPageEmpty(_ p: Int) -> Bool { pages.isEmpty(page: p) }

    /// Adds an empty page after the current one and goes there.
    func addPage() {
        closePanel(animated: false)
        let at = pages.addPage(after: snapper.target)
        syncPageWallpaperCount()
        pageWallpaperIDs.insert("", at: min(at, pageWallpaperIDs.count))
        pageWallpaperIDs.removeLast()
        rebuildPages()
        goToPage(at)
        resetSlots()
        savePages()
        onPageChanged?(snapper.target)
    }

    /// Deletes page p if it is empty (and not the only page).
    @discardableResult
    func deletePage(_ p: Int) -> Bool {
        guard pages.removePage(p) else { return false }
        if p < pageWallpaperIDs.count { pageWallpaperIDs.remove(at: p) }
        rebuildPages()
        goToPage(min(p, pages.pageCount - 1))
        resetSlots()
        savePages()
        onPageChanged?(snapper.target)
        return true
    }

    // MARK: Showing

    func start() {
        if link == nil {
            let l = displayLink(target: self, selector: #selector(tick(_:)))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            link = l
        }
        isShowing = true
        idleFrames = 0
        lastTick = nil
        link?.isPaused = false
        warmFolderBlur()
        updateWaveLink()
        updateWallpaper(force: true)
    }

    func stop() {
        finishDrag()
        pressed = nil; pressedEmpty = false; pressStart = nil
        link?.isPaused = true
        isShowing = false
        waveLink?.isPaused = true
        meter.pause()
        setShimmer(false)
    }

    private var isShowing = false
    static let rootColor = CGColor(srgbRed: 0.02, green: 0.08, blue: 0.3, alpha: 1)

    /// Runs the display link again after it paused at rest. Every input calls this.
    func wake() {
        idleFrames = 0
        guard isShowing, let link, link.isPaused else { return }
        lastTick = nil
        meter.pause()
        link.isPaused = false
    }

    private var shimmerWanted = false
    private func setShimmer(_ on: Bool) {
        shimmerWanted = on
        let want = on && !reduceMotion
        guard want != shimmerOn else { return }
        shimmerOn = want
        for n in nodes { n.setShimmer(want, diameter: diameter) }
    }

    /// Each time the launcher opens, bubbles fly in from beyond the edges to their slots.
    func prepareForShow() {
        closePanel(animated: false)
        finishClosingPanel()
        if isEditing { setEditing(false, animated: false) }
        endSearch(animated: false)
        pressStart = nil
        pressConsumed = false
        pressed = nil
        dragging = nil
        pressedEmpty = false
        hovered = nil
        pointer = window.map { convert($0.mouseLocationOutsideOfEventStream, from: nil) }
        launchStart = nil
        scene.removeAllAnimations()
        layer?.removeAnimation(forKey: "o")
        for l in backgroundLayers { l.removeAnimation(forKey: "o") }
        for n in nodes {
            n.container.removeAnimation(forKey: "o")
            n.pressShade.opacity = 0
        }
        layer?.backgroundColor = Self.rootColor
        CATransaction.begin(); CATransaction.setDisableActions(true)
        scene.transform = CATransform3DIdentity
        scene.anchorPoint = CGPoint(x: 0.5, y: 0.5)
        scene.position = CGPoint(x: bounds.midX, y: bounds.midY)
        scene.opacity = 1
        CATransaction.commit()
        for n in nodes {
            n.container.opacity = 1
            n.hover = 0; n.hoverV = 0
            n.press = 0
            n.vel = .zero
            n.tiltX = 0; n.tiltXV = 0; n.tiltY = 0; n.tiltYV = 0
            if !centers.isEmpty { n.pos = centers[n.slot] }
        }
        let now = clock()
        arrivalStart = reduceMotion ? nil : now
        setShimmer(true)
        wake()
        tick(at: now, dt: 0)
    }

    // MARK: Frame update

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        if let f = onFirstFrame { onFirstFrame = nil; f(link.targetTimestamp) }
        if let s = pendingSearchFrame {
            pendingSearchFrame = nil
            onSearchTiming?(s.matches, s.rankMs, (link.targetTimestamp - s.start) * 1000)
        }
        let dt = min(lastTick.map { now - $0 } ?? 1.0 / 120, 1.0 / 30)
        lastTick = now
        if link.duration > 0 { meter.expectedInterval = link.duration }
        let t0 = CACurrentMediaTime()
        let busy = tick(at: clock(), dt: dt)
        meter.frame(timestamp: now, work: CACurrentMediaTime() - t0)
        if showMeter, Int(now * 4) != Int((now - dt) * 4) {
            meterLayer.string = "  " + meter.summary + " · \(nodes.count) apps"
        }
        // At rest the display link stops: no work at all until the next input.
        idleFrames = busy || showMeter ? 0 : idleFrames + 1
        if idleFrames > 3 { link.isPaused = true; meter.pause() }
    }

    /// One frame. Returns true while anything is still moving.
    @discardableResult
    private func tick(at now: Double, dt: Double) -> Bool {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        var busy = false
        if snapper.advance(dt: dt) { updateDots() }
        updateStrip()
        updateDrag(now: now)
        if snapper.isTracking || abs(snapper.offset - Double(snapper.target)) > 0.0005 || abs(snapper.velocity) > 0.001 { busy = true }
        // Long press (0.5 s, without moving) on an icon or on empty space: edit mode.
        if let s = pressStart, !isEditing, search == nil, dragging == nil, launchStart == nil, pressed != nil || pressedEmpty {
            busy = true
            if let p = pointer, hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 6 { pressStart = nil }
            else if now - s >= Self.longPress { pressStart = nil; pressConsumed = true; setEditing(true) }
        }

        let h = bounds.height
        let w = bounds.width
        let d = diameter
        let off = snapper.offset
        let lo = max(0, Int(off.rounded(.down)))
        let hi = min(pageLayers.count - 1, Int(off.rounded(.up)))
        let stripV = -CGFloat(snapper.velocity) * h                 // page motion on screen, pt/s, + = down
        let pageAccel = dt > 0 ? (stripV - lastStripV) / CGFloat(dt) : 0
        lastStripV = stripV
        let rubber = CGFloat(off - min(max(off, 0), Double(max(0, pageLayers.count - 1))))
        if updateSky(dt: dt, stripV: stripV, rubber: rubber) { busy = true }
        let moving = snapper.isTracking || !snapper.isSettled
        if moving != wallpaperMoving { wallpaperMoving = moving; updateWaveLink() }
        // On screen the wave link draws the wallpaper; headless runs have no display links.
        updateWallpaper(force: false, draw: WaveRenderer.synchronous || !waveLinkRunning)
        let physics = !reduceMotion
        guard lo <= hi, !centers.isEmpty else { return busy }

        var hoverIndex: Int? = keyboardFocus
        if keyboardFocus == nil, dragging == nil, launchStart == nil, openPanel == nil, let p = pointer, !snapper.isTracking,
           abs(snapper.offset - Double(snapper.target)) < 0.02 {
            hoverIndex = bubbleIndex(at: p)
        }
        hovered = hoverIndex

        let perspective = -1 / (d * 3.2)
        let arrival = arrivalStart.map { now - $0 }
        if let a = arrival { if a > 0.7 { arrivalStart = nil } else { busy = true } }
        let screenMid = CGPoint(x: w / 2, y: h / 2)

        if simulate(dt: dt, lo: lo, hi: hi, pageVel: stripV, pageAccel: pageAccel, physics: physics) { busy = true }

        for page in lo...hi {
            let r = pages.range(page)
            guard !r.isEmpty else { continue }
            let pageShift = CGFloat(page) * h      // page layer origin within the strip
            for i in r {
                let n = nodes[i]
                // A bubble an app is held over (to make a folder) grows as on hover.
                let wantHover: CGFloat = hoverIndex == i || merge?.target == i ? 1 : 0
                let wantPress: CGFloat = pressed == i && dragging == nil ? 1 : 0
                // Hover: critically damped spring, ~0.15 s to settle (placeholder until measured).
                let hw = HomeView.hoverOmega, hdt = CGFloat(min(dt, 1.0 / 30))
                n.hoverV += (hw * hw * (wantHover - n.hover) - 2 * hw * n.hoverV) * hdt
                n.hover += n.hoverV * hdt
                n.press += (wantPress - n.press) * CGFloat(1 - exp(-dt * 37))      // ~80 ms
                n.pressShade.opacity = Float(0.15 * n.press)
                if abs(n.hover - wantHover) < 0.002, abs(n.hoverV) < 0.05 { n.hover = wantHover; n.hoverV = 0 } else { busy = true }
                if abs(n.press - wantPress) < 0.002 { n.press = wantPress } else { busy = true }

                var position = n.pos
                var opacity: Float = 1
                var scale: CGFloat = 1 + HomeView.hoverGrowth * n.hover - 0.06 * n.press
                var z: CGFloat = n.hover > 0.01 ? 10 : 0
                if let a = arrival, !reduceMotion {
                    // Fly in from beyond the screen edge along the line from the centre.
                    let k = CGFloat(Motion.easeOut((a - Double(n.slot) * 0.008) / 0.36))
                    let viewPos = CGPoint(x: n.pos.x, y: n.pos.y + pageShift - CGFloat(off) * h)
                    var dir = CGPoint(x: viewPos.x - screenMid.x, y: viewPos.y - screenMid.y)
                    let len = max(1, (dir.x * dir.x + dir.y * dir.y).squareRoot())
                    dir = CGPoint(x: dir.x / len, y: dir.y / len)
                    let far = max(w, h) * 0.45
                    position.x += dir.x * far * (1 - k)
                    position.y += dir.y * far * (1 - k)
                    scale *= 1.8 - 0.8 * k
                    opacity = Float(min(1, k * 1.6))
                }
                // Video: the dragged ball stays at its hover size (1.15×), opaque, above the others.
                if dragging == i { scale = 1 + HomeView.hoverGrowth; z = 100 }
                // Held over another bubble (to make a folder): only the target's name shows.
                let labelOpacity: Float = dragging == i && merge != nil ? 0 : 1
                if n.label.opacity != labelOpacity { n.label.opacity = labelOpacity }
                // The open folder's bubble: the card stands in for it.
                if let op = openPanel, op.key == n.app.path { opacity = 0 }

                n.container.transform = scale == 1 ? CATransform3DIdentity : CATransform3DMakeScale(scale, scale, 1)
                n.container.position = position
                n.container.opacity = opacity
                n.container.zPosition = z
                // In-place glass response: the ball turns in 3D, its highlight slides against it.
                if n.tiltX != 0 || n.tiltY != 0 {
                    var t = CATransform3DIdentity
                    t.m34 = perspective
                    t = CATransform3DRotate(t, n.tiltX, 1, 0, 0)
                    t = CATransform3DRotate(t, -n.tiltY, 0, 1, 0)
                    n.body.transform = t
                } else if !CATransform3DIsIdentity(n.body.transform) {
                    n.body.transform = CATransform3DIdentity
                }
                n.dot.isHidden = !n.running
            }
        }

        if tickPanel(dt: dt) { busy = true }

        if let s = launchStart {
            busy = true
            // Done when the fade has run and the app is in front; a slow app keeps the launcher
            // dimmed at 20% (no empty screen) for at most 1.2 s.
            if (now - s >= Self.launchZoom && launchActivated) || now - s >= Self.launchHoldMax {
                launchStart = nil
                onLaunchAnimationDone?()
            }
        }
        return busy
    }

    /// The wallpaper moves a little with the page: it leans with the page's speed and follows
    /// ~30% of a rubber-band pull, on a soft spring.
    @discardableResult
    private func updateSky(dt: Double, stripV: CGFloat, rubber: CGFloat) -> Bool {
        let h = bounds.height
        guard !reduceMotion, wallpaperParallax, h > 0 else { skyY = 0; skyV = 0; return false }
        let target = min(max(stripV * 0.03, -h * 0.08), h * 0.08) - rubber * h * 0.3
        let k: CGFloat = 70, c: CGFloat = 2 * 0.85 * 70.0.squareRoot()
        let subs = max(1, Int((dt * 240).rounded(.up)))
        let hs = CGFloat(dt) / CGFloat(subs)
        for _ in 0..<subs {
            skyV += (k * (target - skyY) - c * skyV) * hs
            skyY += skyV * hs
        }
        if abs(target - skyY) < 0.2, abs(skyV) < 1 { skyY = target; skyV = 0 }
        return skyY != target || skyV != 0
    }

    private func updateStrip() {
        strip.position = CGPoint(x: bounds.midX, y: bounds.midY - CGFloat(snapper.offset) * bounds.height)
    }

    // MARK: Type to find

    /// What has been typed. No field is shown: the apps that match gather on the first page,
    /// best first, with the best one focused (Return opens it).
    private(set) var typed = SearchText()
    /// While searching: the real order and pages, the page searched from, and the search keys.
    private struct SearchState {
        let nodes: [BubbleNode], pages: PageModel, page: Int
        /// The apps inside folders, as bubbles of their own while searching.
        let extra: [BubbleNode]
        let keys: [AppSearch.Key], opens: [Int]
        var all: [BubbleNode] { nodes + extra }
    }
    private var search: SearchState?
    /// The pages as arranged by the user (not the search results).
    private var realPages: PageModel { search?.pages ?? pages }
    var isSearching: Bool { search != nil }
    var searchText: String { typed.text }
    /// Times each app was opened, by path: ties in the ranking go to the one opened more often.
    var launchCounts: [String: Int] = [:]
    /// After a keystroke: matches, ms to rank them, ms from the key to the frame showing them.
    var onSearchTiming: ((Int, Double, Double) -> Void)?
    private var pendingSearchFrame: (start: Double, matches: Int, rankMs: Double)?
    private var keyTime = 0.0
    fileprivate var markedText = ""

    static func searchKey(for app: AppEntry) -> AppSearch.Key {
        let file = app.url.deletingPathExtension().lastPathComponent
        // A folder's key is not a file name: it is found by its name only.
        return AppSearch.key(name: app.name, otherNames: app.isFolder || file == app.name ? [] : [file])
    }

    /// Types `text` as a new search (for remote tests); empty clears it, like Esc.
    func setSearch(_ text: String) {
        keyTime = CACurrentMediaTime()
        typed = SearchText()
        typed.type(text)
        typedChanged()
    }

    fileprivate func typeText(_ s: String) {
        guard !isEditing, dragging == nil, launchStart == nil else { return }
        let before = typed.text
        typed.type(s)
        if typed.text != before { typedChanged() }
    }

    private func typedChanged() {
        guard typed.isActive else { endSearch(animated: true); return }
        let t = CACurrentMediaTime()
        if search == nil {
            closePanel(animated: false)
            // Apps inside folders are found too, and show as ordinary results.
            let extra = apps.filter(\.isFolder).flatMap(\.members).map { app -> BubbleNode in
                let n = BubbleNode(app: app)
                prepare(n)
                n.container.opacity = 0
                return n
            }
            let all = nodes + extra
            let keys = all.map { n -> AppSearch.Key in
                if let k = n.searchKey { return k }
                let k = Self.searchKey(for: n.app); n.searchKey = k; return k
            }
            search = SearchState(nodes: nodes, pages: pages, page: snapper.target, extra: extra,
                                 keys: keys, opens: all.map { launchCounts[$0.app.path] ?? 0 })
            if !extra.isEmpty { renderArt(extra, generation: renderGeneration) }
        }
        guard let s = search else { return }
        let all = s.all
        let ranked = AppSearch.search(typed.text, keys: s.keys, opens: s.opens)
        let rankMs = (CACurrentMediaTime() - t) * 1000
        var hit = [Bool](repeating: false, count: all.count)
        for i in ranked { hit[i] = true }
        var order = ranked.map { all[$0] }
        order.reserveCapacity(all.count)
        for (i, n) in all.enumerated() where !hit[i] { order.append(n) }
        arrange(order, pages: PageModel(count: ranked.count, perPage: layoutSpec.perPage), page: 0, animated: isShowing)
        keyboardFocus = ranked.isEmpty ? nil : 0
        setDotsHidden(true, animated: isShowing)
        pendingSearchFrame = (keyTime, ranked.count, rankMs)
    }

    /// Back to the user's own pages, on the page the search started from.
    func endSearch(animated: Bool) {
        typed = SearchText()
        markedText = ""
        inputContext?.discardMarkedText()
        guard let s = search else { return }
        search = nil
        keyboardFocus = nil
        pendingSearchFrame = nil
        arrange(s.nodes, pages: s.pages, page: s.page, animated: animated && isShowing)
        for n in s.extra { n.container.removeFromSuperlayer() }
        setDotsHidden(false, animated: animated && isShowing)
    }

    private func setDotsHidden(_ hide: Bool, animated: Bool) {
        let to: Float = hide ? 0 : 1
        guard dotsLayer.opacity != to else { return }
        if animated {
            let a = CABasicAnimation(keyPath: "opacity")
            a.fromValue = dotsLayer.presentation()?.opacity ?? dotsLayer.opacity
            a.toValue = to
            a.duration = 0.15
            dotsLayer.add(a, forKey: "search")
        }
        dotsLayer.opacity = to
    }

    /// Apps on the page(s) in view now.
    private func appsInView() -> Set<ObjectIdentifier> {
        let off = snapper.offset
        var s = Set<ObjectIdentifier>()
        for p in max(0, Int(off.rounded(.down)))...max(0, Int(off.rounded(.up))) {
            for i in pages.range(p) { s.insert(ObjectIdentifier(nodes[i])) }
        }
        return s
    }

    /// Shows a new arrangement (search results, or the user's pages again). Apps that stay in
    /// view glide from where they are to their new slot on the same spring as a reorder; apps
    /// that come into view fade in at their slot; apps that leave fade out where they are.
    /// With Reduce Motion: a crossfade.
    private func arrange(_ order: [BubbleNode], pages newPages: PageModel, page: Int, animated: Bool) {
        let h = bounds.height
        let before = appsInView()
        var onScreen: [ObjectIdentifier: CGPoint] = [:]
        for n in nodes where before.contains(ObjectIdentifier(n)) {
            onScreen[ObjectIdentifier(n)] = CGPoint(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(snapper.offset)) * h)
        }
        pressed = nil; pressedEmpty = false; pressStart = nil; hovered = nil
        nodes = order
        pages = newPages
        // Page layers for the new page count (the wallpaper choices stay with the real pages).
        while pageLayers.count < pages.pageCount {
            let l = CALayer()
            l.actions = Self.noActions
            l.frame = CGRect(x: 0, y: CGFloat(pageLayers.count) * h, width: bounds.width, height: h)
            pageLayers.append(l)
            strip.addSublayer(l)
        }
        let pageNow = min(max(snapper.target, 0), pages.pageCount - 1)
        // Apps leaving view fade where they are, on the page in view (their own may go away).
        for n in nodes.dropFirst(pages.count) where before.contains(ObjectIdentifier(n)) {
            let p = onScreen[ObjectIdentifier(n)]!
            n.page = pageNow
            n.pos = CGPoint(x: p.x, y: p.y - (CGFloat(pageNow) - CGFloat(snapper.offset)) * h)
            pageLayers[pageNow].addSublayer(n.container)
            n.container.position = n.pos
        }
        snapper.pageCount = pages.pageCount
        reassignSlots()
        while pageLayers.count > pages.pageCount {
            let l = pageLayers.removeLast()
            for c in l.sublayers ?? [] { pageLayers[pageNow < pageLayers.count ? pageNow : 0].addSublayer(c) }
            l.removeFromSuperlayer()
        }
        snapper.jump(to: page)
        updateStrip()
        rebuildDots()
        layoutDots()

        let after = appsInView()
        let glide = animated && !reduceMotion
        if animated && reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.15
            strip.add(fade, forKey: "fade")
        }
        for (i, n) in nodes.enumerated() {
            let id = ObjectIdentifier(n)
            guard i < pages.count else {
                // Not shown: out of the way, faded.
                if glide && before.contains(id) { fade(n, in: false) } else { n.container.removeAnimation(forKey: "search") }
                n.container.opacity = 0
                continue
            }
            fitLabel(n)
            if glide, after.contains(id), let p = onScreen[id] {
                n.pos = CGPoint(x: p.x, y: p.y - (CGFloat(n.page) - CGFloat(snapper.offset)) * h)
            } else {
                n.pos = centers.isEmpty ? n.pos : centers[n.slot]
                n.vel = .zero
                if glide && after.contains(id) { fade(n, in: true) } else { n.container.removeAnimation(forKey: "search") }
            }
            n.container.position = n.pos
            if after.contains(id) { n.container.opacity = 1 }
        }
        wake()
    }

    /// The quick fade (and slight shrink) of an app joining or leaving the results.
    private func fade(_ n: BubbleNode, in show: Bool) {
        let o = CABasicAnimation(keyPath: "opacity")
        o.fromValue = show ? 0 : (n.container.presentation()?.opacity ?? 1)
        o.toValue = show ? 1 : 0
        let s = CABasicAnimation(keyPath: "transform.scale")
        s.fromValue = show ? 0.8 : 1
        s.toValue = show ? 1 : 0.8
        let g = CAAnimationGroup()
        g.animations = [o, s]
        g.duration = 0.15
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        n.container.add(g, forKey: "search")
    }

    // MARK: Drag to reorder

    private func updateDrag(now: Double) {
        guard let i = dragging, let p = pointer, !centers.isEmpty else { edgeHoldStart = nil; return }
        let h = bounds.height
        // Hold against the top or bottom edge to change page.
        let edge = h * 0.06
        if p.y < edge || p.y > h - edge {
            if edgeHoldStart == nil { edgeHoldStart = now }
            if let s = edgeHoldStart, now - s > 0.7 {
                if snapper.go(to: snapper.target + (p.y < edge ? -1 : 1)) { updateDots() }
                edgeHoldStart = now
            }
        } else {
            edgeHoldStart = nil
        }
        // Slot nearest the pointer on the page that is showing.
        guard abs(snapper.offset - Double(snapper.target)) < 0.25 else { return }
        let page = snapper.target
        let pageY = (CGFloat(page) - CGFloat(snapper.offset)) * h
        // Edit mode: an app held over the middle of another bubble for 0.4 s makes a folder (or
        // goes into the folder) when let go; meanwhile nothing reorders.
        if isEditing, !nodes[i].app.isFolder {
            // A full folder (10 apps) takes no more.
            let over = pages.range(page).first { j in
                j != i && hypot(p.x - nodes[j].pos.x, p.y - (nodes[j].pos.y + pageY)) < diameter * 0.42
                    && !(nodes[j].app.isFolder && folders.isFull(nodes[j].app.path))
            }
            if let j = over {
                if merge?.target != j { setMerge((j, now, false)) }
                else if let m = merge, !m.armed, now - m.since >= Self.mergeHold { setMerge((j, m.since, true)) }
                reorderHold = nil
                return
            }
            if merge != nil { setMerge(nil) }
        }
        guard let best = nearSlot(p, page: page) else { reorderHold = nil; return }
        // Edit mode: beside another bubble, rest a moment before it makes room (so the pointer
        // can pass through to its middle). Empty slots and normal mode: at once, as before.
        if isEditing {
            let occupant = pages.start(page) + best
            if pages.range(page).contains(occupant) && occupant != i {
                if reorderHold?.slot != best { reorderHold = (best, now); return }
                if let r = reorderHold, now - r.since < 0.15 { return }
            }
        }
        reorderHold = nil
        move(dragged: i, toSlot: best, page: page)
    }

    /// The slot near the pointer on `page`, if the pointer is close to one (so passing between
    /// rows doesn't shuffle).
    private func nearSlot(_ p: CGPoint, page: Int) -> Int? {
        let pageY = (CGFloat(page) - CGFloat(snapper.offset)) * bounds.height
        var best = 0
        var bestD = CGFloat.greatestFiniteMagnitude
        for (s, c) in centers.enumerated() {
            let dx = p.x - c.x, dy = p.y - (c.y + pageY)
            let dd = dx * dx + dy * dy
            if dd < bestD { bestD = dd; best = s }
        }
        return bestD < (diameter * 0.6) * (diameter * 0.6) ? best : nil
    }

    /// Moves the dragged app to a slot (the reflow animates).
    private func move(dragged i: Int, toSlot best: Int, page: Int) {
        var model = pages
        let target = model.move(from: i, toPage: page, slot: best)
        guard target != i || model != pages else { return }
        nodes.insert(nodes.remove(at: i), at: target)
        apps.insert(apps.remove(at: i), at: target)
        let grew = model.pageCount != pages.pageCount
        pages = model
        dragging = target
        pressed = target
        if grew { rebuildPages() } else { reassignSlots() }
    }

    /// Ends a drag and saves the new order (on release, or when the launcher hides mid-drag).
    private func finishDrag() {
        guard let i = dragging else { return }
        if let m = merge {
            setMerge(nil)
            if m.armed { dragging = nil; makeFolder(dragged: i, onto: m.target) }
            else if let p = pointer, let best = nearSlot(p, page: snapper.target) {
                // Let go over a bubble before the folder hold: it moves there, as before.
                move(dragged: i, toSlot: best, page: snapper.target)
            }
        }
        reorderHold = nil
        dragging = nil
        edgeHoldStart = nil
        onReorder?(apps)
        savePages()
    }

    // MARK: Hit testing

    private func bubbleIndex(at p: CGPoint) -> Int? {
        let h = bounds.height
        let off = snapper.offset
        let page = Int(off.rounded())
        guard page >= 0, page < pageLayers.count else { return nil }   // rubber-banding past an end
        let pageY = (CGFloat(page) - CGFloat(off)) * h
        let range = pages.range(page)
        guard !range.isEmpty else { return nil }
        let r = diameter / 2
        for i in range {
            let c = nodes[i].pos
            let dx = p.x - c.x, dy = p.y - (c.y + pageY)
            if dx * dx + dy * dy <= r * r { return i }
        }
        return nil
    }

    private func dotIndex(at p: CGPoint) -> Int? {
        let hit = max(dotGap / 2, 12)
        for (i, l) in pageDots.enumerated() where abs(l.position.x - p.x) < hit * 1.4 && abs(l.position.y - p.y) < hit {
            return i
        }
        return nil
    }

    // MARK: Paging

    func goToPage(_ p: Int) {
        wake()
        if reduceMotion {
            let fade = CATransition()
            fade.type = .fade
            fade.duration = 0.18
            strip.add(fade, forKey: "fade")
            snapper.jump(to: p)
        } else {
            snapper.go(to: p)
        }
        keyboardFocus = keyboardFocus.flatMap { _ in pages.range(snapper.target).first }
        updateDots()
    }

    func step(_ dir: Int) { goToPage(snapper.target + dir) }

    var currentPage: Int { snapper.target }
    var pageCount: Int { pageLayers.count }

    // MARK: Launch

    /// Opening an app, the macOS way (like Launchpad). The app is asked to open on the click,
    /// before any animation. Then the whole launcher eases forward from the clicked icon
    /// (1 → 1.06) as it fades, on a critically damped spring (response 0.28 s, no bounce); the
    /// clicked icon fades a beat later so it stays the focus. The fade stops at 20% until the app
    /// is in front (or 1.2 s), so a slow app never leaves an empty screen. macOS then opens the
    /// app's window with its own animation.
    static let launchZoom = 0.28
    static let launchHoldMax = 1.2
    static let launchHold: Float = 0.2
    private var launchActivated = false
    /// When the click (or Return) that launched arrived; the app delegate logs how long the
    /// launch call took after it.
    private(set) var launchClickTime = 0.0

    /// The launched app is in front (or was already running).
    func appActivated() { launchActivated = true; wake() }

    private func launch(index i: Int) {
        if nodes[i].app.isFolder, launchStart == nil { openFolder(index: i, fromSearch: search != nil); return }
        guard !isEditing else { return }
        let n = nodes[i]
        launch(node: n, center: CGPoint(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height))
    }

    /// Opens the app of bubble `n` (on the home screen or in a folder) whose centre is at
    /// `center` in the scene.
    private func launch(node n: BubbleNode, center: CGPoint) {
        launchClickTime = CACurrentMediaTime()
        if launchStart != nil {                 // a second click finishes at once
            launchStart = nil
            onLaunchAnimationDone?()
            return
        }
        launchActivated = false
        onLaunch?(n.app)                         // start the app first: it loads while we animate
        guard let root = layer else { onLaunchAnimationDone?(); return }
        let b = bounds

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let anchor = CGPoint(x: center.x / b.width, y: center.y / b.height)
        scene.anchorPoint = anchor
        scene.position = CGPoint(x: anchor.x * b.width, y: anchor.y * b.height)
        n.pressShade.opacity = 0
        CATransaction.commit()

        func spring(_ key: String, _ from: Any, _ to: Any, delay: Double = 0, response: Double = 0.28) -> CAAnimation {
            let a: CABasicAnimation
            if reduceMotion {
                a = CABasicAnimation(keyPath: key)
                a.duration = 0.15
            } else {
                let sp = CASpringAnimation(keyPath: key)
                let w = 2 * Double.pi / response
                sp.mass = 1; sp.stiffness = w * w; sp.damping = 2 * w     // damping ratio 1: no bounce
                sp.duration = sp.settlingDuration
                a = sp
            }
            a.fromValue = from; a.toValue = to
            a.beginTime = delay > 0 ? CACurrentMediaTime() + delay : 0
            a.fillMode = .both
            a.isRemovedOnCompletion = false
            return a
        }
        let hold = Self.launchHold
        if !reduceMotion {
            scene.add(spring("transform", NSValue(caTransform3D: CATransform3DIdentity),
                             NSValue(caTransform3D: CATransform3DMakeScale(1.06, 1.06, 1))), forKey: "t")
        }
        // Fade the wallpaper, dots and every other bubble; the clicked one a beat later.
        root.backgroundColor = nil
        for l in backgroundLayers { l.add(spring("opacity", 1.0, hold), forKey: "o") }
        let lo = max(0, Int(snapper.offset.rounded(.down))), hi = min(pageLayers.count - 1, Int(snapper.offset.rounded(.up)))
        for m in nodes where m.page >= lo && m.page <= hi && m !== n {
            m.container.add(spring("opacity", 1.0, hold), forKey: "o")
        }
        // From a folder: the card and the folder's other apps fade with the rest.
        if let panel = openPanel {
            for l in [panel.ring, panel.title, panel.back] as [CALayer] { l.add(spring("opacity", 1.0, hold), forKey: "o") }
            for m in panel.nodes where m !== n { m.container.add(spring("opacity", 1.0, hold), forKey: "o") }
        }
        n.container.add(spring("opacity", 1.0, hold, delay: reduceMotion ? 0 : 0.06, response: 0.34), forKey: "o")
        launchStart = clock()
        wake()
    }

    // MARK: Events

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseMoved, .activeAlways, .inVisibleRect, .mouseEnteredAndExited],
                                       owner: self, userInfo: nil))
    }

    override func mouseMoved(with event: NSEvent) {
        wake()
        let p = toScene(convert(event.locationInWindow, from: nil))
        let t = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        if let last = pointer, let lt = lastPointerTime { pointerPush(from: last, to: p, dt: t - lt) }
        lastPointerTime = t
        pointer = p
        keyboardFocus = nil
    }

    override func mouseExited(with event: NSEvent) { if dragging == nil { pointer = nil }; wake() }

    override func mouseDown(with event: NSEvent) {
        wake()
        let p = toScene(convert(event.locationInWindow, from: nil))
        pointer = p
        pressPoint = p
        pressStart = clock()
        pressConsumed = false
        keyboardFocus = nil
        if openPanel != nil { pressStart = nil; panelMouseDown(p); return }
        if let i = bubbleIndex(at: p) { pressed = i; return }
        if let d = dotIndex(at: p) { pressStart = nil; goToPage(d); return }
        pressedEmpty = true
    }

    override func mouseDragged(with event: NSEvent) {
        wake()
        let p = toScene(convert(event.locationInWindow, from: nil))
        pointer = p
        if openPanel != nil, dragging == nil { panelMouseDragged(p); return }
        if dragging == nil, search == nil, let i = pressed, hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 6 {
            dragging = i
            pressStart = nil
        }
    }

    override func mouseUp(with event: NSEvent) {
        wake()
        let p = toScene(convert(event.locationInWindow, from: nil))
        defer { pressed = nil; pressedEmpty = false; pressStart = nil; pressConsumed = false }
        if openPanel != nil, dragging == nil { panelMouseUp(p); return }
        if dragging != nil { finishDrag(); return }
        if pressConsumed { return }                    // the long press that opened edit mode
        if isEditing {
            // A click on a folder opens it (to rename it or arrange its apps); on an app, its
            // options (Create Folder).
            if let i = pressed, bubbleIndex(at: p) == i {
                if nodes[i].app.isFolder { openFolder(index: i) } else { showIconMenu(i, at: p) }
                return
            }
            // In edit mode a click on an icon does nothing; a click on empty space leaves.
            if pressedEmpty, bubbleIndex(at: p) == nil, dotIndex(at: p) == nil { setEditing(false) }
            return
        }
        if let i = pressed, bubbleIndex(at: p) == i { launch(index: i); return }
        if pressedEmpty, bubbleIndex(at: p) == nil, dotIndex(at: p) == nil { onDismiss?() }
    }

    override func scrollWheel(with event: NSEvent) {
        wake()
        if openPanel != nil { return }              // an open folder (one page) holds the home screen still
        // Synthetic events can carry a zero timestamp; fall back to the same clock.
        let now = event.timestamp > 0 ? event.timestamp : ProcessInfo.processInfo.systemUptime
        let isGesture = !event.phase.isEmpty || !event.momentumPhase.isEmpty
        if isGesture {
            guard event.momentumPhase.isEmpty else { return }     // the snap spring replaces momentum
            let dy = event.hasPreciseScrollingDeltas ? event.scrollingDeltaY : event.scrollingDeltaY * 10
            if event.phase.contains(.began) || event.phase.contains(.mayBegin) {
                snapper.trackBegan(time: now)
            }
            if event.phase.contains(.changed) || event.phase.contains(.began) {
                snapper.trackChanged(deltaPages: -Double(dy) / Double(bounds.height), time: now)
            }
            if event.phase.contains(.ended) {
                snapper.trackEnded(time: now)
                updateDots()
            } else if event.phase.contains(.cancelled) {
                snapper.trackCancelled()
                updateDots()
            }
            return
        }
        // Mouse wheel: one notch, one page. A short guard absorbs the extra events a
        // single detent can produce with acceleration on.
        let dy = event.scrollingDeltaY
        guard abs(dy) > 0.1 else { return }
        if now - lastWheelStep < 0.12 { return }
        lastWheelStep = now
        step(dy > 0 ? -1 : 1)
    }

    override func keyDown(with event: NSEvent) {
        wake()
        keyTime = CACurrentMediaTime()
        // Composing in an input method (pinyin…): everything goes to it until it commits.
        if hasMarkedText(), inputContext?.handleEvent(event) == true { return }
        if openPanel != nil, panelKeyDown(event) { return }
        let cmd = event.modifierFlags.contains(.command)
        if cmd, let ch = event.charactersIgnoringModifiers {
            if let n = Int(ch), (1...9).contains(n) { closePanel(animated: false); goToPage(n - 1); return }
            if ch == "f" && allowsMeterKey { showMeter.toggle(); return }
            if ch == "q" { NSApp.terminate(nil); return }
            if ch == "w" { onDismiss?(); return }
        }
        switch Int(event.keyCode) {
        case 125, 121: step(+1)                       // down, page down
        case 126, 116: step(-1)                       // up, page up
        case 115: goToPage(0)                         // home
        case 119: goToPage(pageCount - 1)             // end
        case 124: moveFocus(+1)                       // right
        case 123: moveFocus(-1)                       // left
        case 36, 76:                                  // return, enter
            if isEditing { setEditing(false); return }
            if let i = keyboardFocus ?? hovered { launch(index: i) }
        case 53:                                      // esc: the search first, then the launcher
            if isEditing { setEditing(false) } else if typed.escape() { endSearch(animated: true) } else { onDismiss?() }
        case 51, 117:                                 // backspace, forward delete
            if typed.isActive { typed.backspace(); typedChanged() }
        default:
            // Letters, digits, punctuation: find apps. Not in edit mode, during a drag or while
            // an app is opening; never with ⌘ ⌃ ⌥ (those are shortcuts).
            let mods = event.modifierFlags.intersection([.command, .control, .option, .function])
            if !isEditing, dragging == nil, launchStart == nil, mods.isEmpty, inputContext?.handleEvent(event) == true { return }
            super.keyDown(with: event)
        }
    }

    private func moveFocus(_ dir: Int) {
        // On an empty page, start from the first app after it (or the last app before it).
        guard pages.count > 0 else { return }
        let first = pages.range(snapper.target).first ?? min(pages.start(snapper.target), pages.count - 1)
        var i = (keyboardFocus ?? hovered).map { $0 + dir } ?? first
        i = min(max(i, 0), pages.count - 1)
        keyboardFocus = i
        pointer = nil
        let page = pages.page(of: i)
        if page != snapper.target { goToPage(page); keyboardFocus = i }
    }
}

// MARK: - Folders

extension HomeView {
    /// The home screen from the catalogue: every app installed (`all`), the top-level order of
    /// keys (app paths and folder keys) and the folders.
    func setLibrary(all: [AppEntry], top: [String], folders f: FolderSet) {
        installed = Dictionary(all.map { ($0.path, $0) }, uniquingKeysWith: { a, _ in a })
        folders = f
        setApps(top.compactMap { k in
            FolderSet.isFolderKey(k) ? f.folder(key: k).map(folderEntry) : installed[k]
        })
    }

    /// The bubble entry for a folder: its name and its apps, in order.
    fileprivate func folderEntry(_ f: AppFolder) -> AppEntry {
        AppEntry.folder(f, members: f.apps.compactMap { installed[$0] })
    }

    fileprivate func autoName(_ paths: [String]) -> String {
        FolderNaming.name(categories: paths.map { installed[$0]?.category }, chinese: chineseNames)
    }

    /// Everything a bubble needs to show (its shadow, name and size, the idle bob, the wobble).
    fileprivate func prepare(_ n: BubbleNode) {
        fitLabel(n)
        n.shade.contents = BubbleArt.shadowImage(diameter: diameter, scale: scale)
        n.art.contents = art.cached(n.app)
        if shimmerOn { n.setShimmer(true, diameter: diameter) }
        if isEditing && !reduceMotion { setWobble(n, true) }
    }

    /// Changes what bubble `i` shows (a folder's apps changed, or a folder became an app).
    fileprivate func replaceEntry(at i: Int, with e: AppEntry) {
        apps[i] = e
        let n = nodes[i]
        n.app = e
        n.searchKey = nil
        n.labelKey = ""
        fitLabel(n)
        n.running = !e.isFolder && runningPaths.contains(e.path); n.dot.isHidden = !n.running
        art.prepare(diameter: diameter, scale: scale)
        // One bubble, drawn now so it never shows the old picture (a folder of a few icons: ~ms).
        BubbleArt.beginBatch()
        n.art.contents = art.render(e)
        BubbleArt.endBatch()
    }

    /// Takes bubble `i` off the home screen (it went into a folder). Its page keeps its place.
    @discardableResult
    fileprivate func removeEntry(at i: Int) -> BubbleNode {
        let n = nodes.remove(at: i)
        apps.remove(at: i)
        pages.remove(at: i)
        if let k = keyboardFocus { keyboardFocus = k == i ? nil : (k > i ? k - 1 : k) }
        reassignSlots()
        return n
    }

    /// Puts a bubble for `e` at index `i` on page `p` (an app came out of a folder).
    @discardableResult
    fileprivate func insertEntry(_ e: AppEntry, at i: Int, page p: Int) -> BubbleNode {
        let n = BubbleNode(app: e)
        nodes.insert(n, at: i)
        apps.insert(e, at: i)
        let before = pages.pageCount
        pages.insert(at: i, page: p)
        n.page = p
        n.slot = pages.slot(of: i)
        n.running = runningPaths.contains(e.path); n.dot.isHidden = !n.running
        if !centers.isEmpty { n.pos = centers[min(n.slot, centers.count - 1)] }
        n.placed = true
        if pages.pageCount != before { rebuildPages() } else { reassignSlots() }
        prepare(n)
        if n.art.contents == nil {
            BubbleArt.beginBatch()
            n.art.contents = art.render(e)
            BubbleArt.endBatch()
        }
        return n
    }

    fileprivate func foldersChanged() {
        onFoldersChanged?(folders)
        onReorder?(apps)
        savePages()
    }

    /// The bubble an app is held over (or none), with its ring once the hold is long enough.
    fileprivate func setMerge(_ m: (target: Int, since: Double, armed: Bool)?) {
        let wasArmed = merge?.armed == true
        merge = m
        guard let m, m.armed else {
            if wasArmed || mergeRing.superlayer != nil { mergeRing.removeFromSuperlayer() }
            return
        }
        let n = nodes[m.target], d = diameter
        mergeRing.actions = Self.noActions
        mergeRing.bounds = CGRect(x: 0, y: 0, width: d * 1.16, height: d * 1.16)
        mergeRing.cornerRadius = d * 0.58
        mergeRing.position = CGPoint(x: d / 2, y: d / 2)
        mergeRing.borderWidth = max(2, d * 0.03)
        mergeRing.borderColor = CGColor(gray: 1, alpha: 0.85)
        mergeRing.backgroundColor = CGColor(gray: 1, alpha: 0.14)
        mergeRing.shadowColor = .white
        mergeRing.shadowOpacity = 0.7
        mergeRing.shadowRadius = d * 0.08
        mergeRing.shadowOffset = .zero
        n.container.insertSublayer(mergeRing, below: n.ball)
        if !wasArmed {
            // A soft glass ring blooms in.
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 0; o.toValue = 1
            let sc = CABasicAnimation(keyPath: "transform.scale"); sc.fromValue = 0.85; sc.toValue = 1
            let g = CAAnimationGroup(); g.animations = reduceMotion ? [o] : [o, sc]; g.duration = 0.18
            g.timingFunction = CAMediaTimingFunction(name: .easeOut)
            mergeRing.add(g, forKey: "in")
        }
    }

    /// Whether letting go now would make a folder (for checks).
    var mergeArmed: Bool { merge?.armed == true }

    /// The app being dragged (`d`) was let go over bubble `t`: a new folder of the two, in
    /// `t`'s place, or the app goes into `t` if that is a folder.
    fileprivate func makeFolder(dragged d: Int, onto t: Int) {
        guard d != t, d < nodes.count, t < nodes.count, !nodes[d].app.isFolder else { return }
        let dragged = nodes[d].app, target = nodes[t].app
        let entry: AppEntry
        if target.isFolder {
            guard folders.add(dragged.path, to: target.path) else { return }
            if let f = folders.folder(key: target.path) { folders.setAutoName(f.key, autoName(f.apps)) }
            guard let f = folders.folder(key: target.path) else { return }
            entry = folderEntry(f)
        } else {
            let key = folders.create(target.path, dragged.path, name: autoName([target.path, dragged.path]))
            guard let f = folders.folder(key: key) else { return }
            entry = folderEntry(f)
        }
        let gone = nodes[d]
        let targetPos = nodes[t].container.position, targetSuper = nodes[t].container.superlayer
        replaceEntry(at: t, with: entry)
        removeEntry(at: d)
        pressed = nil
        // The app sinks into the folder.
        if reduceMotion {
            gone.container.removeFromSuperlayer()
        } else {
            CATransaction.begin()
            CATransaction.setCompletionBlock { gone.container.removeFromSuperlayer() }
            let to = gone.container.superlayer.map { $0.convert(targetPos, from: targetSuper) } ?? targetPos
            let pos = CABasicAnimation(keyPath: "position"); pos.fromValue = gone.container.position; pos.toValue = to
            let sc = CABasicAnimation(keyPath: "transform.scale"); sc.fromValue = 1 + Self.hoverGrowth; sc.toValue = 0.3
            let o = CABasicAnimation(keyPath: "opacity"); o.fromValue = 1; o.toValue = 0
            let g = CAAnimationGroup(); g.animations = [pos, sc, o]; g.duration = 0.22
            g.timingFunction = CAMediaTimingFunction(name: .easeIn)
            g.fillMode = .forwards; g.isRemovedOnCompletion = false
            gone.container.add(g, forKey: "merge")
            gone.container.opacity = 0                  // stays gone even before it is removed
            CATransaction.commit()
        }
        foldersChanged()
        wake()
    }

    /// "New Folder" (edit mode): an empty folder at the end of the page showing. It goes away
    /// when edit mode ends unless apps were put in it.
    @discardableResult
    func newFolder() -> String {
        let name = chineseNames ? "新建文件夹" : "New Folder"
        let key = folders.createEmpty(name: name)
        guard let f = folders.folder(key: key) else { return key }
        let p = min(max(snapper.target, 0), pages.pageCount - 1)
        // On a full page it takes the last place (that app moves on to the next page), so the
        // new folder is where the user is looking.
        let r = pages.range(p)
        insertEntry(folderEntry(f), at: r.count >= pages.perPage ? r.upperBound - 1 : r.upperBound, page: p)
        foldersChanged()
        wake()
        return key
    }

    /// An empty folder (a "New Folder" nothing was put in) is deleted when edit mode ends, as
    /// the Vita deletes empty folders.
    fileprivate func settleFolders() {
        var changed = false
        for f in folders.folders where f.apps.isEmpty {
            _ = folders.settle(key: f.key)
            if let i = apps.firstIndex(where: { $0.path == f.key }) { removeEntry(at: i).container.removeFromSuperlayer() }
            changed = true
        }
        if changed { foldersChanged() }
    }

    /// The Vita way: select an app in edit mode, choose Create Folder. The folder takes the
    /// app's place with the app inside.
    @discardableResult
    func createFolder(fromIndex i: Int) -> String? {
        guard nodes.indices.contains(i), !nodes[i].app.isFolder else { return nil }
        let app = nodes[i].app
        let key = folders.create(app.path, name: autoName([app.path]))
        guard let f = folders.folder(key: key) else { return nil }
        replaceEntry(at: i, with: folderEntry(f))
        foldersChanged()
        wake()
        return key
    }

    /// Edit mode: a click on an app offers what the Vita's options do for a selected icon.
    fileprivate func showIconMenu(_ i: Int, at p: CGPoint) {
        guard window?.isVisible == true else { return }
        let menu = NSMenu()
        let item = NSMenuItem(title: chineseNames ? "创建文件夹" : "Create Folder", action: #selector(menuCreateFolder(_:)), keyEquivalent: "")
        item.target = self
        item.tag = i
        menu.addItem(item)
        let n = nodes[i]
        let c = fromScene(CGRect(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height + diameter * 0.55, width: 0, height: 0))
        menu.popUp(positioning: nil, at: c.origin, in: self)
    }

    @objc fileprivate func menuCreateFolder(_ sender: NSMenuItem) { createFolder(fromIndex: sender.tag) }

    // MARK: Open folder

    /// Opens the folder at bubble `i`, as measured frame by frame in reference
    /// footage at 30 fps): the folder bubble grows past the screen into a big glass ring, the
    /// home screen zooms in toward the bubble and is gone in ~70 ms, and the folder's apps grow
    /// out of the bubble, blurred and faint, sharp and in place by ~0.2 s (critically damped,
    /// response 0.22 s). Nothing dims. With Reduce Motion: a crossfade.
    func openFolder(index i: Int, fromSearch: Bool = false) {
        var i = i
        if search != nil {
            // A search result: `nodes` is the results. Back to the home screen, on the folder's
            // page, and the folder opens from its own bubble there.
            guard fromSearch, nodes.indices.contains(i) else { return }
            let key = nodes[i].app.path
            endSearch(animated: false)
            guard let k = nodes.firstIndex(where: { $0.app.path == key }) else { return }
            i = k
            if nodes[k].page != snapper.target { snapper.jump(to: nodes[k].page); onPageChanged?(snapper.target) }
        }
        guard nodes.indices.contains(i), nodes[i].app.isFolder, openPanel == nil else { return }
        let t0 = CACurrentMediaTime()
        defer { onFolderTiming?((CACurrentMediaTime() - t0) * 1000) }
        if let old = closingPanel { old.root.removeFromSuperlayer(); closingPanel = nil }
        let n = nodes[i]
        let center = CGPoint(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height)
        let panel = FolderPanel(key: n.app.path, entry: n.app, origin: center, originD: diameter)
        openPanel = panel
        pressed = nil; hovered = nil; keyboardFocus = nil
        layoutPanel(panel)
        renderArt(panel.nodes, generation: renderGeneration)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        scene.insertSublayer(panel.root, above: strip)
        for (k, m) in panel.nodes.enumerated() {
            m.pos = panel.slotCenter(k); m.container.position = m.pos
            if shimmerOn { m.setShimmer(true, diameter: panel.d) }
        }
        // The home screen stays zoomed away while the folder is open.
        let zoomed = homeZoom(about: center)
        strip.transform = zoomed
        strip.opacity = 0
        CATransaction.commit()
        setDotsHidden(true, animated: true)
        let r = Self.folderResponse
        if reduceMotion {
            panel.root.add(Self.fade(from: 0, to: 1), forKey: "open")
            strip.add(Self.fade(from: 1, to: 0), forKey: "folder")
        } else {
            // The ring: from the bubble to its full size.
            panel.ring.add(Self.spring("transform", NSValue(caTransform3D: panel.ringCollapsed), NSValue(caTransform3D: CATransform3DIdentity),
                                       response: r.open), forKey: "open")
            panel.ring.add(Self.fade(from: 0.6, to: 1, duration: 0.08), forKey: "openFade")
            // The page: out of the bubble, fading in from ~30 ms, its blur clearing by ~0.2 s.
            panel.card.add(Self.spring("transform", NSValue(caTransform3D: panel.collapsed), NSValue(caTransform3D: CATransform3DIdentity),
                                       response: r.open), forKey: "open")
            let f = Self.fade(from: 0, to: 1, duration: 0.15)
            f.beginTime = CACurrentMediaTime() + 0.03
            panel.card.add(f, forKey: "openFade")
            setLayerBlur(panel.content, from: 6, to: 0, duration: 0.18)
            // The back button appears as the home screen goes.
            let bf = Self.fade(from: 0, to: 1, duration: 0.06)
            bf.beginTime = CACurrentMediaTime() + 0.04
            panel.back.add(bf, forKey: "openFade")
            // The home screen: zooms in toward the bubble, blurs and is gone by ~70 ms.
            let z = CABasicAnimation(keyPath: "transform")
            z.fromValue = NSValue(caTransform3D: CATransform3DIdentity); z.toValue = NSValue(caTransform3D: zoomed)
            z.duration = 0.16; z.timingFunction = CAMediaTimingFunction(name: .easeOut)
            strip.add(z, forKey: "folderZoom")
            let o = Self.fade(from: 1, to: 0, duration: 0.075)
            o.timingFunction = CAMediaTimingFunction(name: .linear)
            strip.add(o, forKey: "folder")
            setStripBlur(8, animated: true, duration: 0.075)
        }
        wake()
    }

    /// Open and close springs (critically damped), from the footage: opening is ~95% there by
    /// 0.14 s, closing 90% by ~0.23 s.
    static let folderResponse = (open: 0.22, close: 0.22)

    /// The home screen zoomed toward a folder bubble at `c` (opening), 1.5×.
    fileprivate func homeZoom(about c: CGPoint) -> CATransform3D {
        let s: CGFloat = 1.5
        let mid = CGPoint(x: bounds.midX, y: bounds.midY)
        return CATransform3DConcat(CATransform3DMakeScale(s, s, 1), CATransform3DMakeTranslation((c.x - mid.x) * (1 - s), (c.y - mid.y) * (1 - s), 0))
    }

    /// A blur on a layer that clears (or grows) once, then is taken off.
    fileprivate func setLayerBlur(_ l: CALayer, from: CGFloat, to: CGFloat, duration: Double) {
        guard let f = CIFilter(name: "CIGaussianBlur") else { return }
        f.name = "blur"
        f.setValue(to, forKey: kCIInputRadiusKey)
        l.filters = [f]
        let a = CABasicAnimation(keyPath: "filters.blur.inputRadius")
        a.fromValue = from; a.toValue = to; a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        if to == 0 { a.delegate = StripBlurCleanup(l) }
        l.add(a, forKey: "blur")
    }

    /// Closes the open folder, as the Vita does: the page shrinks back into the folder bubble
    /// with the ring, and the home screen comes back from zoomed in, sharp again by ~0.22 s.
    func closePanel(animated: Bool = true) {
        endRename(commit: true)
        guard let panel = openPanel else { return }
        openPanel = nil
        panel.closing = true
        setDotsHidden(false, animated: animated)
        let target = folderCenter(panel.key) ?? panel.origin
        let zoomed = homeZoom(about: target)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        strip.transform = CATransform3DIdentity
        strip.opacity = 1
        CATransaction.commit()
        if !animated || panel.root.superlayer == nil {
            strip.removeAnimation(forKey: "folderZoom"); strip.removeAnimation(forKey: "folder")
            panel.root.removeFromSuperlayer()
            setStripBlur(0, animated: false)
            wake()
            return
        }
        if let old = closingPanel { old.root.removeFromSuperlayer() }
        closingPanel = panel
        CATransaction.begin()
        CATransaction.setCompletionBlock { [weak self, weak panel] in
            guard let panel else { return }
            panel.root.removeFromSuperlayer()
            if self?.closingPanel === panel { self?.closingPanel = nil }
        }
        // The layers keep their end state, so nothing shows again when the animations end
        // (before the page is taken away).
        let r = Self.folderResponse
        if reduceMotion {
            panel.root.add(Self.fade(from: 1, to: 0), forKey: "close")
            panel.root.opacity = 0
            strip.add(Self.fade(from: 0, to: 1), forKey: "folder")
            setStripBlur(0, animated: false)
        } else {
            for (l, to) in [(panel.ring, panel.ringOnBubble(target, diameter)), (panel.card, panel.pageInBubble(target, diameter))] {
                let from = l.presentation()?.transform ?? CATransform3DIdentity
                l.removeAnimation(forKey: "open")
                l.add(Self.spring("transform", NSValue(caTransform3D: from), NSValue(caTransform3D: to), response: r.close), forKey: "close")
                l.transform = to
            }
            // The page and the back button go within ~0.13 s; the ring, landing on the bubble,
            // hands over to it at the end.
            panel.card.add(Self.fade(from: panel.card.presentation()?.opacity ?? 1, to: 0, duration: 0.13), forKey: "closeFade")
            panel.card.opacity = 0
            panel.back.add(Self.fade(from: 1, to: 0, duration: 0.06), forKey: "closeFade")
            panel.back.opacity = 0
            let rf = Self.fade(from: 1, to: 0, duration: 0.08)
            rf.beginTime = CACurrentMediaTime() + 0.14
            panel.ring.add(rf, forKey: "closeFade")
            panel.ring.opacity = 0
            setLayerBlur(panel.content, from: 0, to: 6, duration: 0.13)
            // The home screen: from zoomed in to its place, fading in from ~50 ms.
            let from = strip.presentation()?.transform ?? zoomed
            strip.removeAnimation(forKey: "folderZoom")
            let z = Self.spring("transform", NSValue(caTransform3D: CATransform3DEqualToTransform(from, CATransform3DIdentity) ? zoomed : from),
                                NSValue(caTransform3D: CATransform3DIdentity), response: r.close)
            strip.add(z, forKey: "folderZoom")
            let o = Self.fade(from: 0, to: 1, duration: 0.12)
            o.beginTime = CACurrentMediaTime() + 0.03
            strip.add(o, forKey: "folder")
            setStripBlur(0, animated: true, duration: 0.15, from: 8)
        }
        CATransaction.commit()
        wake()
    }

    /// Ends a closing animation at once (the launcher is shown again before it finished).
    fileprivate func finishClosingPanel() {
        guard let panel = closingPanel else { return }
        closingPanel = nil
        panel.root.removeFromSuperlayer()
        strip.removeAnimation(forKey: "folderZoom"); strip.removeAnimation(forKey: "folder")
        setStripBlur(0, animated: false)
    }

    fileprivate func folderCenter(_ key: String) -> CGPoint? {
        guard let i = apps.firstIndex(where: { $0.path == key }), i < nodes.count else { return nil }
        let n = nodes[i]
        return CGPoint(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height)
    }

    /// The first blur the window server draws costs it ~90 ms (it builds the filter), which
    /// stalled the first folder opening. A tiny, almost invisible layer with the same filters,
    /// shown once shortly after the launcher first appears, pays that cost while nothing moves.
    fileprivate func warmFolderBlur() {
        guard !Self.blurWarmed else { return }
        Self.blurWarmed = true
        // The open folder's ring art (~1500 px square, ~8 ms to draw): drawn off the main thread
        // as the launcher shows, so even a folder opened at once doesn't draw it (an opening
        // that comes while it is being drawn waits only for the rest).
        let rd = max(bounds.width * FolderPanel.Vita.ringWidth, bounds.height * FolderPanel.Vita.ringMinHeight)
        let px = Int(min(rd * scale, 1500))
        DispatchQueue.global(qos: .userInitiated).async { _ = BubbleArt.ringImage(px: px) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.isShowing, let a = CIFilter(name: "CIGaussianBlur"), let b = CIFilter(name: "CIGaussianBlur") else { Self.blurWarmed = false; return }
            a.setValue(5, forKey: kCIInputRadiusKey)
            b.setValue(22, forKey: kCIInputRadiusKey)
            let warm = CALayer()
            warm.actions = Self.noActions
            warm.frame = CGRect(x: 0, y: 0, width: 4, height: 4)
            warm.backgroundColor = CGColor(gray: 0, alpha: 0.01)
            warm.opacity = 0.02
            warm.filters = [a]
            warm.backgroundFilters = [b]
            self.layer?.addSublayer(warm)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { warm.removeFromSuperlayer() }
        }
    }

    /// The home screen blurs as it zooms away behind an open folder. Only the page in view is
    /// blurred: a filter on the whole strip (every page, several screens tall) made the window
    /// server blur all of it on every frame of the zoom.
    fileprivate func setStripBlur(_ radius: CGFloat, animated: Bool, duration: Double = 0.25, from start: CGFloat? = nil) {
        if radius > 0 {
            let i = min(max(Int(snapper.offset.rounded()), 0), max(pageLayers.count - 1, 0))
            guard pageLayers.indices.contains(i) else { return }
            if let old = blurredPage, old !== pageLayers[i] { old.filters = nil }
            blurredPage = pageLayers[i]
        }
        guard let l = blurredPage else { return }
        if l.filters == nil, let f = CIFilter(name: "CIGaussianBlur") {
            f.name = "blur"
            f.setValue(0, forKey: kCIInputRadiusKey)
            l.filters = [f]
        }
        let from = start ?? (l.presentation()?.value(forKeyPath: "filters.blur.inputRadius") as? CGFloat) ?? (radius > 0 ? 0 : 8)
        l.setValue(radius, forKeyPath: "filters.blur.inputRadius")
        if animated && !reduceMotion {
            let a = CABasicAnimation(keyPath: "filters.blur.inputRadius")
            a.fromValue = from; a.toValue = radius; a.duration = duration
            a.timingFunction = CAMediaTimingFunction(name: .easeOut)
            if radius == 0 { a.delegate = StripBlurCleanup(l) }
            l.add(a, forKey: "blur")
        } else if radius == 0 {
            l.filters = nil
        }
        if radius == 0 { blurredPage = nil }
    }

    fileprivate func layoutPanel(_ panel: FolderPanel) {
        panel.layout(size: bounds.size, homeD: diameter, scale: scale, topInset: topInset, labelFont: GridLayout.labelFontSize(diameter:))
        for m in panel.nodes where art.cached(m.app) != nil { m.art.contents = art.cached(m.app) }
    }

    /// One frame of the open folder: hover and press on its bubbles, paging, the dragged bubble.
    fileprivate func tickPanel(dt: Double) -> Bool {
        guard let panel = openPanel else { return false }
        var busy = false
        let fdt = CGFloat(min(dt, 1.0 / 30))
        var hover: Int? = panel.focus
        if hover == nil, panel.dragging == nil, launchStart == nil, let p = pointer { hover = panel.index(at: p) }
        panel.hovered = hover
        for (k, m) in panel.nodes.enumerated() {
            let want: CGFloat = hover == k ? 1 : 0
            let hw = Self.hoverOmega
            m.hoverV += (hw * hw * (want - m.hover) - 2 * hw * m.hoverV) * fdt
            m.hover += m.hoverV * fdt
            if abs(m.hover - want) < 0.002, abs(m.hoverV) < 0.05 { m.hover = want; m.hoverV = 0 } else { busy = true }
            let wantPress: CGFloat = panel.pressed == k && panel.dragging == nil ? 1 : 0
            m.press += (wantPress - m.press) * CGFloat(1 - exp(-dt * 37))
            if abs(m.press - wantPress) < 0.002 { m.press = wantPress } else { busy = true }
            m.pressShade.opacity = Float(0.15 * m.press)
            var scale = 1 + Self.hoverGrowth * m.hover - 0.06 * m.press
            var z: CGFloat = m.hover > 0.01 ? 10 : 0
            let slot = panel.slotCenter(k)
            if panel.dragging == k, let p = pointer {
                m.pos = p; scale = 1 + Self.hoverGrowth; z = 100; busy = true
            } else if m.pos != slot {
                // Glide to the slot (reorder) on the reorder spring.
                let gk = Physics.glideStiffness, gc = 2 * Physics.glideZeta * gk.squareRoot()
                if reduceMotion { m.pos = slot; m.vel = .zero } else {
                    let subs = max(1, Int((dt * 240).rounded(.up))), hs = CGFloat(dt) / CGFloat(subs)
                    for _ in 0..<subs {
                        m.vel.x += (gk * (slot.x - m.pos.x) - gc * m.vel.x) * hs
                        m.vel.y += (gk * (slot.y - m.pos.y) - gc * m.vel.y) * hs
                        m.pos.x += m.vel.x * hs; m.pos.y += m.vel.y * hs
                    }
                    if hypot(slot.x - m.pos.x, slot.y - m.pos.y) < 0.3 { m.pos = slot; m.vel = .zero }
                }
                busy = true
            }
            m.container.transform = scale == 1 ? CATransform3DIdentity : CATransform3DMakeScale(scale, scale, 1)
            m.container.position = m.pos
            m.container.zPosition = z
        }
        return busy
    }

    // MARK: Open folder: pointer and keys

    fileprivate func panelMouseDown(_ p: CGPoint) {
        guard let panel = openPanel else { return }
        endRename(commit: true)
        panel.pressedHeader = false
        panel.pressedBack = false
        if panel.onBack(p) { panel.pressedBack = true; panel.pressed = nil; return }
        if let i = panel.index(at: p) { panel.pressed = i; return }
        if panel.onName(p) { panel.pressedHeader = true }
        panel.pressed = nil
    }

    fileprivate func panelMouseDragged(_ p: CGPoint) {
        guard let panel = openPanel else { return }
        if panel.dragging == nil, let i = panel.pressed, hypot(p.x - pressPoint.x, p.y - pressPoint.y) > 6 {
            panel.dragging = i
            panel.focus = nil
        }
        guard let i = panel.dragging else { return }
        // Past the ring, or onto the back button: the app leaves the folder; the folder closes
        // and the bubble follows the pointer on the home screen.
        if !panel.contains(p) || panel.onBack(p) {
            dragOutOfFolder(i, at: p)
            return
        }
        // Inside: the others make room.
        let to = panel.nearestSlot(to: p)
        if to != i, hypot(p.x - panel.slotCenter(to).x, p.y - panel.slotCenter(to).y) < panel.d * 0.6 {
            folders.move(in: panel.key, from: i, to: to)
            panel.update(entry: currentFolderEntry(panel.key) ?? panel.entry)
            panel.dragging = to
            panel.pressed = to
            if let fi = apps.firstIndex(where: { $0.path == panel.key }), let e = currentFolderEntry(panel.key) { replaceEntry(at: fi, with: e) }
        }
    }

    fileprivate func currentFolderEntry(_ key: String) -> AppEntry? { folders.folder(key: key).map(folderEntry) }

    fileprivate func panelMouseUp(_ p: CGPoint) {
        guard let panel = openPanel else { return }
        defer { panel.pressed = nil; panel.pressedHeader = false; panel.pressedBack = false }
        if panel.dragging != nil {
            panel.dragging = nil
            foldersChanged()
            wake()
            return
        }
        if let i = panel.pressed, panel.index(at: p) == i {
            if isEditing { return }                          // edit mode: arrange, don't open
            let m = panel.nodes[i]
            let c = CGPoint(x: panel.cardFrame.minX + m.pos.x, y: panel.cardFrame.minY + m.pos.y)
            launch(node: m, center: c)
            return
        }
        if panel.pressedBack {
            if panel.onBack(p) { closePanel() }              // the back button, as on the Vita
            return
        }
        if panel.pressedHeader, panel.onName(p) { beginRename(); return }
        if !panel.contains(p) { closePanel() }               // a click past the ring
    }

    /// Arrow keys move between the folder's apps, Return opens one, Esc closes the folder.
    /// Typing closes it and searches. Returns whether the key was used.
    fileprivate func panelKeyDown(_ event: NSEvent) -> Bool {
        guard let panel = openPanel else { return false }
        if nameField != nil { return false }
        let count = panel.nodes.count
        func focus(_ i: Int) {
            guard count > 0 else { return }
            let k = min(max(i, 0), count - 1)
            panel.focus = k
            pointer = nil
            wake()
        }
        let cur = panel.focus ?? panel.hovered
        switch Int(event.keyCode) {
        case 124: focus(cur.map { panel.neighbor(of: $0, dx: 1, dy: 0) } ?? 0)
        case 123: focus(cur.map { panel.neighbor(of: $0, dx: -1, dy: 0) } ?? 0)
        case 125: focus(cur.map { panel.neighbor(of: $0, dx: 0, dy: 1) } ?? 0)
        case 126: focus(cur.map { panel.neighbor(of: $0, dx: 0, dy: -1) } ?? 0)
        case 36, 76:
            if let i = cur, i < count, !isEditing {
                let m = panel.nodes[i]
                launch(node: m, center: CGPoint(x: panel.cardFrame.minX + m.pos.x, y: panel.cardFrame.minY + m.pos.y))
            }
        case 53, 51: closePanel()                            // Esc, or Delete (back)
        default:
            if event.modifierFlags.contains(.command) { return false }
            closePanel(animated: false)
            return false                                     // typing: search as usual
        }
        return true
    }

    /// An app dragged out of the open folder: it leaves the folder and joins the home screen
    /// just after it, under the pointer, still being dragged. A folder left with one app
    /// becomes that app.
    fileprivate func dragOutOfFolder(_ i: Int, at p: CGPoint) {
        guard let panel = openPanel, let fi = apps.firstIndex(where: { $0.path == panel.key }) else { return }
        let app = panel.nodes[i].app
        let removal = folders.remove(app.path, from: panel.key)
        let gone = panel.detach(i)
        _ = gone
        closePanel(animated: true)
        let page = nodes[fi].page
        var at = fi + 1
        switch removal {
        case .kept:
            if let f = folders.folder(key: panel.key) { folders.setAutoName(f.key, autoName(f.apps)) }
            if let e = currentFolderEntry(panel.key) { replaceEntry(at: fi, with: e) }
        case .removed:
            replaceEntry(at: fi, with: app)
            at = fi
        case .notFound: return
        }
        let n = at == fi ? nodes[fi] : insertEntry(app, at: at, page: page)
        // Under the pointer, in its page's coordinates.
        let pageY = (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height
        n.pos = CGPoint(x: p.x, y: p.y - pageY)
        n.vel = .zero
        n.container.position = n.pos
        dragging = at
        pressed = at
        pressStart = nil
        onFoldersChanged?(folders)
        wake()
    }

    // MARK: Renaming

    fileprivate func beginRename() {
        guard let panel = openPanel, nameField == nil else { return }
        let font = GridLayout.labelFontSize(diameter: panel.d) * 1.45
        let r = CGRect(x: panel.cardFrame.width * 0.25, y: panel.title.position.y - font * 0.85,
                       width: panel.cardFrame.width * 0.5, height: font * 1.7)
        let f = NSTextField(frame: fromScene(r))
        f.stringValue = panel.entry.name
        f.alignment = .center
        f.isBordered = false
        f.focusRingType = .none
        f.drawsBackground = true
        f.backgroundColor = NSColor(white: 1, alpha: 0.18)
        f.textColor = .white
        let base = NSFont.systemFont(ofSize: font * (isEditing ? editFit.k : 1), weight: .medium)
        f.font = NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: base.pointSize) ?? base
        f.wantsLayer = true
        f.layer?.cornerRadius = 8
        f.target = self
        f.action = #selector(renameCommitted(_:))
        f.delegate = renameDelegate
        renameDelegate.onCancel = { [weak self] in self?.endRename(commit: false) }
        addSubview(f)
        nameField = f
        panel.title.isHidden = true
        window?.makeFirstResponder(f)
        f.currentEditor()?.selectAll(nil)
    }

    @objc fileprivate func renameCommitted(_ sender: NSTextField) { endRename(commit: true) }

    fileprivate func endRename(commit: Bool) {
        guard let f = nameField else { return }
        nameField = nil
        let text = f.stringValue
        f.removeFromSuperview()
        window?.makeFirstResponder(self)
        guard let panel = openPanel else { return }
        panel.title.isHidden = false
        if commit { renameOpenFolder(text) }
    }

    /// Renames the open folder (blank: back to the automatic name).
    func renameOpenFolder(_ name: String) {
        guard let panel = openPanel, let f = folders.folder(key: panel.key) else { return }
        folders.rename(panel.key, to: name, auto: autoName(f.apps))
        guard let e = currentFolderEntry(panel.key) else { return }
        panel.update(entry: e)
        layoutPanel(panel)
        if let fi = apps.firstIndex(where: { $0.path == panel.key }) { replaceEntry(at: fi, with: e) }
        foldersChanged()
    }

    var isRenaming: Bool { nameField != nil }

    /// A scene rectangle in this view's coordinates (the scene is scaled in edit mode).
    fileprivate func fromScene(_ r: CGRect) -> CGRect {
        guard isEditing else { return r }
        let (k, dy) = editFit
        return CGRect(x: bounds.midX + (r.minX - bounds.midX) * k, y: bounds.midY + dy + (r.minY - bounds.midY) * k,
                      width: r.width * k, height: r.height * k)
    }

    // MARK: Animation helpers

    /// Critically damped spring (no bounce) with the given response, or a 0.15 s ease with Reduce Motion.
    static func spring(_ key: String, _ from: Any, _ to: Any, response: Double) -> CAAnimation {
        let sp = CASpringAnimation(keyPath: key)
        let w = 2 * Double.pi / response
        sp.mass = 1; sp.stiffness = w * w; sp.damping = 2 * w
        sp.duration = sp.settlingDuration
        sp.fromValue = from; sp.toValue = to
        sp.fillMode = .both
        return sp
    }

    static func fade(from: Float, to: Float, duration: Double = 0.15) -> CABasicAnimation {
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = from; a.toValue = to; a.duration = duration
        a.timingFunction = CAMediaTimingFunction(name: .easeOut)
        a.fillMode = .both
        return a
    }

    // MARK: Checks

    /// The home screen's zoom and opacity (model values; checks).
    var stripState: (scale: CGFloat, opacity: Float) { (strip.transform.m11, strip.opacity) }

    /// Makes a folder of the first two apps on the page showing (remote tests).
    func makeFolderOnPage() {
        let r = pages.range(snapper.target)
        guard r.count >= 2 else { return }
        let a = r.lowerBound, b = r.lowerBound + 1
        guard !nodes[a].app.isFolder, !nodes[b].app.isFolder else { return }
        makeFolder(dragged: b, onto: a)
    }

    var folderDebug: String {
        let open = openPanel.map { "\($0.entry.name)(\($0.nodes.count))" } ?? "-"
        return "folders=\(folders.folders.count) open=\(open)"
    }
}

/// Takes the blur off the home screen once it has faded out.
private final class StripBlurCleanup: NSObject, CAAnimationDelegate {
    weak var strip: CALayer?
    init(_ s: CALayer) { strip = s }
    func animationDidStop(_ anim: CAAnimation, finished: Bool) {
        if finished, let s = strip, (s.value(forKeyPath: "filters.blur.inputRadius") as? CGFloat ?? 0) == 0 { s.filters = nil }
    }
}

/// Esc in the rename field cancels.
final class RenameDelegate: NSObject, NSTextFieldDelegate {
    var onCancel: (() -> Void)?
    func control(_ control: NSControl, textView: NSTextView, doCommandBy sel: Selector) -> Bool {
        if sel == #selector(NSResponder.cancelOperation(_:)) { onCancel?(); return true }
        return false
    }
}

// MARK: - Test support

extension HomeView {
    /// Runs the frame update for `seconds` of clock time without a display link (headless check).
    func advance(_ seconds: Double, from start: Double, fps: Double = 120) -> Double {
        var t = start
        let dt = 1 / fps
        for _ in 0..<Int((seconds * fps).rounded()) { t += dt; tick(at: t, dt: dt) }
        return t
    }

    /// Index and centre (view coordinates, y-down) of the app with this name (or name prefix).
    func bubble(named name: String) -> (index: Int, center: CGPoint)? {
        let q = name.lowercased()
        guard let i = nodes.firstIndex(where: { $0.app.name.lowercased() == q })
                ?? nodes.firstIndex(where: { $0.app.name.lowercased().hasPrefix(q) }) else { return nil }
        let n = nodes[i]
        let pageY = (CGFloat(n.page) - CGFloat(snapper.offset)) * bounds.height
        return (i, CGPoint(x: n.pos.x, y: n.pos.y + pageY))
    }

    /// Measurements of the balls on screen, for the headless check.
    struct PhysicsSample {
        var maxGapRatio: CGFloat = 0        // largest row gap vs. resting gap
        var minGapRatio: CGFloat = .greatestFiniteMagnitude
        var worstOverlap: CGFloat = 0       // pt two balls overlap (0 = none)
        var maxOffset: CGFloat = 0          // farthest a ball is from its slot, pt
        var maxTilt: CGFloat = 0            // degrees
        var tiltSpread: CGFloat = 0         // how out of step the balls swing, degrees
        var deformed = false
        var moving = false
    }

    /// Measures the idle bob on screen: samples where each ball on the current page is actually
    /// drawn (Core Animation's presentation layer) at 30 Hz, and renders this view's own layers
    /// with those positions to PNGs in `dir` (no screen capture). Calls `done` with a summary.
    func probeIdle(seconds: Double, dir: URL?, done: @escaping (String) -> Void) {
        let on = Array(nodes[pages.range(snapper.target)])
        if let dir { try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true) }
        var tracks = [[CGFloat]](repeating: [], count: on.count)
        var xs = [[CGFloat]](repeating: [], count: on.count)
        let t0 = CACurrentMediaTime()
        var f = 0
        var pageMoved = false
        if let dir, let old = try? FileManager.default.contentsOfDirectory(atPath: dir.path) {
            for name in old where name.hasSuffix(".png") { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
        }
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { [weak self] t in
            guard let self else { t.invalidate(); return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            var saved: [CGPoint] = []
            for (i, n) in on.enumerated() {
                saved.append(n.container.position)
                let p = n.container.presentation()?.position ?? n.container.position
                tracks[i].append(p.y - n.container.position.y); xs[i].append(p.x - n.container.position.x)
                n.container.position = p
            }
            CATransaction.commit()
            if abs(self.snapper.offset - Double(self.snapper.target)) > 0.001 { pageMoved = true }
            if let dir, let cg = CGContext(data: nil, width: Int(self.bounds.width), height: Int(self.bounds.height), bitsPerComponent: 8,
                                           bytesPerRow: 0, space: CGColorSpace.sRGBSpace,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                cg.translateBy(x: 0, y: self.bounds.height); cg.scaleBy(x: 1, y: -1)
                self.layer?.render(in: cg)
                if let img = cg.makeImage() {
                    try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                        .write(to: dir.appendingPathComponent(String(format: "%03d.png", f)))
                }
            }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            for (i, n) in on.enumerated() { n.container.position = saved[i] }
            CATransaction.commit()
            f += 1
            if CACurrentMediaTime() - t0 >= seconds {
                t.invalidate()
                let k = 117 / self.diameter          // in 1080p pixels, like the reference
                let pp = tracks.map { (($0.max() ?? 0) - ($0.min() ?? 0)) * k }
                let px = xs.map { (($0.max() ?? 0) - ($0.min() ?? 0)) * k }
                if let dir {
                    let centers = on.map { [Double(self.centers[$0.slot].x), Double(self.centers[$0.slot].y)] }
                    let json = ["diameter": [Double(self.diameter)], "fps": [30.0]].merging(["n": [Double(on.count)]]) { a, _ in a }
                    let obj: [String: Any] = ["centers": centers, "meta": json, "tracks": tracks.map { $0.map(Double.init) }]
                    if let d = try? JSONSerialization.data(withJSONObject: obj) { try? d.write(to: dir.appendingPathComponent("probe.json")) }
                }
                done(String(format: "%d frames, %d balls; vertical peak-to-peak %.1f–%.1f px, horizontal ≤ %.1f px (at 1080p)%@",
                            f, on.count, pp.min() ?? 0, pp.max() ?? 0, px.max() ?? 0, pageMoved ? "; page moved during the probe" : ""))
            }
        }
        RunLoop.main.add(timer, forMode: .common)
    }

    func physicsSample() -> PhysicsSample {
        var m = PhysicsSample()
        let page = snapper.target
        let r = pages.range(page)
        let rowOf = layoutSpec.rowOfSlot
        var rowY = [Int: [CGFloat]]()
        var tilts: [CGFloat] = []
        let on = Array(nodes[r])
        for n in on {
            rowY[rowOf[n.slot], default: []].append(n.pos.y)
            let t = n.body.transform
            // A pure rotation keeps each axis unit length: any squash would change that.
            let sx = (t.m11 * t.m11 + t.m12 * t.m12 + t.m13 * t.m13).squareRoot()
            let sy = (t.m21 * t.m21 + t.m22 * t.m22 + t.m23 * t.m23).squareRoot()
            if abs(sx - 1) > 0.001 || abs(sy - 1) > 0.001 { m.deformed = true }
            m.maxOffset = max(m.maxOffset, hypot(n.pos.x - centers[n.slot].x, n.pos.y - centers[n.slot].y))
            let deg = hypot(n.tiltX, n.tiltY) * 180 / .pi
            m.maxTilt = max(m.maxTilt, deg)
            tilts.append(n.tiltX * 180 / .pi)
            if !n.isSettled { m.moving = true }
        }
        m.tiltSpread = (tilts.max() ?? 0) - (tilts.min() ?? 0)
        let rest = layoutSpec.pitchY * diameter
        for r in 1..<layoutSpec.rows.count {
            guard let a = rowY[r - 1], let b = rowY[r], !a.isEmpty, !b.isEmpty else { continue }
            let g = (b.reduce(0, +) / CGFloat(b.count) - a.reduce(0, +) / CGFloat(a.count)) / rest
            m.maxGapRatio = max(m.maxGapRatio, g); m.minGapRatio = min(m.minGapRatio, g)
        }
        // The dragged ball may pass over others (as in the reference); the rest must not overlap.
        let held = dragging.map { nodes[$0] }
        for i in 0..<on.count { for j in (i + 1)..<on.count where on[i] !== held && on[j] !== held {
            let dd = hypot(on[i].pos.x - on[j].pos.x, on[i].pos.y - on[j].pos.y)
            m.worstOverlap = max(m.worstOverlap, diameter - dd)
        } }
        return m
    }

    /// Every Core Animation animation in the view, with all its parameters, keyed by layer path
    /// and key. The headless check saves this at each step, so a change to any motion (bob,
    /// wobble, launch, edit zoom) shows up when two builds are compared.
    func motionSpec() -> [String: [String: String]] {
        var out: [String: [String: String]] = [:]
        let now = CACurrentMediaTime()
        func v(_ x: Any?) -> String {
            switch x {
            case let n as NSNumber: return String(format: "%.5g", n.doubleValue)
            case let d as Double: return String(format: "%.5g", d)
            case let c as CGFloat: return String(format: "%.5g", Double(c))
            case let val as NSValue: return "\(val)"
            case let c as AnyObject where CFGetTypeID(c) == CGColor.typeID:
                return ((c as! CGColor).components ?? []).map { String(format: "%.4g", Double($0)) }.joined(separator: " ")
            case nil: return "nil"
            default: return "\(x!)"
            }
        }
        func walk(_ l: CALayer, _ path: String) {
            for key in l.animationKeys() ?? [] {
                guard let a = l.animation(forKey: key) else { continue }
                var d: [String: String] = ["class": "\(type(of: a))", "duration": v(a.duration), "repeat": v(a.repeatCount),
                                           "autoreverses": "\(a.autoreverses)", "fill": a.fillMode.rawValue,
                                           "removed": "\(a.isRemovedOnCompletion)",
                                           "begin": a.beginTime == 0 ? "0" : String(format: "%.3f", l.convertTime(a.beginTime, to: nil) - now)]
                if let f = a.timingFunction {
                    var c1: [Float] = [0, 0], c2: [Float] = [0, 0]
                    f.getControlPoint(at: 1, values: &c1); f.getControlPoint(at: 2, values: &c2)
                    d["timing"] = "\(c1) \(c2)"
                }
                if let b = a as? CABasicAnimation {
                    d["keyPath"] = b.keyPath ?? ""; d["from"] = v(b.fromValue); d["to"] = v(b.toValue); d["additive"] = "\(b.isAdditive)"
                }
                if let sp = a as? CASpringAnimation {
                    d["mass"] = v(sp.mass); d["stiffness"] = v(sp.stiffness); d["damping"] = v(sp.damping); d["v0"] = v(sp.initialVelocity)
                }
                if let t = a as? CATransition { d["type"] = t.type.rawValue }
                out["\(path)#\(key)"] = d
            }
            for (i, s) in (l.sublayers ?? []).enumerated() { walk(s, "\(path)/\(i)") }
        }
        if let root = layer { walk(root, "") }
        return out
    }

    /// Every ball shows its icon art (rendered and handed to its layer).
    var allArtReady: Bool { nodes.allSatisfy { $0.art.contents != nil } }

    /// Centre of a slot on the page that is showing, in view coordinates.
    func slotCenter(_ slot: Int) -> CGPoint? { slot < centers.count ? centers[slot] : nil }

    func pageOf(index i: Int) -> Int { nodes[i].page }

    /// Names of the apps shown as search results, best first (empty when not searching).
    var searchResultNames: [String] { isSearching ? nodes.prefix(pages.count).map(\.app.name) : [] }
    var focusedName: String? { keyboardFocus.map { nodes[$0].app.name } }
    /// Apps currently faded out by a search.
    var hiddenBySearch: Int { isSearching ? nodes.dropFirst(pages.count).filter { $0.container.opacity == 0 }.count : 0 }
    var dotsHidden: Bool { dotsLayer.opacity == 0 }
    var wallpaperShownKey: String { slotA.key }
    func wallpaperKey(forPage p: Int) -> String { slotKey(page: p) }
    var appOrder: [String] { (isSearching ? [] : nodes).map(\.app.path) }

    var debugState: String {
        String(format: "page %d/%d offset %.3f d=%.0f perPage=%d hovered=%@ focus=%@ dragging=%@ reduceMotion=%@ art=%d/%d first=%@",
               snapper.target + 1, pageCount, snapper.offset, diameter, layoutSpec.perPage,
               hovered.map { nodes[$0].app.name } ?? "-", keyboardFocus.map { nodes[$0].app.name } ?? "-",
               dragging.map { nodes[$0].app.name } ?? "-",
               reduceMotion ? "on" : "off", art.cachedCount, nodes.count,
               nodes.prefix(3).map(\.app.name).joined(separator: ","))
    }
}

// MARK: - Typing (with input methods)

/// The launcher takes typing for its search. Input methods (pinyin, kana…) work: what is being
/// composed is not shown (only the input method's own candidate window), and committed text is
/// added to the search.
extension HomeView: NSTextInputClient {
    func insertText(_ string: Any, replacementRange: NSRange) {
        markedText = ""
        typeText((string as? NSAttributedString)?.string ?? (string as? String) ?? "")
    }
    override func doCommand(by selector: Selector) {}
    func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        markedText = (string as? NSAttributedString)?.string ?? (string as? String) ?? ""
    }
    func unmarkText() { markedText = "" }
    func selectedRange() -> NSRange { NSRange(location: searchText.utf16.count, length: 0) }
    func markedRange() -> NSRange {
        markedText.isEmpty ? NSRange(location: NSNotFound, length: 0) : NSRange(location: searchText.utf16.count, length: markedText.utf16.count)
    }
    func hasMarkedText() -> Bool { !markedText.isEmpty }
    func attributedSubstring(forProposedRange range: NSRange, actualRange: NSRangePointer?) -> NSAttributedString? { nil }
    func validAttributesForMarkedText() -> [NSAttributedString.Key] { [] }
    /// Where the input method puts its candidates: top middle of the screen, below any camera
    /// housing.
    func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        guard let w = window else { return .zero }
        return NSRect(x: w.frame.midX - 120, y: w.frame.maxY - topInset - 64, width: 240, height: 24)
    }
    func characterIndex(for point: NSPoint) -> Int { NSNotFound }
}
