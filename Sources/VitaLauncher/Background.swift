import AppKit
import QuartzCore
import VitaCore

/// One wallpaper on screen: a Metal layer for the drawn wallpapers, or an image layer for the
/// sky and for photos. Two of these (the page showing and the next one) let pages with
/// different wallpapers cross-fade as they scroll.
final class BackgroundSlot {
    let root = CALayer()
    private let image = CALayer()
    private let drift = CALayer()
    private var renderer: WaveRenderer?
    private(set) var key = ""
    private(set) var wallpaper: Wallpaper?
    private var lastParams: WaveRenderer.Params?
    /// The next frame must be drawn at once, in step with the layer changes made with it: the
    /// wallpaper changed, or the slot was hidden and its picture is old.
    private(set) var needsFirstFrame = true
    var isShader: Bool { if case .shader = wallpaper?.kind { return true }; return false }
    var isAnimated: Bool { isShader && (wallpaper?.animated ?? false) }

    init() {
        for l in [root, image, drift] { l.actions = HomeView.noActions }
        image.contentsGravity = .resizeAspectFill
        drift.contentsGravity = .resize
        drift.opacity = 0.9
        root.masksToBounds = true
        root.addSublayer(image)
        root.addSublayer(drift)
    }

    /// Shows wallpaper `w`. `key` names exactly what is shown, so nothing reloads every frame.
    func show(_ w: Wallpaper, key: String, image img: CGImage?, sky: CGImage?, driftImage: CGImage?, scale: CGFloat, size: CGSize) {
        guard key != self.key else { return }
        self.key = key
        wallpaper = w
        lastParams = nil
        needsFirstFrame = true
        if case .shader = w.kind {
            if renderer == nil, let r = WaveRenderer() {
                renderer = r
                root.insertSublayer(r.layer, at: 0)
            }
            renderer?.layer.isHidden = false
            renderer?.layer.contentsScale = w.animated ? 1 : scale       // still ones at full resolution
            renderer?.layer.frame = CGRect(origin: .zero, size: size)
            image.isHidden = true
            drift.isHidden = true
        } else {
            renderer?.layer.isHidden = true
            image.isHidden = false
            image.contents = w.kind == .vitaSky ? sky : img
            drift.isHidden = w.kind != .vitaSky
            drift.contents = driftImage
        }
    }

    /// Forgets what is shown, so the next `show` reloads and redraws.
    func invalidate() { key = ""; lastParams = nil; needsFirstFrame = true }
    /// Redraw on the next `draw` (it was skipped while hidden), at once: the picture is old.
    func markDirty() { lastParams = nil; needsFirstFrame = true }
    /// Headless: a frame drawn last frame reaches the layer.
    func presentQueued() { renderer?.presentQueued() }

    /// What the slot shows now, for the headless composite: the shader frame on the layer (nil:
    /// nothing drawn yet, so the slot is see-through), or the picture.
    var shownContent: (shader: (time: Double, params: WaveRenderer.Params)?, image: CGImage?) {
        if isShader { return (renderer?.shown, nil) }
        return (nil, image.contents.map { $0 as! CGImage })
    }

    func layout(size: CGSize) {
        root.frame = CGRect(origin: .zero, size: size)
        renderer?.layer.frame = root.bounds
        image.bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height * 1.8)
        drift.bounds = CGRect(x: 0, y: 0, width: size.width * 1.4, height: size.height)
        drift.position = CGPoint(x: size.width / 2, y: size.height / 2)
        image.position = CGPoint(x: size.width / 2, y: size.height / 2)
        lastParams = nil
        needsFirstFrame = true
    }

    /// Places the picture for a page `delta` pages away from the one centred (0 = centred).
    func place(delta: CGFloat, size: CGSize, parallax: Bool, skyY: CGFloat) {
        let k: CGFloat = parallax ? 0.35 : 0                  // slides at 35% of the page speed
        let y = size.height / 2 + delta * size.height * k
        if wallpaper?.kind == .vitaSky {
            image.bounds.size.height = size.height * 1.3
            image.position = CGPoint(x: size.width / 2, y: y + skyY)
            drift.position.y = y + skyY * 1.3
        } else {
            image.bounds.size.height = size.height * 1.8
            image.position = CGPoint(x: size.width / 2, y: y)
        }
    }

    /// Draws a shader wallpaper if anything changed (or always, for a moving one).
    func draw(time: Double, params: WaveRenderer.Params, force: Bool) {
        guard isShader, let renderer else { return }
        if needsFirstFrame {
            needsFirstFrame = false
            lastParams = params
            renderer.drawNow(time: time, params)
            return
        }
        if !force && params == lastParams { return }
        lastParams = params
        renderer.draw(time: time, params)
    }

    func setDriftAnimation(_ on: Bool, width: CGFloat) {
        drift.removeAllAnimations()
        guard on, width > 0 else { return }
        let a = CABasicAnimation(keyPath: "position.x")
        a.fromValue = width / 2 - width * 0.18
        a.toValue = width / 2 + width * 0.18
        a.duration = 26
        a.autoreverses = true
        a.repeatCount = .infinity
        a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        drift.add(a, forKey: "drift")
    }
}

/// The images of a "Your Own" folder, decoded only when a page near the one showing needs them
/// (the page, its neighbours), on a background queue, and dropped when they are far away. A
/// folder of 100 big photos costs a few screens of memory, not gigabytes.
final class FolderImages {
    let urls: [URL]
    let count: Int
    private var cache: [Int: CGImage] = [:]
    private var wanted: Set<Int> = []
    private var loading: Set<Int> = []
    private let fixed: Bool
    private let maxPixels: Int
    /// Called on the main thread when an image the launcher wants has been decoded.
    var onLoad: (() -> Void)?

    init(urls: [URL], maxPixels: Int = LauncherSettings.screenMaxPixels) {
        self.urls = urls
        count = urls.count
        fixed = false
        self.maxPixels = maxPixels
    }

    /// Images already in memory (the headless check).
    init(images: [CGImage]) {
        urls = []
        count = images.count
        cache = Dictionary(uniqueKeysWithValues: images.enumerated().map { ($0, $1) })
        fixed = true
        maxPixels = 0
    }

    func image(_ i: Int) -> CGImage? { cache[i] }

    /// Keeps the images at these indices (decoding the missing ones) and drops the rest.
    func want(_ indices: Set<Int>) {
        guard !fixed, indices != wanted else { return }
        wanted = indices
        cache = cache.filter { indices.contains($0.key) }
        for i in indices where cache[i] == nil && !loading.contains(i) && i >= 0 && i < count {
            loading.insert(i)
            let url = urls[i], px = maxPixels
            DispatchQueue.global(qos: .userInitiated).async { [weak self] in
                let img = LauncherSettings.decode(url, maxPixels: px)
                DispatchQueue.main.async {
                    guard let self else { return }
                    self.loading.remove(i)
                    guard let img, self.wanted.contains(i) else { return }
                    self.cache[i] = img
                    self.onLoad?()
                }
            }
        }
    }
}
