import AppKit
import SwiftUI
import ImageIO
import ServiceManagement
import VitaCore

/// Where everything is saved (UserDefaults, domain com.eq.vitalauncher). The names are kept
/// from earlier versions so nothing saved is lost.
enum Key {
    static let wallpaper = "wallpaper", colorFollowsPage = "colorFollowsPage", parallax = "wallpaperParallax"
    static let folder = "wallpaperFolder", density = "density", order = "order"
    static let pageSizes = "pageSizes", pageWallpapers = "pageWallpapers", launchCounts = "launchCounts"
    static let folders = "folders"
}

/// Everything the Settings window changes. Saved in UserDefaults; every change applies at once.
final class LauncherSettings: ObservableObject {
    private let defaults = UserDefaults.standard

    @Published var wallpaperID: String { didSet { defaults.set(wallpaperID, forKey: Key.wallpaper); onChange?() } }
    @Published var colorFollowsPage: Bool { didSet { defaults.set(colorFollowsPage, forKey: Key.colorFollowsPage); onChange?() } }
    @Published var parallax: Bool { didSet { defaults.set(parallax, forKey: Key.parallax); onChange?() } }
    /// A folder of images (one a page) or a single image file.
    @Published var customPath: String? {
        didSet { defaults.set(customPath, forKey: Key.folder); loadCustomImages() }
    }
    /// The image files of the chosen folder (or the one image). They are decoded only when a page
    /// shows them (see `FolderImages`); a folder of big photos would otherwise take gigabytes.
    @Published private(set) var customURLs: [URL] = []
    /// The first image, small, for the picker tile and the Settings preview.
    @Published private(set) var customPreview: CGImage?
    @Published var openAtLogin: Bool = SMAppService.mainApp.status == .enabled

    var onChange: (() -> Void)?
    var onCustomImages: (([URL]) -> Void)?

    var wallpaper: Wallpaper { .named(wallpaperID) }

    init() {
        let d = UserDefaults.standard
        var id = d.string(forKey: Key.wallpaper) ?? Wallpaper.defaultID
        // Names used before the Settings window existed.
        if id == "vita" { id = "vitaSky" } else if id == "folder" { id = "custom" }
        wallpaperID = Wallpaper.all.contains { $0.id == id } ? id : Wallpaper.defaultID
        colorFollowsPage = d.object(forKey: Key.colorFollowsPage) as? Bool ?? true
        parallax = d.object(forKey: Key.parallax) as? Bool ?? true
        customPath = d.string(forKey: Key.folder)
        loadCustomImages()
    }

    func setOpenAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            NSLog("login item: \(error.localizedDescription)")
        }
        openAtLogin = SMAppService.mainApp.status == .enabled
    }

    /// Lists the folder's images (or the one image) off the main thread, with a small preview.
    func loadCustomImages() {
        guard let path = customPath else { customURLs = []; customPreview = nil; onCustomImages?([]); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let urls = Self.imageURLs(at: path)
            let preview = urls.lazy.compactMap { Self.decode($0, maxPixels: 640) }.first
            DispatchQueue.main.async {
                guard let self, self.customPath == path else { return }
                self.customURLs = urls
                self.customPreview = preview
                self.onCustomImages?(urls)
            }
        }
    }

    /// The largest screen's long side in pixels, with a little room for the parallax.
    static var screenMaxPixels: Int {
        Int((NSScreen.screens.map { max($0.frame.width, $0.frame.height) * $0.backingScaleFactor }.max() ?? 3000) * 1.2)
    }

    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "heif", "tif", "tiff", "bmp", "gif", "webp"]

    /// The image files at `path`: a folder's images sorted by name (at most 100), or the one file.
    static func imageURLs(at path: String) -> [URL] {
        let url = URL(fileURLWithPath: path)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &isDir) else { return [] }
        guard isDir.boolValue else { return [url] }
        return Array(((try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)) ?? [])
            .filter { imageExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            .prefix(100))
    }

    /// Decodes one image, scaled down so its long side is at most `maxPixels` (a 100-megapixel
    /// photo never decodes at full size).
    static func decode(_ url: URL, maxPixels: Int) -> CGImage? {
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceCreateThumbnailWithTransform: true,
                                     kCGImageSourceShouldCacheImmediately: true,
                                     kCGImageSourceThumbnailMaxPixelSize: maxPixels]
        guard let src = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary)
    }
}

