import AppKit
import Metal
import QuartzCore
import VitaCore

/// `VitaLauncher --perf <out.json> [width height]`: measures the costs that don't need the screen,
/// off screen and on the wall clock (no window shown, no focus taken). Paging, drag and launch
/// time the real per-frame update; the wallpapers time a real GPU frame of each shader.
/// On-screen costs (CPU while shown, delivered fps, show latency) come from scripts/perf-onscreen.sh.
enum Perf {
    struct Stats: Codable {
        var n = 0, p50 = 0.0, p99 = 0.0, max = 0.0, mean = 0.0
        init(_ ms: [Double]) {
            guard !ms.isEmpty else { return }
            let s = ms.sorted()
            n = s.count
            p50 = s[s.count / 2]
            p99 = s[min(s.count - 1, Int(Double(s.count) * 0.99))]
            max = s.last!
            mean = s.reduce(0, +) / Double(s.count)
        }
        var text: String { String(format: "p50 %.3f  p99 %.3f  max %.3f ms (n=%d)", p50, p99, max, n) }
    }

    /// Physical memory footprint of this process, MB (what Activity Monitor shows as Memory).
    static func footprintMB() -> Double {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let r = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return r == KERN_SUCCESS ? Double(info.phys_footprint) / 1_048_576 : 0
    }

