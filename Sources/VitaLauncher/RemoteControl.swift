import AppKit
import CoreGraphics
import VitaCore

/// Commands other processes can send (tests and scripts): `VitaLauncher --send show`.
enum RemoteCommand: String, CaseIterable {
    case show, hide, toggle, next, prev, meter, bench, probe, quit, wallpaper, settings, colorFollows, parallax, edit, stats
    // Synthetic input fed through the real event path (below).
    case key, wheel, trackpad, hover, click, launchName, state, density, drag, resetOrder, type, search, folder
    case setup, hooks
    static let notification = Notification.Name("com.eq.vitalauncher.command")

    /// Any program on the Mac can post these, so only showing and hiding work by default. The
    /// rest (synthetic input, launching, reordering, settings, quitting) need the launcher to be
    /// started with `--remote-test`, as the test scripts do.
    var isOpenToAll: Bool { [.show, .hide, .toggle, .state, .setup].contains(self) }
}

/// Remote commands (`VitaLauncher --send <command>`), the benchmark, and synthetic input for
/// automated checks. Every synthetic event goes through the same NSEvent handlers a real
/// keyboard, mouse or trackpad would reach; only the global hotkey and window-server behaviour
/// (Spaces, Dock) cannot be exercised this way.
extension AppDelegate {
    // MARK: Remote commands and benchmark

