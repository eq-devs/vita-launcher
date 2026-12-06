import AppKit
import QuartzCore
import Carbon.HIToolbox
import VitaCore
import ServiceManagement

/// The app: the launcher panel, the menu-bar item, the hotkey, the app catalogue, showing and
/// hiding, opening apps, and the settings. Remote commands live in RemoteControl.swift.
final class AppDelegate: NSObject, NSApplicationDelegate {
    var panel: LauncherPanel!
    var home: HomeView!
    private var statusItem: NSStatusItem!
    private var hotKey: HotKey?
    var isShown = false
    var lastScan = Date.distantPast
    var benchRunning = false
    private let defaults = UserDefaults.standard
    let args = ProcessInfo.processInfo.arguments
    private lazy var remoteTest = args.contains("--remote-test") || ProcessInfo.processInfo.environment["VITA_REMOTE_TEST"] == "1"
    /// Measuring tools (frame meter, ⌘F) are there only when started with --meter or --remote-test.
    private lazy var developerMode = remoteTest || args.contains("--meter") || ProcessInfo.processInfo.environment["VITA_METER"] == "1"

    private var density: GridLayout.Density {
        get { GridLayout.Density(rawValue: defaults.string(forKey: Key.density) ?? "") ?? .classic }
        set { defaults.set(newValue.rawValue, forKey: Key.density); home.setDensity(newValue); rebuildMenu() }
    }