/// Small pictures of each wallpaper for the picker, drawn once.
final class WallpaperThumbnails {
    static let shared = WallpaperThumbnails()
    private var cache: [String: CGImage] = [:]
    private lazy var renderer = WaveRenderer()

    func image(_ w: Wallpaper, custom: CGImage?, size: CGSize = CGSize(width: 320, height: 200)) -> CGImage? {
        if w.kind == .custom { return custom }
        let key = w.monthly ? "\(w.id)-\(Calendar.current.component(.month, from: Date()))" : w.id
        if let c = cache[key] { return c }
        var img: CGImage?
        switch w.kind {
        case .shader(let style):
            img = renderer?.image(width: Int(size.width), height: Int(size.height), time: 20,
                                  .init(style: style, color: w.previewColor(page: 1, colorFollowsPage: true), scroll: 0))
        case .vitaSky:
            img = SkyArt.sky(width: size.width, height: size.height * 1.3)
        case .custom:
            break
        }
        cache[key] = img
        return img
    }
}

/// A live, animated preview of a shader wallpaper (30 frames a second, only while on screen).
final class WallpaperPreviewView: NSView {
    private let renderer = WaveRenderer()
    private var link: CADisplayLink?
    private let start = CACurrentMediaTime()
    private let still = CALayer()
    var wallpaper: Wallpaper = .named("wave") { didSet { update() } }
    var page = 1 { didSet { update() } }
    var colorFollowsPage = true { didSet { update() } }
    var custom: CGImage? { didSet { update() } }
    var reduceMotion = false

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        layer?.backgroundColor = .black
        if let r = renderer { layer?.addSublayer(r.layer); r.layer.contentsScale = 2 }
        still.contentsGravity = .resizeAspectFill
        still.actions = HomeView.noActions
        layer?.addSublayer(still)
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        renderer?.layer.frame = bounds
        still.frame = bounds
        CATransaction.commit()
        draw()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        if let window {
            // The Settings window is kept when closed: stop drawing while it isn't visible.
            NotificationCenter.default.addObserver(self, selector: #selector(occlusionChanged),
                                                   name: NSWindow.didChangeOcclusionStateNotification, object: window)
        }
        update()
    }

    @objc private func occlusionChanged() { update() }

    private var isVisibleOnScreen: Bool { window.map { $0.isVisible && $0.occlusionState.contains(.visible) } ?? false }

    private func update() {
        var isShader = false
        if case .shader = wallpaper.kind { isShader = true }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        renderer?.layer.isHidden = !isShader
        still.isHidden = isShader
        switch wallpaper.kind {
        case .vitaSky: still.contents = WallpaperThumbnails.shared.image(wallpaper, custom: nil, size: CGSize(width: 640, height: 400))
        case .custom: still.contents = custom
        case .shader: break
        }
        CATransaction.commit()
        let run = isVisibleOnScreen && isShader && wallpaper.animated && !reduceMotion
        if run, link == nil {
            let l = displayLink(target: self, selector: #selector(tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 30, preferred: 30)
            l.add(to: .main, forMode: .common)
            link = l
        }
        link?.isPaused = !run
        draw()
    }

    @objc private func tick() { draw() }

    private func draw() {
        guard case .shader(let style) = wallpaper.kind, let renderer, window != nil else { return }
        let color = wallpaper.previewColor(page: page, colorFollowsPage: colorFollowsPage)
        renderer.draw(time: reduceMotion ? 20 : CACurrentMediaTime() - start + 20, .init(style: style, color: color, scroll: 0))
    }

    func stop() { link?.isPaused = true }
}