    func handle(_ cmd: RemoteCommand, _ args: [String] = []) {
        log("command \(cmd.rawValue) \(args.joined(separator: " "))")
        switch cmd {
        case .show: show()
        case .hide: hide(returnFocus: true)
        case .toggle: toggle()
        case .next: home.step(+1)
        case .prev: home.step(-1)
        case .meter: home.showMeter.toggle()
        case .bench: runBench()
        case .probe:
            // Opens the launcher, lets it rest, and measures the idle bob for 6 s, then hides it.
            benchRunning = true
            show()
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [self] in
                let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vita-idle-probe")
                home.probeIdle(seconds: 6, dir: dir) { [self] s in
                    log("PROBE idle bob: \(s) (frames in \(dir.path))")
                    benchRunning = false
                    hide(returnFocus: true)
                }
            }
        case .quit: NSApp.terminate(nil)
        case .wallpaper:
            // `wallpaper <id> [path]`; ids: \(Wallpaper.all.map(\.id))
            if args.count > 1 { settings.customPath = args.dropFirst().joined(separator: " ") }
            if let id = args.first, Wallpaper.all.contains(where: { $0.id == id }) { settings.wallpaperID = id }
        case .settings:
            openSettings()
        case .setup:
            // `setup [restore] [step]`, the step counted from 1.
            let undo = args.first == "restore"
            let n = args.compactMap(Int.init).first.map { max(0, $0 - 1) } ?? 0
            openSetup(undo: undo, step: n)
        case .hooks:
            // `hooks` logs the hooks' state; `hooks pinch|appskey on|off` switches one.
            if args.count == 2 {
                let on = args[1] == "on"
                if args[0] == "pinch" { integration.usePinch = on } else if args[0] == "appskey" { integration.useAppsKey = on }
            }
            integration.refresh()
            let it = integration
            log("HOOKS accessibility=\(it.accessibility) appsKey=\(it.useAppsKey) keyHook=\(it.keyHookRunning) pinch=\(it.usePinch) pinchHook=\(it.pinchRunning) trackpad=\(it.trackpad) systemPinchOn=\(it.systemPinchOn) inApplications=\(it.inApplications) login=\(it.openAtLogin) inDock=\(it.inDock) appsInDock=\(it.systemLauncherInDock) corner=\(it.hotCorner.rawValue)")
        case .stats:
            // `stats reset` starts counting frames; `stats` logs them with CPU time and memory.
            if args.first == "reset" { home.meter.resetTotals(); WaveTiming.shared.reset() } else {
                var u = rusage(); getrusage(RUSAGE_SELF, &u)
                let cpu = Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
                log(String(format: "STATS %@ · cpu %.3f s · memory %.0f MB · work %@", home.meter.totalsSummary, cpu, Perf.footprintMB(), home.meter.summary))
                log(WaveTiming.shared.summary)
            }
        case .edit:
            // `edit on|off|picker|add|delete|page <wallpaper id>`
            switch args.first {
            case "on": home.setEditing(true)
            case "off": home.setEditing(false)
            case "picker": home.setEditing(true); rootView.state.pickerOpen = true; rootView.refresh()
            case "add": home.addPage()
            case "delete": home.deletePage(home.currentPage)
            case "page": if args.count > 1 { home.setWallpaper(args[1] == "default" ? "" : args[1], forPage: home.currentPage); rootView.refresh() }
            default: break
            }
        case .folder:
            // folder open (the first folder on the page showing) | close | make (the page's
            // second app into its first: a new folder) | new | find (go to the first folder's page)
            switch args.first ?? "" {
            case "open":
                let r = home.pages.range(home.currentPage)
                if let i = r.first(where: { home.nodes[$0].app.isFolder }) { home.openFolder(index: i) }
            case "find":   // to the page of the first folder
                if let i = home.nodes.indices.first(where: { home.nodes[$0].app.isFolder }) { home.goToPage(home.pageOf(index: i)) }
            case "close": home.closePanel()
            case "make": home.makeFolderOnPage()
            case "new": home.newFolder()
            default: break
            }
            log("folder \(args.first ?? ""): \(home.folderDebug)")
        case .colorFollows:
            settings.colorFollowsPage = args.first != "off"
        case .parallax:
            settings.parallax = args.first != "off"
        case .key, .wheel, .trackpad, .hover, .click, .launchName, .state, .density, .drag, .resetOrder, .type, .search:
            drive(cmd, args)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in
            guard let self, self.isShown else { return }
            self.log("page \(self.home.currentPage + 1)/\(self.home.pageCount)")
        }
    }

    /// Opens the launcher, pages to the end and back with the pointer over the grid, and
    /// prints frame statistics. Idle-rock and lean run throughout.
    func runBench() {
        benchRunning = true
        show()
        let pages = home.pageCount
        var steps: [Int] = Array(repeating: 1, count: max(0, pages - 1)) + Array(repeating: -1, count: max(0, pages - 1))
        if steps.isEmpty { steps = [0, 0, 0] }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [self] in
            home.meter.resetTotals()
            func next(_ k: Int) {
                guard k < steps.count else {
                    // Idle for two seconds to measure the resting cost (rock + wave).
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [self] in
                        log("BENCH \(home.nodes.count) apps, \(pages) pages, reduceMotion=\(home.reduceMotion): \(home.meter.totalsSummary)")
                        log("BENCH last window: \(home.meter.summary)")
                        let probeDir = FileManager.default.temporaryDirectory.appendingPathComponent("vita-idle-probe")
                        home.probeIdle(seconds: 6, dir: probeDir) { [self] s in
                            log("BENCH idle bob: \(s) (frames in \(probeDir.path))")
                            benchRunning = false
                            if args.contains("--bench-exit") { NSApp.terminate(nil) }
                        }
                    }
                    return
                }
                home.step(steps[k])
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.7) { next(k + 1) }
            }
            next(0)
        }
    }

    func drive(_ cmd: RemoteCommand, _ a: [String]) {
        let num: (Int) -> Double = { i in i < a.count ? Double(a[i]) ?? 0 : 0 }
        switch cmd {
        case .key:
            // key <keyCode> [cmd]
            let code = UInt16(num(0))
            let flags: NSEvent.ModifierFlags = a.contains("cmd") ? [.command] : []
            let chars = a.count > 2 ? a[2] : ""
            for type in [NSEvent.EventType.keyDown, .keyUp] {
                if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: flags,
                                            timestamp: ProcessInfo.processInfo.systemUptime,
                                            windowNumber: panel.windowNumber, context: nil,
                                            characters: chars, charactersIgnoringModifiers: chars,
                                            isARepeat: false, keyCode: code) {
                    panel.sendEvent(e)
                }
            }
        case .type:
            // type <text>: one key press per character, 80 ms apart, through the real key path
            for (k, ch) in a.joined(separator: " ").enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.08 * Double(k)) { [self] in
                    let c = String(ch)
                    for type in [NSEvent.EventType.keyDown, .keyUp] {
                        if let e = NSEvent.keyEvent(with: type, location: .zero, modifierFlags: [],
                                                    timestamp: ProcessInfo.processInfo.systemUptime,
                                                    windowNumber: panel.windowNumber, context: nil,
                                                    characters: c, charactersIgnoringModifiers: c,
                                                    isARepeat: false, keyCode: 0) {
                            panel.sendEvent(e)
                        }
                    }
                }
            }
        case .search:
            // search <text>: sets the search at once (no text: clears it)
            home.setSearch(a.joined(separator: " "))
        case .wheel:
            // wheel <lines>: a classic mouse-wheel notch (no phases, line units)
            postScroll(dy: Int32(num(0)), units: .line, phase: 0, momentum: 0)
        case .trackpad:
            // trackpad <totalPoints> <durationSec> [rest] : began, changes, ended, then momentum
            trackpadGesture(total: num(0), duration: max(0.02, num(1)), rest: num(2))
        case .hover:
            mouse(.mouseMoved, at: CGPoint(x: num(0), y: num(1)))
        case .click:
            let p = CGPoint(x: num(0), y: num(1))
            mouse(.leftMouseDown, at: p)
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.08) { self.mouse(.leftMouseUp, at: p) }
        case .launchName:
            let name = a.joined(separator: " ")
            guard let (i, _) = home.bubble(named: name) else { log("no app named \(name)"); return }
            home.goToPage(home.pageOf(index: i))
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) {
                guard let (_, c) = self.home.bubble(named: name) else { return }
                self.mouse(.mouseMoved, at: c)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
                    self.log("before click: \(self.home.debugState)")
                    self.mouse(.leftMouseDown, at: c)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { self.mouse(.leftMouseUp, at: c) }
                }
            }
        case .state:
            log("state: shown=\(panel.isVisible) key=\(panel.isKeyWindow) level=\(panel.level.rawValue) frame=\(panel.frame) \(home.debugState)")
        case .density:
            home.setDensity(a.first == "large" ? .large : .classic)
        case .drag:
            // drag <slot> <name…>: press on the app, move in steps to a slot on the showing page, release
            let slot = Int(num(0))
            let name = a.dropFirst().joined(separator: " ")
            guard let (_, from) = home.bubble(named: name), let to = home.slotCenter(slot) else { log("drag: bad args"); return }
            mouse(.leftMouseDown, at: from)
            let steps = 30
            for k in 1...steps {
                let t = Double(k) / Double(steps)
                let p = CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.02 * Double(k)) { self.mouse(.leftMouseDragged, at: p) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02 * Double(steps) + 0.5) {
                self.mouse(.leftMouseUp, at: to)
                self.log("after drag: \(self.home.debugState)")
            }
        case .resetOrder:
            resetOrder()
        default: break
        }
    }

    /// `p` is in the launcher view's coordinates (y-down).
    private func mouse(_ type: NSEvent.EventType, at p: CGPoint) {
        let win = CGPoint(x: p.x, y: home.bounds.height - p.y)
        guard let e = NSEvent.mouseEvent(with: type, location: win, modifierFlags: [],
                                         timestamp: ProcessInfo.processInfo.systemUptime,
                                         windowNumber: panel.windowNumber, context: nil,
                                         eventNumber: 0, clickCount: 1, pressure: type == .leftMouseDown ? 1 : 0)
        else { return }
        switch type {
        case .mouseMoved: home.mouseMoved(with: e)
        case .leftMouseDragged: home.mouseDragged(with: e)
        default: panel.sendEvent(e)
        }
    }

    private func postScroll(dy: Int32, units: CGScrollEventUnit, phase: Int64, momentum: Int64) {
        guard let cg = CGEvent(scrollWheelEvent2Source: nil, units: units, wheelCount: 1, wheel1: dy, wheel2: 0, wheel3: 0)
        else { return }
        if units == .pixel { cg.setIntegerValueField(.scrollWheelEventIsContinuous, value: 1) }
        cg.setIntegerValueField(CGEventField(rawValue: 99)!, value: phase)        // scroll phase
        cg.setIntegerValueField(CGEventField(rawValue: 123)!, value: momentum)    // momentum phase
        cg.location = CGPoint(x: panel.frame.midX, y: NSScreen.screens[0].frame.maxY - panel.frame.midY)
        guard let e = NSEvent(cgEvent: cg) else { return }
        home.scrollWheel(with: e)
    }

    /// Positive `total` is fingers moving up (content up), i.e. toward the next page with natural scrolling.
    private func trackpadGesture(total: Double, duration: Double, rest: Double) {
        let steps = max(2, Int(duration * 120))
        let per = Int32((-total / Double(steps)).rounded())
        postScroll(dy: 0, units: .pixel, phase: 1, momentum: 0)                  // began
        for k in 1...steps {
            DispatchQueue.main.asyncAfter(deadline: .now() + duration * Double(k) / Double(steps)) {
                self.postScroll(dy: per, units: .pixel, phase: 2, momentum: 0)    // changed
                guard k == steps else { return }
                DispatchQueue.main.asyncAfter(deadline: .now() + rest) {
                    self.postScroll(dy: 0, units: .pixel, phase: 4, momentum: 0)  // ended
                    // Momentum that a real trackpad sends after a flick; must be ignored.
                    for m in 0..<20 {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.008 * Double(m + 1)) {
                            self.postScroll(dy: per, units: .pixel, phase: 0, momentum: m == 0 ? 1 : (m == 19 ? 3 : 2))
                        }
                    }
                }
            }
        }
    }
}