    func applicationDidFinishLaunching(_ note: Notification) {
        Self.trimLog()
        let t0 = CACurrentMediaTime()
        defer {
            log(String(format: "started: app code began %.0f ms after the process, setup took %.1f ms",
                       (Date().timeIntervalSince1970 - Self.processStartTime - (CACurrentMediaTime() - t0)) * 1000,
                       (CACurrentMediaTime() - t0) * 1000))
        }
        panel = LauncherPanel()
        home = HomeView(frame: panel.contentRect(forFrameRect: panel.frame))
        home.autoresizingMask = [.width, .height]
        rootView = LauncherRootView(home: home, settings: settings)
        rootView.autoresizingMask = [.width, .height]
        rootView.choosePhoto = { [weak self] done in self?.choosePagePhoto(done) }
        panel.contentView = rootView
        home.onPagesChanged = { [weak self] sizes, ids in
            guard let self else { return }
            self.defaults.set(sizes, forKey: Key.pageSizes)
            self.defaults.set(ids, forKey: Key.pageWallpapers)
            self.loadPagePhotos()
        }
        home.setDensity(density)
        settings.onChange = { [weak self] in self?.applySettings() }
        settings.onCustomImages = { [weak self] urls in
            self?.log("own wallpapers: \(urls.count) images")
            self?.home.setWallpaperFolder(FolderImages(urls: urls))
        }
        applySettings()
        NSApp.mainMenu = makeMainMenu()
        home.reduceMotion = Self.reduceMotion
        home.showMeter = args.contains("--meter") || ProcessInfo.processInfo.environment["VITA_METER"] == "1"
        home.allowsMeterKey = developerMode
        home.onLaunch = { [weak self] app in self?.launch(app) }
        home.launchCounts = UserDefaults.standard.dictionary(forKey: Key.launchCounts) as? [String: Int] ?? [:]
        home.onSearchTiming = { [weak self] matches, rankMs, frameMs in
            self?.log(String(format: "search: %d matches, ranked in %.3f ms, on screen %.1f ms after the key", matches, rankMs, frameMs))
        }
        home.onLaunchAnimationDone = { [weak self] in self?.hide(returnFocus: false) }
        home.onDismiss = { [weak self] in self?.hide(returnFocus: true) }
        home.onFolderTiming = { [weak self] ms in self?.log(String(format: "folder opened: %.1f ms on the main thread", ms)) }
        home.onFoldersChanged = { [weak self] f in
            self?.defaults.set(f.encoded(), forKey: Key.folders)
            self?.log("folders saved: \(f.folders.map { "\($0.name) (\($0.apps.count))" }.joined(separator: ", "))")
        }
        home.onReorder = { [weak self] apps in
            self?.defaults.set(apps.map(\.path), forKey: Key.order)
            self?.log("order saved: \(apps.prefix(5).map(\.name).joined(separator: ", "))…")
        }

        reloadCatalog()
        updateRunning()
        setUpIntegration()

        // ⌃⌥V opens and closes the launcher.
        hotKey = HotKey(keyCode: kVK_ANSI_V, modifiers: controlKey | optionKey) { [weak self] in self?.toggle() }
        log("hotkey ⌃⌥V registered: \(hotKey != nil)")

        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(systemSymbolName: "circle.hexagongrid.circle", accessibilityDescription: "Vita Launcher")
        rebuildMenu()

        let ws = NSWorkspace.shared.notificationCenter
        for n in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            ws.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.updateRunning() }
        }
        // Switching Space while open closes the launcher, as Launchpad does.
        ws.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isShown, !self.benchRunning, !self.home.isLaunching,
                  CACurrentMediaTime() - self.shownAt > 1.0 else { return }      // not the switch that showing caused
            self.hide(returnFocus: false)
        }
        ws.addObserver(forName: NSWorkspace.accessibilityDisplayOptionsDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.home.reduceMotion = Self.reduceMotion
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.isShown, !self.benchRunning, !self.home.isLaunching else { return }
            self.hide(returnFocus: false)
        }
        NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            // A resolution change, rotation or display unplugged while open: stay on the same
            // display if it is still there (don't jump to wherever the pointer is).
            guard let self, self.isShown else { return }
            let id = self.panel.screen?.displayID
            guard let s = NSScreen.screens.first(where: { $0.displayID == id && id != nil }) ?? LauncherPanel.activeScreen() else { return }
            if self.panel.frame != s.frame { self.panel.setFrame(s.frame, display: true) }
            self.fitSafeArea(s)
        }
        DistributedNotificationCenter.default().addObserver(forName: RemoteCommand.notification, object: nil, queue: .main) { [weak self] n in
            guard let raw = n.object as? String else { return }
            let parts = raw.split(separator: " ").map(String.init)
            guard let self, let first = parts.first, let cmd = RemoteCommand(rawValue: first) else { return }
            guard cmd.isOpenToAll || self.remoteTest else { self.log("ignored remote command \(first) (start with --remote-test)"); return }
            self.handle(cmd, Array(parts.dropFirst()))
        }

        // Opened from Finder, the Dock or Spotlight: show straight away. `--background` starts it
        // in the menu bar only (for logging in).
        let quiet = args.contains("--background") || args.contains("--bench") || launchedAsLoginItem
        if args.contains("--setup") || (!integration.setupDone && !quiet && !remoteTest) { openSetup(undo: false) }
        else if args.contains("--show") || !quiet { show() }
        if args.contains("--bench") { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.runBench() } }
    }

    private var launchedAsLoginItem = false
    private var firstFrameLogged = false
    private var shownAt = 0.0

    /// When this process started (wall clock, seconds since 1970), from the kernel.
    static let processStartTime: Double = {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.size
        var mib: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&mib, 4, &info, &size, nil, 0) == 0 else { return Date().timeIntervalSince1970 }
        let t = info.kp_proc.p_un.__p_starttime
        return Double(t.tv_sec) + Double(t.tv_usec) / 1e6
    }()

    func applicationWillFinishLaunching(_ note: Notification) {
        let e = NSAppleEventManager.shared().currentAppleEvent
        launchedAsLoginItem = e?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem
    }

    /// Opening the app again (double-click, Spotlight) while it runs shows the launcher.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        show()
        return false
    }

    static var reduceMotion: Bool {
        if let v = ProcessInfo.processInfo.environment["VITA_REDUCE_MOTION"] { return v == "1" }
        return NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    static let logURL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/VitaLauncher.log")

    /// Keeps the log under 1 MB: at launch, a bigger log keeps only its last 256 KB.
    private static func trimLog() {
        guard let size = (try? FileManager.default.attributesOfItem(atPath: logURL.path))?[.size] as? Int, size > 1 << 20,
              let h = try? FileHandle(forReadingFrom: logURL) else { return }
        try? h.seek(toOffset: UInt64(size - (1 << 18)))
        let tail = h.readDataToEndOfFile()
        try? h.close()
        try? tail.write(to: logURL)
    }

    func log(_ s: String) {
        let line = "[vita \(String(format: "%.3f", CACurrentMediaTime()))] \(s)"
        print(line)
        fflush(stdout)
        if let h = try? FileHandle(forWritingTo: Self.logURL) {
            h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.close()
        } else {
            try? (line + "\n").write(to: Self.logURL, atomically: false, encoding: .utf8)
        }
    }

    // MARK: Catalogue

    /// The installed apps. VITA_REPEAT=3 multiplies the catalogue, for testing with ~200 bubbles.
    private static func scanApps() -> [AppEntry] {
        var apps = AppCatalog.scan()
        if let r = Int(ProcessInfo.processInfo.environment["VITA_REPEAT"] ?? ""), r > 1 {
            let base = apps
            for k in 2...r {
                apps += base.map { AppEntry(url: $0.url, name: "\($0.name) \(k)", bundleID: "\($0.bundleID ?? $0.path)#\(k)") }
            }
        }
        return apps
    }

    private var scanning = false

    /// Rescans in the background (15–45 ms of disk reads that used to delay opening the
    /// launcher). A changed list is applied once the fly-in has finished.
    private func rescanInBackground() {
        guard !scanning else { return }
        scanning = true
        let started = CACurrentMediaTime()
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let apps = Self.scanApps()
            DispatchQueue.main.async {
                guard let self else { return }
                let wait = max(0, 0.75 - (CACurrentMediaTime() - started))
                func apply() {
                    // Not under a press or drag: try again shortly.
                    if self.home.isInteracting { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: apply); return }
                    self.scanning = false
                    self.applyCatalog(apps)
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + (self.isShown ? wait : 0), execute: apply)
            }
        }
    }

    private func reloadCatalog() { applyCatalog(Self.scanApps()) }

    private func applyCatalog(_ apps: [AppEntry]) {
        // Folders: uninstalled apps leave them (a folder of one stays, as on the Vita; an empty
        // one goes); new apps go at the end, as before.
        let saved = FolderSet.decode(defaults.data(forKey: Key.folders))
        let lib = FolderSet.library(installed: apps.map(\.path), savedOrder: defaults.stringArray(forKey: Key.order) ?? [], folders: saved)
        if lib.folders != saved { defaults.set(lib.folders.encoded(), forKey: Key.folders) }
        home.setLibrary(all: apps, top: lib.top, folders: lib.folders)
        if !pagesRestored {
            // Page sizes and per-page wallpapers from edit mode, once the apps are known.
            pagesRestored = true
            home.setPageSizes(defaults.array(forKey: Key.pageSizes) as? [Int])
            home.setPageWallpaperIDs(defaults.stringArray(forKey: Key.pageWallpapers) ?? [])
            loadPagePhotos()
        }
        lastScan = Date()
        log("catalogue: \(apps.count) apps, \(home.pageCount) pages")
    }

    private func updateRunning() {
        let paths = Set(NSWorkspace.shared.runningApplications.compactMap { $0.bundleURL?.path })
        home.setRunning(paths)
    }

    // MARK: Show and hide

    /// Keeps icons and edit controls clear of the camera housing on a MacBook display (the
    /// wallpaper still fills the whole screen). External displays have no unsafe band.
    func fitSafeArea(_ s: NSScreen) {
        home.topInset = s.safeAreaInsets.top
        rootView.needsLayout = true
    }

    func toggle() { isShown ? hide(returnFocus: true) : show() }

    func show() {
        guard !isShown else { return }
        if Date().timeIntervalSince(lastScan) > 20 { rescanInBackground() }
        updateRunning()
        if let s = LauncherPanel.activeScreen() { panel.setFrame(s.frame, display: false); fitSafeArea(s) }
        isShown = true
        let showStart = CACurrentMediaTime()
        shownAt = showStart
        home.onFirstFrame = { [weak self] target in
            guard let self else { return }
            var line = String(format: "first frame on screen %.1f ms after show()", (target - showStart) * 1000)
            if !self.firstFrameLogged {
                self.firstFrameLogged = true
                line += String(format: ", %.0f ms after the process started", (Date().timeIntervalSince1970 - Self.processStartTime + target - CACurrentMediaTime()) * 1000)
            }
            self.log(line)
        }
        panel.alphaValue = 0
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(home)
        home.start()            // after the panel is on screen, so the display link follows its display
        home.prepareForShow()
        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = Self.reduceMotion ? 0.12 : 0.16
            panel.animator().alphaValue = 1
        }
        log("shown on \(panel.screen?.localizedName ?? "?") \(Int(panel.frame.width))x\(Int(panel.frame.height)) level \(panel.level.rawValue) window \(panel.windowNumber)")
    }

    func hide(returnFocus: Bool) {
        guard isShown else { return }
        isShown = false
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.12
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            guard let self, !self.isShown else { return }
            self.panel.orderOut(nil)
            self.home.stop()
            if returnFocus { NSApp.hide(nil) }
        })
        log("hidden")
    }

    private var pendingLaunch: URL?
    private var activationObserver: NSObjectProtocol?

    private func launch(_ app: AppEntry) {
        home.launchCounts[app.path, default: 0] += 1
        UserDefaults.standard.set(home.launchCounts, forKey: Key.launchCounts)
        let cfg = NSWorkspace.OpenConfiguration()
        cfg.activates = true
        let want = app.url.standardizedFileURL
        pendingLaunch = want
        let callMs = (CACurrentMediaTime() - home.launchClickTime) * 1000
        NSWorkspace.shared.openApplication(at: app.url, configuration: cfg) { [weak self] running, error in
            DispatchQueue.main.async {
                if let error {
                    // Moved, deleted or damaged since the last scan: say so, and rescan next time.
                    self?.log("launch failed: \(error.localizedDescription)")
                    NSSound.beep()
                    self?.lastScan = .distantPast
                    self?.pendingLaunch = nil
                    self?.home.appActivated()
                }
                else { self?.log("launched pid \(running?.processIdentifier ?? -1)") }
            }
        }
        let returnMs = (CACurrentMediaTime() - home.launchClickTime) * 1000
        let alreadyRunning = NSWorkspace.shared.runningApplications.contains { $0.bundleURL?.standardizedFileURL == want }
        log(String(format: "launch %@: open call %.2f ms after the click (returned at %.2f ms)%@", app.name, callMs, returnMs, alreadyRunning ? ", already running" : ""))
        if activationObserver == nil {
            activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                guard let self, let want = self.pendingLaunch,
                      let a = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                      a.bundleURL?.standardizedFileURL == want else { return }
                self.pendingLaunch = nil
                self.log(String(format: "%@ in front %.0f ms after the click", a.localizedName ?? "app", (CACurrentMediaTime() - self.home.launchClickTime) * 1000))
                self.home.appActivated()
            }
        }
        if alreadyRunning { pendingLaunch = nil; home.appActivated() }
    }

    // MARK: Menu

    private func rebuildMenu() {
        let m = NSMenu()
        let open = NSMenuItem(title: "Show Launcher", action: #selector(menuShow), keyEquivalent: hotKey == nil ? "" : "v")
        open.keyEquivalentModifierMask = [.control, .option]
        m.addItem(open)
        if hotKey == nil {
            // Another app holds ⌃⌥V; the launcher still opens from here, the Dock or Spotlight.
            let note = NSMenuItem(title: "⌃⌥V is in use by another app", action: nil, keyEquivalent: "")
            note.isEnabled = false
            m.addItem(note)
        }
        m.addItem(.separator())
        let large = NSMenuItem(title: "Large Bubbles (4-5-4)", action: #selector(menuLarge), keyEquivalent: "")
        large.state = density == .large ? .on : .off
        m.addItem(large)
        m.addItem(NSMenuItem(title: "Reset App Order", action: #selector(menuResetOrder), keyEquivalent: ""))
        let login = NSMenuItem(title: "Open at Login", action: #selector(menuLogin), keyEquivalent: "")
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        m.addItem(login)
        let wall = NSMenuItem(title: "Wallpaper", action: nil, keyEquivalent: "")
        let wm = NSMenu()
        for w in Wallpaper.all {
            let i = NSMenuItem(title: w.kind == .custom ? "Your Own…" : w.name, action: #selector(menuWallpaper(_:)), keyEquivalent: "")
            i.representedObject = w.id
            i.target = self
            i.state = settings.wallpaperID == w.id ? .on : .off
            wm.addItem(i)
        }
        wall.submenu = wm
        m.addItem(wall)
        let prefs = NSMenuItem(title: "Settings…", action: #selector(menuSettings), keyEquivalent: ",")
        m.addItem(prefs)
        m.addItem(NSMenuItem(title: L("Use as the Mac's Launcher…", "设为 Mac 的默认启动器…"), action: #selector(menuSetup), keyEquivalent: ""))
        m.addItem(NSMenuItem(title: L("About Vita Launcher", "关于 Vita Launcher"), action: #selector(menuAbout), keyEquivalent: ""))
        if developerMode {      // the frame meter is a tool for measuring, not a setting
            let meter = NSMenuItem(title: "Show Frame Meter", action: #selector(menuMeter), keyEquivalent: "")
            meter.state = home.showMeter ? .on : .off
            m.addItem(meter)
        }
        m.addItem(.separator())
        m.addItem(NSMenuItem(title: "Quit Vita Launcher", action: #selector(menuQuit), keyEquivalent: "q"))
        for i in m.items { i.target = self }
        statusItem?.menu = m
    }

    @objc private func menuShow() { show() }
    @objc private func menuLarge() { density = density == .large ? .classic : .large }
    @objc private func menuResetOrder() { resetOrder() }

    func resetOrder() {
        defaults.removeObject(forKey: Key.order)
        lastScan = .distantPast
        reloadCatalog()
    }
    /// Registers the app as a login item for this user (off until switched on here).
    @objc private func menuLogin() {
        do {
            if SMAppService.mainApp.status == .enabled { try SMAppService.mainApp.unregister() }
            else { try SMAppService.mainApp.register() }
        } catch {
            log("login item: \(error.localizedDescription)")
        }
        log("login item status: \(SMAppService.mainApp.status.rawValue)")
        rebuildMenu()
    }
    // MARK: Settings and wallpaper

    let settings = LauncherSettings()
    let integration = LauncherIntegration()
    private var setupWindow: SetupWindowController?
    var rootView: LauncherRootView!
    private var pagesRestored = false
    private var loadedPhotos: [String: CGImage] = [:]
    private var failedPhotos: Set<String> = []

    /// Loads the photos that pages use (picked in edit mode), off the main thread.
    private func loadPagePhotos() {
        let ids = (defaults.stringArray(forKey: Key.pageWallpapers) ?? []) + [settings.wallpaperID]
        let paths = Set(ids.compactMap { Wallpaper.named($0).imagePath })
        let missing = paths.subtracting(loadedPhotos.keys).subtracting(failedPhotos)
        loadedPhotos = loadedPhotos.filter { paths.contains($0.key) }
        guard !missing.isEmpty else { home.setPagePhotos(loadedPhotos); return }
        let maxPx = LauncherSettings.screenMaxPixels
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            var got: [String: CGImage] = [:]
            for p in missing { if let img = LauncherSettings.decode(URL(fileURLWithPath: p), maxPixels: maxPx) { got[p] = img } }
            DispatchQueue.main.async {
                guard let self else { return }
                // A photo that was moved or deleted isn't tried again on every page change.
                self.failedPhotos.formUnion(missing.subtracting(got.keys))
                self.loadedPhotos.merge(got) { a, _ in a }
                self.log("page photos: \(self.loadedPhotos.count)")
                self.home.setPagePhotos(self.loadedPhotos)
            }
        }
    }

    /// The photo picker for one page, from edit mode. The launcher sits above every window,
    /// so it steps down to a normal window while the open panel is up.
    private func choosePagePhoto(_ done: @escaping (String) -> Void) {
        let level = panel.level
        panel.level = .normal
        let p = NSOpenPanel()
        p.canChooseFiles = true
        p.canChooseDirectories = false
        p.allowsMultipleSelection = false
        p.allowedContentTypes = [.image]
        p.prompt = "Use Photo"
        p.message = "Choose a photo or screenshot for this page."
        p.level = .modalPanel
        let r = p.runModal()
        panel.level = level
        panel.makeKeyAndOrderFront(nil)
        panel.makeFirstResponder(home)
        if r == .OK, let url = p.url { failedPhotos.remove(url.path); done(url.path) }
    }
    private var settingsWindow: SettingsWindowController?

    private func applySettings() {
        home.colorFollowsPage = settings.colorFollowsPage
        home.wallpaperParallax = settings.parallax
        if home.wallpaperFolder?.urls != settings.customURLs { home.setWallpaperFolder(FolderImages(urls: settings.customURLs)) }
        home.wallpaper = settings.wallpaper
        if pagesRestored { loadPagePhotos() }
        rebuildMenu()
    }

    @objc private func menuWallpaper(_ item: NSMenuItem) {
        guard let id = item.representedObject as? String else { return }
        if id == "custom" && settings.customURLs.isEmpty { openSettings(); return }
        settings.wallpaperID = id
    }

    @objc func menuSettings() { openSettings() }

    func openSettings() {
        if isShown { hide(returnFocus: false) }
        if settingsWindow == nil {
            settingsWindow = SettingsWindowController(settings: settings, integration: integration,
                                                      openSetup: { [weak self] undo in self?.openSetup(undo: undo) }, reduceMotion: Self.reduceMotion)
        }
        settings.openAtLogin = SMAppService.mainApp.status == .enabled
        NSApp.activate(ignoringOtherApps: true)
        settingsWindow?.showWindow(nil)
        settingsWindow?.window?.makeKeyAndOrderFront(nil)
        if let n = settingsWindow?.window?.windowNumber { log("settings window \(n)") }
    }

    /// The app menu (shown while the app is active): Settings… ⌘, and Close ⌘W.
    private func makeMainMenu() -> NSMenu {
        let main = NSMenu()
        let appItem = NSMenuItem()
        main.addItem(appItem)
        let appMenu = NSMenu()
        let about = NSMenuItem(title: L("About Vita Launcher", "关于 Vita Launcher"), action: #selector(menuAbout), keyEquivalent: "")
        about.target = self
        appMenu.addItem(about)
        appMenu.addItem(.separator())
        let s = NSMenuItem(title: "Settings…", action: #selector(menuSettings), keyEquivalent: ",")
        s.target = self
        appMenu.addItem(s)
        appMenu.addItem(.separator())
        appMenu.addItem(NSMenuItem(title: "Hide Vita Launcher", action: #selector(NSApplication.hide(_:)), keyEquivalent: "h"))
        appMenu.addItem(NSMenuItem(title: "Quit Vita Launcher", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q"))
        appItem.submenu = appMenu
        let winItem = NSMenuItem()
        main.addItem(winItem)
        let winMenu = NSMenu(title: "Window")
        winMenu.addItem(NSMenuItem(title: "Close", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w"))
        winMenu.addItem(NSMenuItem(title: "Minimize", action: #selector(NSWindow.performMiniaturize(_:)), keyEquivalent: "m"))
        winItem.submenu = winMenu
        return main
    }

    @objc private func menuMeter() { home.showMeter.toggle(); rebuildMenu() }
    @objc private func menuSetup() { openSetup(undo: false) }

    @objc func menuAbout() {
        if isShown { hide(returnFocus: false) }
        NSApp.activate(ignoringOtherApps: true)
        let credits = NSAttributedString(string: L("A launcher of glass bubbles for macOS.\nOpen it with ⌃⌥V, the Apps key or a four-finger pinch.",
                                                   "玻璃气泡风格的 macOS 启动器。\n用 ⌃⌥V、应用键或四指捏合打开。"),
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor])
        NSApp.orderFrontStandardAboutPanel(options: [.credits: credits])
    }

    // MARK: Use as the Mac's launcher

    private func setUpIntegration() {
        integration.log = { [weak self] s in self?.log(s) }
        integration.onOpen = { [weak self] source in
            guard let self else { return }
            // The Apps key toggles, as the system's does; the rest open.
            if source == .appsKey || source == .chosenKey { self.toggle() } else { self.show() }
        }
        integration.onClose = { [weak self] in self?.hide(returnFocus: true) }
        integration.apply()
        // Moved to /Applications: the login item follows the app.
        if defaults.bool(forKey: Key.loginWanted), SMAppService.mainApp.status != .enabled { integration.setOpenAtLogin(true) }
        log("launcher hooks: apps key \(integration.useAppsKey ? (integration.keyHookRunning ? "on" : "waiting for Accessibility") : "off"), " +
            "pinch \(integration.usePinch ? (integration.pinchRunning ? "on" : "no trackpad") : "off"), corner \(integration.hotCorner.rawValue)")
    }

    /// Opens the setup (or restore) wizard; `step` is 0-based.
    func openSetup(undo: Bool, step: Int = 0) {
        if isShown { hide(returnFocus: false) }
        setupWindow?.close()
        let w = SetupWindowController(integration: integration, undo: undo, step: step) { [weak self] in
            guard let self else { return }
            if !undo {
                self.integration.setupDone = true
                // On after setup unless switched off on purpose.
                if self.defaults.object(forKey: Key.loginWanted) == nil || !self.integration.openAtLogin { self.integration.setOpenAtLogin(true) }
            }
            self.setupWindow?.close()
        }
        w.onClose = { [weak self] in self?.setupWindow = nil }
        setupWindow = w
        NSApp.activate(ignoringOtherApps: true)
        w.showWindow(nil)
        w.window?.makeKeyAndOrderFront(nil)
        log("setup wizard \(undo ? "(restore)" : "") step \(step + 1) window \(w.window?.windowNumber ?? 0)")
    }
    @objc private func menuQuit() { NSApp.terminate(nil) }
}