struct WallpaperPreview: NSViewRepresentable {
    var wallpaper: Wallpaper
    var page: Int
    var colorFollowsPage: Bool
    var custom: CGImage?
    var reduceMotion: Bool

    func makeNSView(context: Context) -> WallpaperPreviewView { WallpaperPreviewView(frame: .zero) }
    func updateNSView(_ v: WallpaperPreviewView, context: Context) {
        v.reduceMotion = reduceMotion
        v.custom = custom
        v.colorFollowsPage = colorFollowsPage
        v.page = page
        v.wallpaper = wallpaper
    }
    static func dismantleNSView(_ v: WallpaperPreviewView, coordinator: ()) { v.stop() }
}

struct SettingsView: View {
    @ObservedObject var settings: LauncherSettings
    @ObservedObject var integration: LauncherIntegration
    var openSetup: (Bool) -> Void
    var reduceMotion: Bool
    var chooseFolder: () -> Void
    var chooseImage: () -> Void
    @State private var previewPage = 0

    private let columns = [GridItem(.adaptive(minimum: 132, maximum: 160), spacing: 12)]

    var body: some View {
        Form {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    WallpaperPreview(wallpaper: settings.wallpaper, page: previewPage,
                                     colorFollowsPage: settings.colorFollowsPage,
                                     custom: settings.customPreview, reduceMotion: reduceMotion)
                        .frame(height: 210)
                        .overlay(alignment: .bottomLeading) {
                            if settings.wallpaper.followsPage && settings.colorFollowsPage {
                                HStack(spacing: 6) {
                                    ForEach(0..<6, id: \.self) { p in
                                        Circle()
                                            .fill(Color(nsColor: color(WavePalette.tone(page: p))))
                                            .frame(width: 14, height: 14)
                                            .overlay(Circle().stroke(.white, lineWidth: previewPage == p ? 2 : 0))
                                            .onTapGesture { previewPage = p }
                                    }
                                    Text("Page colours").font(.caption).foregroundStyle(.white.opacity(0.9))
                                }
                                .padding(8)
                                .background(.black.opacity(0.25), in: Capsule())
                                .padding(10)
                            }
                        }
                    ForEach(Wallpaper.Group.allCases, id: \.self) { g in
                        Text("\(g.rawValue)  ·  \(g.zh)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            .padding(.top, 4)
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(Wallpaper.all.filter { $0.group == g }) { w in
                                WallpaperTile(wallpaper: w, selected: settings.wallpaperID == w.id,
                                              custom: settings.customPreview)
                                    .onTapGesture {
                                        if w.kind == .custom && settings.customURLs.isEmpty { chooseFolder() }
                                        else { settings.wallpaperID = w.id }
                                    }
                            }
                        }
                    }
                    Text("This is the wallpaper for every page. To give one page its own wallpaper, long-press an icon in the launcher to enter edit mode, then click the wave button at the bottom right of the page.")
                        .font(.caption).foregroundStyle(.secondary)
                    .padding(.vertical, 4)
                }
            } header: {
                Text("Wallpaper")
            }

            Section {
                Toggle("Colour follows page", isOn: $settings.colorFollowsPage)
                Text("Each page has its own colour, and it blends as you swipe. Applies to Wave, Soft Light, Liquid Gradient and Facets.")
                    .font(.caption).foregroundStyle(.secondary)
                Toggle("Wallpaper moves with pages", isOn: $settings.parallax)
                Text("The wallpaper slides a little, slower than the icons.")
                    .font(.caption).foregroundStyle(.secondary)
            }