    static func run(outPath: String, size: CGSize, repeatApps: Int = 1) -> Int32 {
        var results: [String: Any] = [:]
        func ms(_ f: () -> Void) -> Double { let t = CACurrentMediaTime(); f(); return (CACurrentMediaTime() - t) * 1000 }
        let mem0 = footprintMB()
        var renderers: [WaveRenderer] = []
        let r1 = ms { if let r = WaveRenderer() { renderers.append(r) } }
        let r2 = ms { if let r = WaveRenderer() { renderers.append(r) } }
        results["waveRendererInitMs"] = [r1, r2]
        print(String(format: "wave renderer: first %.1f ms, second %.1f ms", r1, r2))

        var apps: [AppEntry] = []
        let scanMs = ms { apps = AppCatalog.scan() }
        if repeatApps > 1 {
            let base = apps
            for k in 2...repeatApps { apps += base.map { AppEntry(url: $0.url, name: "\($0.name) \(k)", bundleID: nil) } }
        }
        results["apps"] = apps.count
        results["memoryAfterScanMB"] = footprintMB()
        results["catalogueScanMs"] = scanMs

        let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let home = HomeView(frame: CGRect(origin: .zero, size: size))
        win.contentView = home
        var now = 1000.0
        home.clock = { now }
        home.onLaunch = { _ in }
        let t0 = CACurrentMediaTime()
        home.setApps(apps)
        home.setDensity(.classic)
        results["setAppsMs"] = (CACurrentMediaTime() - t0) * 1000
        results["memoryAfterSetAppsMB"] = footprintMB()
        // Icon art for every app, on background queues (as in the app).
        while !home.allArtReady, CACurrentMediaTime() - t0 < 30 { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        results["allIconArtMs"] = (CACurrentMediaTime() - t0) * 1000
        results["memoryAfterArtMB"] = footprintMB()
        results["memoryBaseMB"] = mem0

        func frames(_ seconds: Double, _ each: ((Int) -> Void)? = nil) -> [Double] {
            var out: [Double] = []
            let dt = 1.0 / 120
            for f in 0..<Int(seconds * 120) {
                each?(f)
                let t = CACurrentMediaTime()
                now = home.advance(dt, from: now)
                out.append((CACurrentMediaTime() - t) * 1000)
            }
            return out
        }
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: size.height - p.y), modifierFlags: [],
                               timestamp: now, windowNumber: win.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        // The edit-mode chrome (four SwiftUI views, hidden until edit mode) at startup.
        var st: LauncherSettings!, hv: HomeView!
        let partsMs = ms { st = LauncherSettings(); hv = HomeView(frame: CGRect(origin: .zero, size: size)) }
        print(String(format: "settings + empty home view %.1f ms", partsMs))
        let chromeMs = ms {
            let root = LauncherRootView(home: hv, settings: st)
            root.frame = CGRect(origin: .zero, size: size)
            root.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.01))
        }
        results["editChromeSetupMs"] = chromeMs
        print(String(format: "edit chrome setup %.1f ms", chromeMs))

        home.prepareForShow()
        let flyIn = Stats(frames(0.8))
        _ = frames(0.5)
        // Paging: through every page and back, 0.8 s each.
        var paging: [Double] = []
        for d in Array(repeating: 1, count: home.pageCount - 1) + Array(repeating: -1, count: home.pageCount - 1) {
            home.step(d)
            paging += frames(0.8)
        }
        // Trackpad drag: finger down, 0.3 s of motion, release.
        var track: [Double] = []
        home.snapper.trackBegan(time: now)
        track += frames(0.3) { _ in home.snapper.trackChanged(deltaPages: 0.6 / 36, time: now) }
        home.snapper.trackEnded(time: now)
        track += frames(1.0)
        home.goToPage(0); _ = frames(1.0)
        // Drag an icon across the page.
        let name = home.nodes[3].app.name
        let from = home.bubble(named: name)!.center, to = home.slotCenter(16)!
        home.mouseDown(with: event(.leftMouseDown, from))
        let drag = frames(1.2) { f in
            let t = min(1, CGFloat(f + 1) / 100)
            home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)))
            if f == 120 { home.mouseUp(with: event(.leftMouseUp, to)) }
        }
        _ = frames(1.0)
        // Launch.
        let c = home.bubble(named: home.nodes[7].app.name)!.center
        home.mouseDown(with: event(.leftMouseDown, c))
        let clickMs = ms { home.mouseUp(with: event(.leftMouseUp, c)) }
        let launch = frames(0.4)
        home.prepareForShow(); _ = frames(1)
        // Edit mode enter (long press) and leave.
        let editOn = ms { home.setEditing(true) }
        let editFrames = frames(0.6)
        let editOff = ms { home.setEditing(false) }

        // The wallpaper's per-frame work on the main thread (what the 60 Hz wave tick does
        // besides encoding the GPU draw), mid-swipe between two pages.
        home.wallpaper = .named("wave")
        home.snapper.trackBegan(time: now); home.snapper.trackChanged(deltaPages: 0.4, time: now)
        var wb: [Double] = []
        for _ in 0..<600 { wb.append(ms { home.wallpaperBookkeeping() }) }
        home.snapper.trackEnded(time: now); _ = frames(1.0)
        results["wallpaperTickMs"] = try! dict(Stats(wb))
        print("wallpaper tick (no GPU) \(Stats(wb).text)")

        // Moving to another display (portrait) and back: layout on the main thread.
        let toOther = ms { home.setFrameSize(CGSize(width: 1080, height: 1920)) }
        while !home.allArtReady, CACurrentMediaTime() - t0 < 60 { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        let back = ms { home.setFrameSize(size) }
        let artBack = home.allArtReady
        while !home.allArtReady { RunLoop.main.run(until: Date().addingTimeInterval(0.005)) }
        results["displaySwitchMs"] = ["toOther": toOther, "back": back]
        print(String(format: "display switch: layout %.1f ms there, %.1f ms back (art ready at once on return: %@)", toOther, back, artBack ? "yes" : "no"))

        results["frameUpdateMs"] = [
            "flyIn": try! dict(flyIn), "paging": try! dict(Stats(paging)), "trackpad": try! dict(Stats(track)),
            "drag": try! dict(Stats(drag)), "launch": try! dict(Stats(launch)), "editMode": try! dict(Stats(editFrames)),
        ]
        results["launchClickMs"] = clickMs
        results["editEnterMs"] = editOn
        results["editLeaveMs"] = editOff

        // Wallpapers: one GPU frame of each shader at the launcher's drawable size (animated ones
        // at 1x, still ones at 2x), median of 30.
        var gpu: [String: Any] = [:]
        if let r = WaveRenderer() {
            var seen = Set<String>()
            for w in Wallpaper.all {
                guard case .shader(let style) = w.kind else { continue }
                let key = "\(style)\(w.animated)"
                guard seen.insert(key).inserted else { continue }
                let k = w.animated ? 1.0 : 2.0
                let px = (Int(size.width * k), Int(size.height * k))
                var times: [Double] = [], cpu: [Double] = []
                for i in 0..<30 {
                    let t = CACurrentMediaTime()
                    if let g = r.gpuFrameMs(width: px.0, height: px.1, time: 20 + Double(i) / 60, .init(style: style, color: w.ownColor, scroll: 0)) {
                        times.append(g)
                    }
                    cpu.append((CACurrentMediaTime() - t) * 1000)
                }
                gpu[w.id] = ["gpu": try! dict(Stats(times)), "px": "\(px.0)x\(px.1)"]
            }
        }
        results["wallpaperGPUFrameMs"] = gpu
        results["memoryEndMB"] = footprintMB()

        print("apps \(apps.count), scan \(String(format: "%.1f", scanMs)) ms, all icon art \(String(format: "%.0f", results["allIconArtMs"] as! Double)) ms")
        print("fly-in   \(flyIn.text)")
        print("paging   \(Stats(paging).text)")
        print("trackpad \(Stats(track).text)")
        print("drag     \(Stats(drag).text)")
        print("launch   \(Stats(launch).text); click handler \(String(format: "%.3f", clickMs)) ms")
        print("edit     \(Stats(editFrames).text); enter \(String(format: "%.2f", editOn)) ms")
        for (k, v) in gpu.sorted(by: { $0.key < $1.key }) {
            if let d = v as? [String: Any], let g = d["gpu"] as? [String: Any] {
                print(String(format: "gpu %-10@ %@ p50 %.3f ms", k, d["px"] as! String, g["p50"] as! Double))
            }
        }
        print(String(format: "memory: start %.0f, after scan %.0f, after setApps %.0f, after icon art %.0f, end %.0f MB", mem0,
                     results["memoryAfterScanMB"] as! Double, results["memoryAfterSetAppsMB"] as! Double,
                     results["memoryAfterArtMB"] as! Double, footprintMB()))
        if let data = try? JSONSerialization.data(withJSONObject: results, options: [.prettyPrinted, .sortedKeys]) {
            try? data.write(to: URL(fileURLWithPath: outPath))
        }
        return 0
    }

    private static func dict(_ s: Stats) throws -> [String: Any] {
        try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as! [String: Any]
    }
}