            Section {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(settings.customPath.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "None chosen")
                            .lineLimit(1).truncationMode(.middle)
                        Text(settings.customURLs.isEmpty ? "Page 1 uses the first image, page 2 the second, and so on."
                             : "\(settings.customURLs.count) image\(settings.customURLs.count == 1 ? "" : "s") · page N shows image N")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("Choose Folder…", action: chooseFolder)
                    Button("Choose Image…", action: chooseImage)
                    if settings.customPath != nil {
                        Button("Clear") {
                            settings.customPath = nil
                            if settings.wallpaperID == "custom" { settings.wallpaperID = Wallpaper.defaultID }
                        }
                    }
                }
            } header: {
                Text("Your Own Wallpapers")
            }

            IntegrationSettingsView(it: integration, openSetup: openSetup)

            Section {
                Toggle("Open at Login", isOn: Binding(get: { settings.openAtLogin }, set: { settings.setOpenAtLogin($0) }))
                LabeledContent("Show launcher") {
                    Text("⌃⌥V").font(.body.monospaced())
                }
            } header: {
                Text("General")
            }
        }
        .formStyle(.grouped)
        .onAppear { integration.watch(true) }
        .onDisappear { integration.watch(false) }
        .frame(width: 640)
        .frame(minHeight: 560, idealHeight: 760)
    }

    private func color(_ c: WavePalette.RGB) -> NSColor {
        NSColor(srgbRed: c.r, green: c.g, blue: c.b, alpha: 1)
    }
}

struct WallpaperTile: View {
    let wallpaper: Wallpaper
    let selected: Bool
    let custom: CGImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                if let img = WallpaperThumbnails.shared.image(wallpaper, custom: custom) {
                    Image(decorative: img, scale: 2).resizable().aspectRatio(contentMode: .fill)
                } else {
                    Rectangle().fill(Color.secondary.opacity(0.15))
                    Image(systemName: "photo.badge.plus").font(.title2).foregroundStyle(.secondary)
                }
                if wallpaper.animated {
                    Image(systemName: "sparkles")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(.black.opacity(0.3), in: Circle())
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                        .padding(5)
                }
            }
            .frame(height: 84)
            .clipShape(RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : Color.primary.opacity(0.12),
                                                              lineWidth: selected ? 3 : 1))
            Text(wallpaper.name).font(.caption).lineLimit(1)
        }
        .contentShape(Rectangle())
    }
}

/// The Settings window.
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    private let settings: LauncherSettings

    init(settings: LauncherSettings, integration: LauncherIntegration, openSetup: @escaping (Bool) -> Void, reduceMotion: Bool) {
        self.settings = settings
        let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 640, height: 760),
                         styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                         backing: .buffered, defer: false)
        w.title = "Vita Launcher Settings"
        w.isReleasedWhenClosed = false
        w.setFrameAutosaveName("VitaLauncherSettings")
        super.init(window: w)
        w.delegate = self
        let view = SettingsView(settings: settings, integration: integration, openSetup: openSetup, reduceMotion: reduceMotion,
                                chooseFolder: { [weak self] in self?.choose(folder: true) },
                                chooseImage: { [weak self] in self?.choose(folder: false) })
        w.contentViewController = NSHostingController(rootView: view)
        w.setContentSize(NSSize(width: 640, height: 760))
        w.center()
    }
    required init?(coder: NSCoder) { fatalError() }

    private func choose(folder: Bool) {
        guard let window else { return }
        let p = NSOpenPanel()
        p.canChooseDirectories = folder
        p.canChooseFiles = !folder
        p.allowsMultipleSelection = false
        if !folder { p.allowedContentTypes = [.image] }
        p.prompt = folder ? "Use Folder" : "Use Image"
        p.message = folder ? "Choose a folder of wallpaper images. Page 1 uses the first image (by name), page 2 the second, and so on."
                           : "Choose a wallpaper image."
        if let path = settings.customPath { p.directoryURL = URL(fileURLWithPath: path) }
        p.beginSheetModal(for: window) { [weak self] r in
            guard r == .OK, let url = p.url, let self else { return }
            self.settings.customPath = url.path
            self.settings.wallpaperID = "custom"
        }
    }
}
