import AppKit
import SwiftUI
import QuartzCore
import VitaCore

/// `VitaLauncher --headless <dir> [width height]`: drives the real HomeView in a window that is
/// never put on screen, on a virtual clock, and writes PNG frames plus a pass/fail log. It takes
/// no focus and records nothing on the display, so it can run while someone is using the Mac.
/// `layer.render(in:)` draws positions, scale, opacity and text but not 3D perspective.
enum Headless {
    static func run(outDir: String, size: CGSize) -> Int32 {
        let out = URL(fileURLWithPath: outDir)
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let win = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: .borderless, backing: .buffered, defer: false)
        let home = HomeView(frame: CGRect(origin: .zero, size: size))
        win.contentView = home
        var now = 1000.0
        home.clock = { now }
        var launched: [String] = []
        home.onLaunch = { launched.append($0.name) }
        var reordered = false
        home.onReorder = { _ in reordered = true }
        BubbleNode.seed(42)
        WaveRenderer.synchronous = true
        home.setApps(AppCatalog.scan())
        home.setDensity(.classic)
        // VITA_TOP_INSET=32: a MacBook display's camera housing (scripts/headless-check.sh).
        let topInset = CGFloat(Double(ProcessInfo.processInfo.environment["VITA_TOP_INSET"] ?? "") ?? 0)
        home.topInset = topInset
        // Bubble art renders on background queues; wait for it.
        let deadline = Date().addingTimeInterval(20)
        while !home.allArtReady, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }

        var pass = 0, fail = 0
        func check(_ what: String, _ ok: Bool) {
            print((ok ? "PASS  " : "FAIL  ") + what)
            if ok { pass += 1 } else { fail += 1 }
        }
        func step(_ s: Double) { now = home.advance(s, from: now) }
        func shot(_ name: String) {
            guard let rep = home.bitmapImageRepForCachingDisplay(in: home.bounds) else { return }
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!
            let cg = ctx.cgContext
            cg.translateBy(x: 0, y: size.height)     // the view is flipped (y-down)
            cg.scaleBy(x: 1, y: -1)
            home.layer?.render(in: cg)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name + ".png"))
        }
        func event(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: CGPoint(x: p.x, y: size.height - p.y), modifierFlags: [],
                               timestamp: now, windowNumber: win.windowNumber, context: nil,
                               eventNumber: 0, clickCount: 1, pressure: 1)!
        }

        print("state: \(home.debugState)")
        var motion: [String: Any] = [:]
        func dumpMotion(_ name: String) { motion[name] = home.motionSpec() }
        home.prepareForShow()
        dumpMotion("show")
        step(0.12); shot("10-return-flyin-mid")
        step(1.0); shot("01-home")
        check("classic layout is 4-5-4-5-4 (22 a page)", home.layoutSpec.perPage == 22)
        check("video bubble size: 116 px at 1080 high, scaled by height (or the width limit)", abs(home.layoutSpec.diameter(for: size) - 116 * min(size.height / 1080, size.width / GridLayout.Video.minWidth)) < 0.01)
        // All 22 bubbles and names on screen, nothing overlapping.
        do {
            let d = home.layoutSpec.diameter(for: size)
            var rects: [(CGRect, String)] = []
            for n in home.nodes.prefix(22) {
                let c = home.slotCenter(n.slot)!
                rects.append((CGRect(x: c.x - d / 2, y: c.y - d / 2, width: d, height: d), "ball \(n.app.name)"))
                let lb = n.label.bounds, lp = n.label.position
                rects.append((CGRect(x: c.x - d / 2 + lp.x - lb.width / 2, y: c.y - d / 2 + lp.y - lb.height / 2, width: lb.width, height: lb.height), "name \(n.app.name)"))
            }
            let screen = CGRect(origin: .zero, size: size)
            let off = rects.filter { !screen.contains($0.0) }.map(\.1)
            var hits: [String] = []
            for i in 0..<rects.count { for j in (i + 1)..<rects.count where rects[i].0.insetBy(dx: 1, dy: 1).intersects(rects[j].0.insetBy(dx: 1, dy: 1)) { hits.append("\(rects[i].1) × \(rects[j].1)") } }
            print(String(format: "video layout %.0f×%.0f: d %.1f, columns %.1f apart, rows %.1f apart, name %.1f pt, %d on the page", size.width, size.height, d, home.layoutSpec.pitchX * d, home.layoutSpec.pitchY * d, GridLayout.labelFontSize(diameter: d), home.nodes.prefix(22).count))
            if !off.isEmpty { print("  off screen: \(off.prefix(4))") }
            if !hits.isEmpty { print("  overlaps: \(hits.prefix(4))") }
            check("22 bubbles and names on screen, none overlapping", off.isEmpty && hits.isEmpty && home.layoutSpec.perPage == 22)
        }

        home.step(+1); step(0.12); shot("02-paging-mid")
        step(0.9); shot("03-page2")
        check("one step moves one page", home.currentPage == 1)
        home.step(-1); step(1.0)

        // Drag the first bubble to slot 2: live reflow, and onReorder fires on release.
        let first = home.nodes[0].app.name
        guard let from = home.bubble(named: first)?.center, let to = home.slotCenter(2) else { return 1 }
        home.mouseDown(with: event(.leftMouseDown, from))
        for k in 1...30 {
            let t = CGFloat(k) / 30
            home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * t, y: from.y + (to.y - from.y) * t)))
            step(1.0 / 60)
        }
        step(0.08); shot("04-drag-reflow")
        home.mouseUp(with: event(.leftMouseUp, to))
        step(0.6); shot("05-after-drag")
        check("drag moved \(first) to slot 3", home.nodes.firstIndex { $0.app.name == first } == 2)
        check("reorder is reported for saving", reordered)

        // Launch, the macOS way: the app is asked to open on the click; the launcher eases
        // forward and fades to 20%, and hides once the fade has run and the app is in front.
        let target = home.nodes[7]
        let c = home.bubble(named: target.app.name)!.center
        var hidAt: Double?
        home.onLaunchAnimationDone = { hidAt = now }
        var tl = now
        home.mouseDown(with: event(.leftMouseDown, c))
        home.mouseUp(with: event(.leftMouseUp, c))
        dumpMotion("launch")
        check("click starts loading the app immediately", launched == [target.app.name])
        for _ in 0..<12 { step(1.0 / 120) }
        home.appActivated()                      // the app came forward early
        for _ in 0..<70 { step(1.0 / 120) }
        check("launcher hides when the fade ends and the app is in front (0.28 s)", hidAt.map { abs($0 - tl - HomeView.launchZoom) < 0.02 } ?? false)
        home.prepareForShow(); step(1.0)
        // A slow app: the launcher waits dimmed, at most 1.2 s.
        hidAt = nil; tl = now
        home.mouseDown(with: event(.leftMouseDown, c))
        home.mouseUp(with: event(.leftMouseUp, c))
        for _ in 0..<160 { step(1.0 / 120) }
        check("a slow app keeps the launcher dimmed for at most 1.2 s", hidAt.map { abs($0 - tl - HomeView.launchHoldMax) < 0.02 } ?? false)
        home.prepareForShow(); step(1.0)

        // Physics sequences at 30 frames a second: page change, trackpad flick, rubber band,
        // pointer brush, drag. Frames go to <out>/physics2.
        let phys = out.appendingPathComponent("physics2")
        try? FileManager.default.createDirectory(at: phys, withIntermediateDirectories: true)
        func physShot(_ name: String) {
            guard let rep = home.bitmapImageRepForCachingDisplay(in: home.bounds) else { return }
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!
            ctx.cgContext.translateBy(x: 0, y: size.height); ctx.cgContext.scaleBy(x: 1, y: -1)
            home.layer?.render(in: ctx.cgContext)
            try? rep.representation(using: .jpeg, properties: [.compressionFactor: 0.8])?.write(to: phys.appendingPathComponent(name + ".jpg"))
        }
        var worstOverlap: CGFloat = 0, deformed = false
        struct Run { var maxGap: CGFloat = 0; var minGap: CGFloat = 9; var maxOffset: CGFloat = 0; var maxTilt: CGFloat = 0; var spread: CGFloat = 0; var settle = 0.0 }
        func sample(_ label: String, _ frames: Int, shots: Bool = true, each: ((Int) -> Void)? = nil) -> Run {
            var r = Run()
            for f in 0..<frames {
                each?(f)
                for _ in 0..<4 { step(1.0 / 120) }
                let m = home.physicsSample()
                r.maxGap = max(r.maxGap, m.maxGapRatio); r.minGap = min(r.minGap, m.minGapRatio)
                r.maxOffset = max(r.maxOffset, m.maxOffset); r.maxTilt = max(r.maxTilt, m.maxTilt)
                r.spread = max(r.spread, m.tiltSpread)
                worstOverlap = max(worstOverlap, m.worstOverlap)
                if m.deformed { deformed = true }
                if m.moving { r.settle = Double(f + 1) / 30 }
                if ProcessInfo.processInfo.environment["VITA_TRACE"] != nil { print(label, f, String(format: "off=%.4f tilt=%.2f", home.snapper.offset, m.maxTilt)) }
                if shots && f % 2 == 0 { physShot(String(format: "%@-%02d", label, f)) }
            }
            return r
        }
        func report(_ name: String, _ r: Run) {
            print(String(format: "%@: balls ≤ %.1f pt off their slot, tilt up to %.1f°, %.1f° out of step, row gaps %.2f×–%.2f×, still by %.2f s",
                         name, r.maxOffset, r.maxTilt, r.spread, r.minGap, r.maxGap, r.settle))
        }
        home.goToPage(0); step(1.5)

        home.step(+1)
        let pc = sample("pagechange", 48); report("page change (wheel / key)", pc)

        home.snapper.trackBegan(time: now)
        let flick = sample("flick", 36, each: { f in
            if f < 3 { home.snapper.trackChanged(deltaPages: -0.08, time: now) }
            if f == 3 { home.snapper.trackEnded(time: now) }
        })
        report("trackpad flick back", flick)

        home.snapper.trackBegan(time: now)
        let rubber = sample("rubber", 36, each: { f in
            if f < 10 { home.snapper.trackChanged(deltaPages: -0.08, time: now) }
            if f == 10 { home.snapper.trackEnded(time: now) }
        })
        report("rubber band past page 1", rubber)

        let rowY = home.slotCenter(4)!.y
        let brush = sample("brush", 24, each: { f in
            if f < 6 {
                let x0 = size.width * 0.15 + CGFloat(f) * size.width * 0.12
                home.mouseMoved(with: event(.mouseMoved, CGPoint(x: x0, y: rowY + CGFloat(f % 2) * 20)))
            }
        })
        report("pointer brushing a row", brush)

        let dragName = home.nodes[5].app.name
        let dFrom = home.bubble(named: dragName)!.center, dTo = home.slotCenter(7)!
        home.mouseDown(with: event(.leftMouseDown, dFrom))
        let drag = sample("drag", 40, each: { f in
            if f < 14 {
                let t = CGFloat(f + 1) / 14
                home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: dFrom.x + (dTo.x - dFrom.x) * t, y: dFrom.y + (dTo.y - dFrom.y) * t + sin(t * .pi) * 60)))
            }
            if f == 18 { home.mouseUp(with: event(.leftMouseUp, dTo)) }
        })
        report("drag to reorder", drag)
        print(String(format: "worst overlap between two balls: %.1f pt; any shape change: %@", worstOverlap, deformed ? "yes" : "no"))

        // Cost of the physics update (no drawing) during page changes.
        home.goToPage(0); step(1.5)
        let t0c = CACurrentMediaTime()
        for _ in 0..<3 { home.step(+1); step(0.8) }
        let perFrame = (CACurrentMediaTime() - t0c) / (3 * 0.8 * 120) * 1000
        print(String(format: "frame update during page changes: %.3f ms a frame (budget 8.3 ms at 120 Hz)", perFrame))

        check("balls never change shape (rigid, no jelly)", !deformed)
        check("balls never overlap more than 2 pt (except the one being dragged)", worstOverlap <= 2)
        check("page change: page moves as one sheet (balls ≤ 1 pt off their slot)", pc.maxOffset <= 1 && flick.maxOffset <= 1 && rubber.maxOffset <= 1)
        check("page change: discs tip in place like the reference (30°–42°)", pc.maxTilt >= 30 && pc.maxTilt <= 42 && rubber.maxTilt >= 30 && rubber.maxTilt <= 42)
        check("page change: balls swing out of step (≥ 0.5°)", pc.spread >= 0.5)
        check("page change: still within ~1.7 s (swings under 8° are invisible, as in the reference)", pc.settle <= 1.7)
        check("pointer brush rocks balls in place (≥ 2°)", brush.maxTilt >= 2 && brush.maxOffset <= 1)
        check("drag reorders \(dragName)", home.nodes.firstIndex { $0.app.name == dragName } == 7)
        check("physics update fits a 120 Hz frame with room to spare (< 1 ms)", perFrame < 1)

        // Idle bob: Core Animation only runs for windows on screen, so here we check that every
        // ball carries the bob with the measured size and its own phase; `--send bench` measures
        // the motion on screen.
        home.prepareForShow(); step(0.5)
        let bobs = home.nodes.prefix(22).compactMap { $0.container.animation(forKey: "bob") as? CABasicAnimation }
        let amps = bobs.compactMap { ($0.toValue as? CGFloat) }
        let begins = Set(bobs.map { ($0.beginTime * 100).rounded() })
        let halves = bobs.map(\.duration)
        print(String(format: "idle bob: %d of 22 balls, ±%.1f px (diameter %.0f), half-cycle %.1f–%.1f s, %d different phases",
                     bobs.count, amps.max() ?? 0, home.diameter, halves.min() ?? 0, halves.max() ?? 0, begins.count))
        check("every ball bobs at rest, vertically, ±3.1% of its diameter, 4–6 s a cycle, own phase",
              bobs.count == 22 && bobs.allSatisfy { $0.keyPath == "position.y" && $0.isAdditive && $0.repeatCount == .infinity && $0.autoreverses }
              && abs((amps.max() ?? 0) / home.diameter - 0.031) < 0.002 && (halves.min() ?? 0) >= 2 && (halves.max() ?? 0) <= 3 && begins.count >= 20)

        // Wallpapers. The wave is drawn by Metal, which layer.render(in:) can't capture, so it is
        // rendered off screen here; frames go to <out>/xmb.
        do {
            let xmb = out.appendingPathComponent("xmb")
            try? FileManager.default.createDirectory(at: xmb, withIntermediateDirectories: true)
            func save(_ img: CGImage?, _ name: String) {
                guard let img else { return }
                try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                    .write(to: xmb.appendingPathComponent(name + ".png"))
            }
            func mean(_ img: CGImage?) -> [Double] {
                guard let img, let ctx = CGContext(data: nil, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 128,
                                                   space: CGColorSpace.sRGBSpace,
                                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [0, 0, 0] }
                ctx.interpolationQuality = .medium
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: 32, height: 18))
                let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
                var m = [0.0, 0.0, 0.0]
                for i in 0..<(32 * 18) { for c in 0..<3 { m[c] += Double(p[i * 4 + c]) / Double(32 * 18) } }
                return m
            }
            let w = Int(size.width), h = Int(size.height)
            let w0 = w, h0 = h
            let t0 = CACurrentMediaTime()
            let p1 = home.wallpaperImage(.named("wave"), width: w, height: h, offset: 0, time: 20)
            let gpuMs = (CACurrentMediaTime() - t0) * 1000
            let half = home.wallpaperImage(.named("wave"), width: w, height: h, offset: 0.5, time: 20)
            let p2 = home.wallpaperImage(.named("wave"), width: w, height: h, offset: 1, time: 20)
            let later = home.wallpaperImage(.named("wave"), width: w, height: h, offset: 0, time: 21)
            save(p1, "wave-page1"); save(half, "wave-page1to2-halfway"); save(p2, "wave-page2"); save(later, "wave-page1-1s-later")
            for k in 0..<12 { save(home.wallpaperImage(.named("wave"), width: 480, height: 270, offset: 0, time: 20, tone: k), String(format: "tone-%02d", k + 1)) }
            let m1 = mean(p1), mh = mean(half), m2 = mean(p2), ml = mean(later)
            print(String(format: "wave: page 1 rgb %.0f %.0f %.0f, halfway %.0f %.0f %.0f, page 2 %.0f %.0f %.0f; first frame %.1f ms",
                         m1[0], m1[1], m1[2], mh[0], mh[1], mh[2], m2[0], m2[1], m2[2], gpuMs))
            check("wave shader compiles and draws a frame", p1 != nil && m1.reduce(0, +) > 30)
            check("wave colour follows the scroll: halfway between pages is between their colours",
                  (0..<3).allSatisfy { mh[$0] >= min(m1[$0], m2[$0]) - 2 && mh[$0] <= max(m1[$0], m2[$0]) + 2 }
                  && (0..<3).contains { abs(m1[$0] - m2[$0]) > 10 })
            let moved: Bool = {
                guard let a = p1?.dataProvider?.data as Data?, let b = later?.dataProvider?.data as Data?, a.count == b.count else { return false }
                var diff = 0
                a.withUnsafeBytes { pa in b.withUnsafeBytes { pb in
                    for i in stride(from: 0, to: a.count, by: 97) where abs(Int(pa[i]) - Int(pb[i])) > 6 { diff += 1 }
                } }
                return diff > 50
            }()
            check("wave drifts over time", moved && abs(ml[2] - m1[2]) < 6)

            // Every built-in shader wallpaper draws, and each looks different.
            func small(_ img: CGImage?) -> [Double] {
                guard let img, let ctx = CGContext(data: nil, width: 32, height: 18, bitsPerComponent: 8, bytesPerRow: 128,
                                                   space: CGColorSpace.sRGBSpace,
                                                   bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
                ctx.interpolationQuality = .medium
                ctx.draw(img, in: CGRect(x: 0, y: 0, width: 32, height: 18))
                let p = ctx.data!.assumingMemoryBound(to: UInt8.self)
                return (0..<(32 * 18 * 4)).filter { $0 % 4 != 3 }.map { Double(p[$0]) }
            }
            var means: [String: [Double]] = [:]
            let oneOfEachLook: Set<String> = ["wave", "waveBlue", "waveNight", "softLight", "liquid", "facets", "aurora", "plainDark", "solid03"]
            for w in Wallpaper.all where oneOfEachLook.contains(w.id) {
                guard case .shader = w.kind else { continue }
                let img = home.wallpaperImage(w, width: w.animated ? w0 / 2 : w0, height: w.animated ? h0 / 2 : h0, offset: 0, time: 20)
                save(img, "wallpaper-" + w.id)
                means[w.id] = small(img)
                if w.animated {
                    let a = home.wallpaperImage(w, width: 160, height: 90, offset: 0, time: 20)
                    let b = home.wallpaperImage(w, width: 160, height: 90, offset: 0, time: 24)
                    let da = a?.dataProvider?.data as Data?, db = b?.dataProvider?.data as Data?
                    var diff = 0
                    if let da, let db, da.count == db.count {
                        da.withUnsafeBytes { pa in db.withUnsafeBytes { pb in
                            for i in 0..<da.count where abs(Int(pa[i]) - Int(pb[i])) > 3 { diff += 1 }
                        } }
                    }
                    check("\(w.name) moves over time", diff > 200)
                }
            }
            // A gallery for the report: each wallpaper in a page colour, at 960×540.
            let gallery = out.appendingPathComponent("gallery")
            try? FileManager.default.createDirectory(at: gallery, withIntermediateDirectories: true)
            for (k, w) in Wallpaper.all.enumerated() {
                guard case .shader = w.kind else { continue }
                let img = home.wallpaperImage(w, width: 960, height: 540, offset: 0, time: 30, tone: w.followsPage ? [1, 3, 6, 5, 7, 2, 4, 9, 10][k % 9] : nil)
                if let img { try? NSBitmapImageRep(cgImage: img).representation(using: .png, properties: [:])?
                    .write(to: gallery.appendingPathComponent("wallpaper-\(w.id).png")) }
            }
            let ids = means.keys.sorted()
            var closest = 999.0
            for (i, a) in ids.enumerated() { for b in ids[(i + 1)...] {
                let d = zip(means[a]!, means[b]!).map { abs($0 - $1) }.reduce(0, +) / Double(max(1, means[a]!.count))
                if a == "wave" && b == "waveBlue" || a == "waveBlue" && b == "wave" { continue }
                closest = min(closest, d)
            } }
            print(String(format: "%d shader wallpapers; closest pair differs by %.1f a pixel channel on average", means.count, closest))
            check("9 different-looking built-in wallpapers draw a picture and look different from each other",
                  means.count >= 9 && means.values.allSatisfy { $0.reduce(0, +) / Double(max(1, $0.count)) > 8 } && closest > 8)

            // Folder wallpapers: page N shows image N; between pages the next image fades in.
            // Launcher screenshots on the wave: the wave frame underneath, the layers on top.
            func xmbShot(_ name: String) {
                guard let rep = home.bitmapImageRepForCachingDisplay(in: home.bounds) else { return }
                let cg = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
                let px = CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
                if let wave = home.wallpaperImage(home.wallpaper, width: Int(px.width), height: Int(px.height), offset: home.snapper.offset, time: 20 + now - 1000) {
                    cg.draw(wave, in: CGRect(x: 0, y: 0, width: size.width, height: size.height))
                }
                let bg = home.layer?.backgroundColor
                home.layer?.backgroundColor = nil
                cg.translateBy(x: 0, y: size.height)
                cg.scaleBy(x: 1, y: -1)
                home.layer?.render(in: cg)
                home.layer?.backgroundColor = bg
                try? rep.representation(using: .png, properties: [:])?.write(to: xmb.appendingPathComponent(name + ".png"))
            }
            home.wallpaper = .named("wave")
            home.goToPage(0); step(1.5); xmbShot("launcher-page1")
            home.goToPage(1); step(0.1); xmbShot("launcher-mid-swipe")
            step(1.5); xmbShot("launcher-page2")
            for id in ["softLight", "liquid", "waveNight"] {
                home.wallpaper = .named(id); step(0.1); xmbShot("launcher-" + id)
            }
            home.wallpaper = .named("wave")

            home.setWallpaperImages([Self.solid(0.8, 0.2, 0.2), Self.solid(0.2, 0.3, 0.8), Self.solid(0.2, 0.7, 0.3)])
            home.wallpaper = .named("custom")
            home.goToPage(0); step(1.5)
            home.goToPage(1); step(0.06)
            let o = home.snapper.offset
            let dbg = home.wallpaperDebug
            shot("xmb/folder-mid-swipe")
            check(String(format: "own wallpapers: mid-swipe (offset %.2f) the next image is %.0f%% faded in", o, dbg.bOpacity * 100),
                  dbg.a == "c:0" && dbg.b == "c:1" && dbg.bShown && o > 0.05 && o < 0.95 && abs(Double(dbg.bOpacity) - o) < 0.01)
            step(1.5)
            check("own wallpapers: page 2 shows image 2", home.wallpaperDebug.a == "c:1")
            home.setWallpaperImages([])
            check("a folder with no images falls back to the wave", home.wallpaperDebug.a == "s:wave")
            home.wallpaper = .named("vitaSky")
            home.goToPage(0); step(1.5)
        }

        // Edit mode, like the Vita: hold an icon 0.5 s; the page shrinks into a card, icons wobble.
        do {
            try? FileManager.default.createDirectory(at: out.appendingPathComponent("edit"), withIntermediateDirectories: true)
            home.wallpaper = .named("wave")
            home.goToPage(0); step(1.2)
            var editEvents: [Bool] = []
            home.onEditingChanged = { editEvents.append($0) }
            launched.removeAll()
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            func view(_ c: CGPoint) -> CGPoint {            // scene point -> where it shows in edit mode
                let card = home.editCard, k = card.width / size.width
                return CGPoint(x: card.midX + (c.x - mid.x) * k, y: card.midY + (c.y - mid.y) * k)
            }
            let name2 = home.nodes[2].app.name
            let c0 = home.bubble(named: name2)!.center
            home.mouseDown(with: event(.leftMouseDown, c0)); step(0.3)
            check("a 0.3 s press is not a long press", !home.isEditing)
            step(0.25)
            check("holding an icon 0.5 s enters edit mode", home.isEditing && editEvents == [true])
            dumpMotion("edit")
            home.mouseUp(with: event(.leftMouseUp, c0)); step(0.5)
            check("the long press doesn't open the app", launched.isEmpty)
            shot("edit/01-edit-mode")
            if topInset > 0 {
                let card = home.editCard
                check("edit card sits below the camera housing (top \(Int(card.minY)) > \(Int(topInset)))", card.minY > topInset)
                let topRow = home.nodes.prefix(4).map { view($0.container.position).y }.min() ?? 0
                check("edit-mode top row clears the housing", topRow - home.diameter * card.width / size.width / 2 > topInset)
            }
            let wob = home.nodes.prefix(22).filter { $0.ball.animation(forKey: "wobble") != nil }.count
            check("in edit mode the icons wobble (\(wob) of 22)", wob == 22)
            let v2 = view(home.bubble(named: name2)!.center)
            home.mouseDown(with: event(.leftMouseDown, v2)); step(0.05)
            home.mouseUp(with: event(.leftMouseUp, v2)); step(0.2)
            check("in edit mode a click on an icon doesn't open it", launched.isEmpty && home.isEditing)

            // + adds an empty page after this one; give it its own wallpaper.
            let before = home.pageCount
            home.addPage(); step(1.2)
            check("+ adds an empty page after the current one", home.pageCount == before + 1 && home.currentPage == 1 && home.isPageEmpty(1))
            home.setWallpaper("aurora", forPage: 1)
            home.goToPage(0); step(1.2)
            home.goToPage(1); step(0.06)
            let o = home.snapper.offset
            let dbg = home.wallpaperDebug
            shot("edit/02-page-wallpaper-crossfade")
            check(String(format: "pages with different wallpapers cross-fade (offset %.2f: Aurora %.0f%% in)", o, dbg.bOpacity * 100),
                  dbg.a == "s:wave" && dbg.b == "s:aurora" && dbg.bShown && abs(Double(dbg.bOpacity) - o) < 0.01)
            step(1.2)
            check("the new page shows its own wallpaper", home.wallpaperDebug.a == "s:aurora")

            // Drag an icon from page 1 onto the empty page.
            home.goToPage(0); step(1.2)
            let first = home.nodes[0].app.name
            let src = view(home.bubble(named: first)!.center)
            home.mouseDown(with: event(.leftMouseDown, src)); step(0.05)
            home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: src.x + 30, y: src.y + 10))); step(0.05)
            home.goToPage(1); step(1.0)
            let slot0 = view(home.slotCenter(0)!)
            for k in 1...10 {
                home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: src.x + (slot0.x - src.x) * CGFloat(k) / 10, y: src.y + (slot0.y - src.y) * CGFloat(k) / 10)))
                step(1.0 / 60)
            }
            step(0.1)
            home.mouseUp(with: event(.leftMouseUp, slot0)); step(0.6)
            shot("edit/03-moved-to-new-page")
            check("dragging an icon onto the empty page moves it there (\(home.pages.sizes))",
                  home.pages.sizes.count == before + 1 && home.pages.sizes[1] == 1 && home.pageOf(index: home.nodes.firstIndex { $0.app.name == first }!) == 1)
            check("a page with apps can't be deleted", !home.deletePage(1))
            home.addPage(); step(0.6)
            let n = home.pageCount
            check("an empty page can be deleted", home.deletePage(home.currentPage) && home.pageCount == n - 1)
            let esc = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: now, windowNumber: win.windowNumber,
                                       context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53)!
            home.keyDown(with: esc); step(0.5)
            check("Esc leaves edit mode", !home.isEditing && editEvents == [true, false])
            // A long press on empty space works too, and a click on empty space leaves.
            let empty = CGPoint(x: size.width * 0.5, y: size.height * 0.97)
            home.mouseDown(with: event(.leftMouseDown, empty)); step(0.6)
            home.mouseUp(with: event(.leftMouseUp, empty)); step(0.3)
            check("holding empty space enters edit mode", home.isEditing)
            home.mouseDown(with: event(.leftMouseDown, empty)); step(0.05)
            home.mouseUp(with: event(.leftMouseUp, empty)); step(0.4)
            check("a click on empty space leaves edit mode", !home.isEditing)
        }

        // Edge cases (engineering pass).
        do {
            home.setEditing(false, animated: false)
            home.prepareForShow(); home.goToPage(0); step(1.2)
            func key(_ code: UInt16) {
                home.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: now,
                                                    windowNumber: win.windowNumber, context: nil, characters: "",
                                                    charactersIgnoringModifiers: "", isARepeat: false, keyCode: code)!)
            }
            // Hiding mid-drag keeps (and saves) the new order.
            reordered = false
            let dn = home.nodes[1].app.name
            let a = home.bubble(named: dn)!.center, b = home.slotCenter(4)!
            home.mouseDown(with: event(.leftMouseDown, a))
            for k in 1...20 {
                let t = CGFloat(k) / 20
                home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
                step(1.0 / 60)
            }
            home.stop()
            check("hiding the launcher mid-drag saves the new order", reordered && home.debugState.contains("dragging=-")
                  && home.nodes.firstIndex { $0.app.name == dn } == 4)
            home.prepareForShow(); step(1.0)

            // Reduce Motion switched on and off while the launcher is open.
            func bobs() -> Int { home.nodes.prefix(22).filter { $0.container.animation(forKey: "bob") != nil }.count }
            func wobbles() -> Int { home.nodes.prefix(22).filter { $0.ball.animation(forKey: "wobble") != nil }.count }
            let bob0 = bobs()
            home.reduceMotion = true
            let bob1 = bobs()
            home.reduceMotion = false
            let bob2 = bobs()
            check("Reduce Motion switched on live stops the idle bob, and off starts it (\(bob0)→\(bob1)→\(bob2))", bob0 == 22 && bob1 == 0 && bob2 == 22)
            home.setEditing(true, animated: false)
            let w0 = wobbles(); home.reduceMotion = true; let w1 = wobbles(); home.reduceMotion = false; let w2 = wobbles()
            check("Reduce Motion switched live stops and restarts the edit-mode wobble (\(w0)→\(w1)→\(w2))", w0 == 22 && w1 == 0 && w2 == 22)
            home.setEditing(false, animated: false)

            // The arrow keys on an empty page go to the next app, not back to the first page.
            home.goToPage(0); step(1.0)
            home.addPage(); step(1.0)                       // empty page 2, apps continue on page 3
            key(124); step(1.0)
            check("right arrow on an empty page focuses the next page's first app (page \(home.currentPage + 1))", home.currentPage == 2)
            home.goToPage(1); step(1.0)
            check("the empty page can be deleted again", home.deletePage(1))
            home.goToPage(0); step(1.0)
            key(53); step(0.2)

            // An app on page 1 is uninstalled: later pages keep their apps.
            let p2first = home.nodes[home.pages.range(1).lowerBound].app.name
            var fewer = home.apps
            fewer.remove(at: 3)
            home.setApps(fewer); step(0.5)
            check("uninstalling an app on page 1 doesn't shift page 2 (\(home.pages.sizes))",
                  home.nodes[home.pages.range(1).lowerBound].app.name == p2first)

            // A folder of own wallpapers decodes only the images near the page showing.
            let dir = FileManager.default.temporaryDirectory.appendingPathComponent("vita-folder-check")
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            var urls: [URL] = []
            for k in 0..<8 {
                let u = dir.appendingPathComponent(String(format: "%02d.png", k))
                try? NSBitmapImageRep(cgImage: Self.solid(CGFloat(k) / 8, 0.3, 0.5)).representation(using: .png, properties: [:])?.write(to: u)
                urls.append(u)
            }
            let folder = FolderImages(urls: urls, maxPixels: 400)
            folder.want([0, 1])
            let until = Date().addingTimeInterval(5)
            while (folder.image(0) == nil || folder.image(1) == nil) && Date() < until { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
            let loaded = (0..<8).filter { folder.image($0) != nil }
            folder.want([5])
            check("a wallpaper folder decodes only the images it needs (\(loaded)) and drops the rest", loaded == [0, 1] && folder.image(0) == nil)
        }

        // The edit-mode picker sheet, drawn off screen for the record.
        do {
            let state = EditState()
            state.editing = true; state.pickerOpen = true; state.page = 1; state.pageCount = 4; state.pageWallpaperID = "wave05"
            let settings = LauncherSettings()
            let v = NSHostingView(rootView: PagePicker(state: state, settings: settings, select: { _ in }, useOnAllPages: {},
                                                       choosePhoto: {}, close: {}))
            v.frame = CGRect(x: 0, y: 0, width: 980, height: 400)
            let w2 = NSWindow(contentRect: v.frame, styleMask: .borderless, backing: .buffered, defer: false)
            w2.contentView = v
            w2.backgroundColor = NSColor(srgbRed: 0.12, green: 0.13, blue: 0.18, alpha: 1)
            v.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            if let rep = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                v.cacheDisplay(in: v.bounds, to: rep)
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("edit/picker-sheet.png"))
            }
        }

        // Type to find: keys through the real key path, results, Backspace, Esc twice, Return.
        do {
            try? FileManager.default.createDirectory(at: out.appendingPathComponent("search"), withIntermediateDirectories: true)
            var dismissed = 0
            home.onDismiss = { dismissed += 1 }
            launched.removeAll()
            func key(_ chars: String, _ code: UInt16 = 0) {
                for t in [NSEvent.EventType.keyDown, .keyUp] {
                    let e = NSEvent.keyEvent(with: t, location: .zero, modifierFlags: [], timestamp: now, windowNumber: win.windowNumber,
                                             context: nil, characters: chars, charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!
                    if t == .keyDown { home.keyDown(with: e) }
                }
            }
            home.prepareForShow(); step(1.0)
            home.goToPage(1); step(1.0)
            let order0 = home.appOrder, walls0 = (0..<home.pageCount).map { home.wallpaperID(forPage: $0) }
            let calcName = home.nodes.first { $0.app.name.hasPrefix("Calculator") }?.app.name ?? "Calculator"
            var keyMs: [Double] = []
            for ch in "calc" {
                let t = CACurrentMediaTime(); key(String(ch)); keyMs.append((CACurrentMediaTime() - t) * 1000)
                step(0.02)
            }
            if !home.isSearching { home.setSearch("calc") }      // no input context off screen
            check("typing starts a search with no field (\(home.searchText))", home.isSearching && home.searchText == "calc")
            check("best match first and focused: \(home.searchResultNames.prefix(3))", home.searchResultNames.first == calcName && home.focusedName == calcName)
            check("results on one page, from slot 1", home.currentPage == 0 && home.pageCount == 1)
            check("the other apps fade out (\(home.hiddenBySearch) of \(home.nodes.count - home.searchResultNames.count))",
                  home.hiddenBySearch == home.nodes.count - home.searchResultNames.count)
            check("page dots hidden while searching", home.dotsHidden)
            step(0.8)
            shot("search/01-calc")
            let c = home.bubble(named: calcName)!.center, slot0 = home.slotCenter(0)!
            check("the best match glides into the first slot", hypot(c.x - slot0.x, c.y - slot0.y) < 1)
            check("the page's wallpaper stays (\(home.wallpaperShownKey))", home.wallpaperShownKey == home.wallpaperKey(forPage: 1))
            key("", 51); step(0.6)
            check("Backspace takes a letter off (\(home.searchText): \(home.searchResultNames.prefix(3)))",
                  home.searchText == "cal" && home.searchResultNames.contains { $0.hasPrefix("Calendar") })
            key("\u{1B}", 53); step(0.8)
            shot("search/02-cleared")
            check("Esc clears the search, launcher stays", !home.isSearching && dismissed == 0 && home.searchText.isEmpty)
            check("back on the page searched from, same order", home.currentPage == 1 && home.appOrder == order0)
            check("page wallpapers untouched", (0..<home.pageCount).map { home.wallpaperID(forPage: $0) } == walls0)
            let settled = home.nodes.indices.filter { home.pages.page(of: $0) == 1 }.allSatisfy {
                let n = home.nodes[$0], t = home.centers[n.slot]; return hypot(n.pos.x - t.x, n.pos.y - t.y) < 1 && n.container.opacity == 1
            }
            check("every app back in its slot, visible", settled)
            check("page dots back", !home.dotsHidden)
            key("\u{1B}", 53)
            check("a second Esc closes the launcher", dismissed == 1)
            home.setSearch("zzqxj"); step(0.4)
            check("no match: nothing but the wallpaper", home.searchResultNames.isEmpty && home.hiddenBySearch == home.nodes.count && home.focusedName == nil)
            key("\r", 36)
            check("Return with no match does nothing", launched.isEmpty)
            home.setSearch("calc"); step(0.4)
            key("\r", 36); step(0.1)
            check("Return opens the best match", launched == [calcName])
            home.prepareForShow(); step(1.0)
            check("opening the launcher again starts without a search", !home.isSearching && home.appOrder == order0)
            // Cost: ranking every app, and the whole keystroke (rank + arrange), main thread.
            var rankMs: [Double] = [], allMs: [Double] = []
            let keys = home.nodes.map { HomeView.searchKey(for: $0.app) }
            for q in ["a", "ca", "cal", "s", "sy", "sys", "te", "ter", "x", "pr"] {
                var t = CACurrentMediaTime(); _ = AppSearch.search(q, keys: keys, opens: []); rankMs.append((CACurrentMediaTime() - t) * 1000)
                t = CACurrentMediaTime(); home.setSearch(q); allMs.append((CACurrentMediaTime() - t) * 1000)
            }
            home.endSearch(animated: false)
            let r = rankMs.sorted(), k = allMs.sorted()
            print(String(format: "search: rank %.3f ms median / %.3f max over %d apps; keystroke (rank + arrange) %.2f ms median / %.2f max; real key path %@",
                         r[r.count / 2], r.last!, keys.count, k[k.count / 2], k.last!, keyMs.map { String(format: "%.2f", $0) }.joined(separator: ",")))
            check("ranking every app takes under 1 ms (\(String(format: "%.3f", r.last!)) ms)", r.last! < 1)
            home.onDismiss = nil
        }

        // Folders: made by holding an app over another in edit mode, opened into a frosted
        // card, apps dragged in, out and around, keys, search, renaming, saving.
        do {
            try? FileManager.default.createDirectory(at: out.appendingPathComponent("folders"), withIntermediateDirectories: true)
            home.endSearch(animated: false)
            home.setEditing(false, animated: false)
            home.prepareForShow(); home.goToPage(0); step(1.2)
            let allApps = home.apps.filter { !$0.isFolder }
            home.setLibrary(all: allApps, top: allApps.map(\.path), folders: FolderSet())
            var saved: [FolderSet] = []
            home.onFoldersChanged = { saved.append($0) }
            var openMs: [Double] = []
            home.onFolderTiming = { openMs.append($0) }
            func fkey(_ code: UInt16, _ chars: String = "") {
                home.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: now,
                                                    windowNumber: win.windowNumber, context: nil, characters: chars,
                                                    charactersIgnoringModifiers: chars, isARepeat: false, keyCode: code)!)
            }
            let mid = CGPoint(x: size.width / 2, y: size.height / 2)
            func view(_ c: CGPoint) -> CGPoint {            // scene point -> where it shows (edit mode shrinks the scene)
                guard home.isEditing else { return c }
                let card = home.editCard, k = card.width / size.width
                return CGPoint(x: card.midX + (c.x - mid.x) * k, y: card.midY + (c.y - mid.y) * k)
            }
            func center(_ i: Int) -> CGPoint {
                let n = home.nodes[i]
                return view(CGPoint(x: n.pos.x, y: n.pos.y + (CGFloat(n.page) - CGFloat(home.snapper.offset)) * size.height))
            }
            /// Presses at `a`, drags to `b` over 12 frames, then keeps the pointer there for `hold` s.
            func drag(_ a: CGPoint, _ b: CGPoint, hold: Double) {
                home.mouseDown(with: event(.leftMouseDown, a)); step(0.05)
                for k in 1...12 {
                    let t = CGFloat(k) / 12
                    home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)))
                    step(1.0 / 60)
                }
                var t = 0.0
                while t < hold { home.mouseDragged(with: event(.leftMouseDragged, b)); step(1.0 / 60); t += 1.0 / 60 }
            }
            home.setEditing(true, animated: false); step(0.4)
            let count0 = home.nodes.count, size0 = home.pages.sizes[0]
            let a0 = home.nodes[0].app, a1 = home.nodes[1].app, a2 = home.nodes[2].app
            drag(center(1), center(0), hold: 0.25)
            check("holding an app over another for 0.25 s: no folder yet, nothing moves", !home.mergeArmed && home.nodes[0].app == a0 && home.nodes[1].app == a1)
            var t = 0.25
            while t < 0.5 { home.mouseDragged(with: event(.leftMouseDragged, center(0))); step(1.0 / 60); t += 1.0 / 60 }
            check(String(format: "after 0.4 s the target grows (hover %.2f) and a glass ring shows", home.nodes[0].hover),
                  home.mergeArmed && home.nodes[0].hover > 0.8)
            shot("folders/01-merge-ring")
            home.mouseUp(with: event(.leftMouseUp, center(0))); step(0.5)
            let f0 = home.nodes[0].app
            check("letting go makes a folder in the target's place (\(f0.name): \(f0.members.map(\.name)))",
                  f0.isFolder && f0.members.map(\.path) == [a0.path, a1.path] && home.nodes.count == count0 - 1 && home.pages.sizes[0] == size0 - 1)
            check("the folder is named from the apps' category or \"Folder\" (\(f0.name))", !f0.name.isEmpty && home.nodes[0].label.contents != nil)
            check("the folder bubble shows its apps' icons", home.nodes[0].art.contents != nil)
            check("making it saves the folders", saved.last?.folders.count == 1)
            shot("folders/02-folder-bubble")
            // Another app into the folder.
            drag(center(1), center(0), hold: 0.55)
            home.mouseUp(with: event(.leftMouseUp, center(0))); step(0.5)
            check("an app dropped on a folder goes in (\(home.nodes[0].app.members.count) apps)",
                  home.nodes[0].app.members.map(\.path) == [a0.path, a1.path, a2.path] && home.nodes.count == count0 - 2)
            // A quick drop over a bubble still just reorders.
            let b1 = home.nodes[1].app, b2 = home.nodes[2].app
            drag(center(1), center(2), hold: 0.05)
            home.mouseUp(with: event(.leftMouseUp, center(2))); step(0.6)
            check("a quick drop over an app moves it there (no folder)", home.nodes[2].app == b1 && home.nodes[1].app == b2 && home.folders.folders.count == 1)
            home.setEditing(false, animated: false); step(0.5)

            // Open: click the folder.
            let fc = center(0)
            home.mouseDown(with: event(.leftMouseDown, fc)); step(0.03)
            home.mouseUp(with: event(.leftMouseUp, fc)); step(0.06)
            shot("folders/03-opening")
            step(0.5)
            shot("folders/04-open")
            if let panel = home.openPanel {
                let card = panel.cardFrame
                var rects: [CGRect] = []
                for (k, _) in panel.nodes.enumerated() {
                    let c = panel.slotCenter(k)
                    rects.append(CGRect(x: card.minX + c.x - panel.d / 2, y: card.minY + c.y - panel.d / 2, width: panel.d, height: panel.d))
                }
                let inside = rects.allSatisfy { card.contains($0) } && CGRect(origin: .zero, size: size).contains(card)
                var overlap = false
                for i in rects.indices { for j in rects.indices where j > i && rects[i].insetBy(dx: 1, dy: 1).intersects(rects[j]) { overlap = true } }
                print(String(format: "folder card %.0f×%.0f at (%.0f, %.0f), bubbles %.0f px, %d columns", card.width, card.height, card.minX, card.minY, panel.d, panel.cols))
                check("clicking the folder opens its card with its 3 apps, all inside, none overlapping", panel.nodes.count == 3 && inside && !overlap)
                check(String(format: "the folder's bubbles are the Vita's size (%.2f of the height), no smaller than the home bubbles", panel.d / size.height),
                      panel.d >= home.diameter - 0.5 && panel.d <= size.height * 0.191)
                check("the folder's name is centred near the top, above the apps", panel.title.contents != nil && abs(panel.nameRect.midX - size.width / 2) < 1
                      && panel.nameRect.maxY < panel.slotCenter(0).y - panel.d / 2)
                check("the apps fill the Vita's slots from the top left (rows of 3, 4, 3)",
                      abs(panel.slotCenter(0).y - panel.slotCenter(2).y) < 0.5 && panel.slotCenter(3).y > panel.slotCenter(2).y
                      && panel.slotCenter(3).x < panel.slotCenter(0).x && panel.slotCenter(0).x < size.width / 2)
                check("the ring is centred, 0.85 of the width (or 1.3 of the height) across", abs(panel.ringFrame.midX - size.width / 2) < 1
                      && abs(panel.ringFrame.width - max(size.width * 0.85, size.height * 1.3)) < 1)
                check("nothing dims the wallpaper; the home screen has zoomed away", home.stripState.opacity == 0 && home.stripState.scale > 1.4)
            } else { check("clicking the folder opens it", false) }
            // Keyboard: arrows and Return inside the folder.
            launched.removeAll()
            fkey(124); step(0.1); fkey(124); step(0.1)
            check("arrow keys move between the folder's apps (focus \(home.openPanel?.focus ?? -1))", home.openPanel?.focus == 1)
            fkey(36); step(0.4)
            check("Return opens the focused app from inside the folder (\(launched))", launched == [a1.name])
            home.prepareForShow(); step(1.0)
            check("showing the launcher again starts with the folder closed", home.openPanel == nil)
            func open() { home.openFolder(index: 0); step(0.5) }
            open(); fkey(53); step(0.4)
            check("Esc closes the folder", home.openPanel == nil)
            open(); home.mouseDown(with: event(.leftMouseDown, CGPoint(x: 8, y: size.height - 8))); home.mouseUp(with: event(.leftMouseUp, CGPoint(x: 8, y: size.height - 8))); step(0.4)
            check("a click outside closes the folder", home.openPanel == nil)
            open()
            if let panel = home.openPanel {
                let hp = CGPoint(x: panel.nameRect.maxX + panel.d, y: panel.nameRect.midY)
                home.mouseDown(with: event(.leftMouseDown, hp)); home.mouseUp(with: event(.leftMouseUp, hp)); step(0.4)
                check("a click beside the name does nothing (as on the Vita)", home.openPanel != nil)
                let bp = CGPoint(x: panel.backFrame.midX, y: panel.backFrame.midY)
                home.mouseDown(with: event(.leftMouseDown, bp)); home.mouseUp(with: event(.leftMouseUp, bp)); step(0.6)
                check("the back button (bottom left) closes the folder; the home screen is back in place",
                      home.openPanel == nil && home.stripState.opacity == 1 && abs(home.stripState.scale - 1) < 0.001)
            }
            open()
            if let panel = home.openPanel {
                let np = CGPoint(x: panel.cardFrame.minX + panel.nameRect.midX, y: panel.cardFrame.minY + panel.nameRect.midY)
                home.mouseDown(with: event(.leftMouseDown, np)); home.mouseUp(with: event(.leftMouseUp, np)); step(0.1)
                check("a click on the name edits it", home.isRenaming && home.openPanel != nil)
                home.renameOpenFolder("My Tools"); step(0.1)
                check("renaming updates the folder bubble and saves (\(home.nodes[0].app.name))",
                      home.nodes[0].app.name == "My Tools" && saved.last?.folders.first?.name == "My Tools" && saved.last?.folders.first?.renamed == true)
                fkey(53); step(0.4)
            }
            // Reorder inside: the first app dragged onto the third's place.
            open()
            if let panel = home.openPanel {
                let c0 = panel.slotCenter(0), c2 = panel.slotCenter(2)
                let p0 = CGPoint(x: panel.cardFrame.minX + c0.x, y: panel.cardFrame.minY + c0.y)
                let p2 = CGPoint(x: panel.cardFrame.minX + c2.x, y: panel.cardFrame.minY + c2.y)
                drag(p0, p2, hold: 0.2)
                home.mouseUp(with: event(.leftMouseUp, p2)); step(0.5)
                check("apps reorder inside the folder (\(home.folders.folders.first?.apps.map { ($0 as NSString).lastPathComponent } ?? []))",
                      home.folders.folders.first?.apps == [a1.path, a2.path, a0.path] && home.openPanel != nil)
                shot("folders/05-reordered")
                // Drag one out (onto the back button): the folder closes and the app follows the
                // pointer onto the home screen.
                let c1 = panel.slotCenter(0)
                let p1 = CGPoint(x: panel.cardFrame.minX + c1.x, y: panel.cardFrame.minY + c1.y)
                let bk = CGPoint(x: panel.backFrame.midX, y: panel.backFrame.midY)
                let away = CGPoint(x: home.slotCenter(5)!.x, y: home.slotCenter(5)!.y)
                home.mouseDown(with: event(.leftMouseDown, p1)); step(0.05)
                for k in 1...20 {
                    let t = CGFloat(k) / 20
                    home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: p1.x + (bk.x - p1.x) * t, y: p1.y + (bk.y - p1.y) * t)))
                    step(1.0 / 60)
                }
                for k in 1...10 {
                    let t = CGFloat(k) / 10
                    home.mouseDragged(with: event(.leftMouseDragged, CGPoint(x: bk.x + (away.x - bk.x) * t, y: bk.y + (away.y - bk.y) * t)))
                    step(1.0 / 60)
                }
                check("dragging an app onto the back button takes it out: the folder closes and the app follows the pointer",
                      home.openPanel == nil && home.debugState.contains("dragging=\(a1.name)"))
                for _ in 0..<20 { home.mouseDragged(with: event(.leftMouseDragged, away)); step(1.0 / 60) }
                home.mouseUp(with: event(.leftMouseUp, away)); step(0.6)
                check("…and lands on the home screen; the folder keeps 2 apps",
                      home.folders.folders.first?.apps == [a2.path, a0.path] && home.apps.contains { $0.path == a1.path } && home.nodes.count == count0 - 1)
            }
            // The next one out leaves one app: as on the Vita, a folder of one stays; taking the
            // last app out deletes the folder.
            func dragFirstOut(to slot: Int) {
                guard let panel = home.openPanel else { return }
                let c = panel.slotCenter(0)
                let p = CGPoint(x: panel.cardFrame.minX + c.x, y: panel.cardFrame.minY + c.y)
                let away = home.slotCenter(slot)!
                drag(p, CGPoint(x: panel.backFrame.midX, y: panel.backFrame.midY), hold: 0.05)
                for _ in 0..<12 { home.mouseDragged(with: event(.leftMouseDragged, away)); step(1.0 / 60) }
                for _ in 0..<18 { home.mouseDragged(with: event(.leftMouseDragged, away)); step(1.0 / 60) }
                home.mouseUp(with: event(.leftMouseUp, away)); step(0.6)
            }
            open(); dragFirstOut(to: 8)
            check("a folder of one app stays a folder (Vita)",
                  home.folders.folders.first?.apps == [a0.path] && home.apps.contains { $0.isFolder } && home.nodes.count == count0)
            if let fi = home.apps.firstIndex(where: { $0.isFolder }) { home.openFolder(index: fi); step(0.5) }
            home.setRunning([a0.path])
            dragFirstOut(to: 9)
            check("an app taken out of a folder shows that it is running",
                  home.nodes.first { $0.app.path == a0.path }.map { $0.running && !$0.dot.isHidden } ?? false)
            home.setRunning([])
            check("taking the last app out deletes the folder",
                  home.folders.folders.isEmpty && !home.apps.contains { $0.isFolder } && home.nodes.count == count0
                    && saved.last?.folders.isEmpty == true && Set(home.apps.map(\.path)).isSuperset(of: [a0.path, a1.path, a2.path]))
            // The Vita way: select an app in edit mode, Create Folder.
            home.setEditing(true, animated: false); step(0.3)
            let solo = home.nodes[3].app
            if let k = home.createFolder(fromIndex: 3) {
                check("Create Folder on a selected app makes a folder of it in its place",
                      home.nodes[3].app.path == k && home.nodes[3].app.members.map(\.path) == [solo.path] && home.nodes.count == count0)
            } else { check("Create Folder on a selected app", false) }
            // A full folder (10) takes no more: no ring, no drop.
            let fk = home.nodes[3].app.path
            let others = home.apps.filter { !$0.isFolder }.map(\.path)
            var fs = home.folders
            for p in others.suffix(9) { fs.add(p, to: fk) }
            home.setLibrary(all: allApps, top: home.apps.map(\.path).filter { !fs.members.contains($0) || FolderSet.isFolderKey($0) }, folders: fs)
            step(0.3)
            if let fi = home.apps.firstIndex(where: { $0.path == fk }),
               let ai = home.nodes.indices.first(where: { !home.nodes[$0].app.isFolder && home.pageOf(index: $0) == home.pageOf(index: fi) }) {
                drag(center(ai), center(fi), hold: 0.6)
                check("a full folder (10 apps) takes no more", !home.mergeArmed && home.folders.folder(key: fk)?.apps.count == 10)
                home.mouseUp(with: event(.leftMouseUp, center(fi))); step(0.6)
                check("…and dropping on it adds nothing", home.folders.folder(key: fk)?.apps.count == 10)
            }
            home.setEditing(false, animated: false); step(0.3)
            home.setLibrary(all: allApps, top: allApps.map(\.path), folders: FolderSet()); step(0.3)
            // Search finds apps inside folders.
            home.makeFolderOnPage(); step(0.4)
            let inside = home.nodes[0].app.members.last!
            let countF = home.nodes.count
            home.setSearch(String(inside.name.prefix(5))); step(0.4)
            check("typing finds an app inside a folder (\(inside.name) in \(home.searchResultNames.prefix(4)))", home.searchResultNames.contains(inside.name))
            fkey(53); step(0.4)
            check("ending the search leaves the home screen as it was", home.nodes.count == countF && !home.isSearching)
            // A folder found by search opens from the home screen, on its own page, in its own
            // bubble (indices into the results must not reach the folder code).
            let folder = home.nodes[0].app
            home.goToPage(1); step(0.8)
            home.setSearch(folder.name); step(0.4)
            fkey(36); step(0.5)
            check("Return on a folder found by search opens it from its page (\(home.openPanel?.entry.name ?? "-"))",
                  home.openPanel?.key == folder.path && !home.isSearching && home.currentPage == 0 && home.nodes.count == countF
                    && home.nodes[0].app.path == folder.path)
            fkey(53); step(0.5)
            check("…and closes back to the home screen as it was", home.openPanel == nil && home.nodes.count == countF && home.nodes[0].app.path == folder.path)
            home.setSearch("vita-fo"); step(0.4)
            check("a folder isn't found by its internal key (\(home.searchResultNames.prefix(3)))", !home.searchResultNames.contains(folder.name))
            fkey(53); step(0.4)
            // ⌘-digit with a folder open closes it, then pages.
            home.openFolder(index: 0); step(0.5)
            home.keyDown(with: NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0, windowNumber: 0,
                                                context: nil, characters: "2", charactersIgnoringModifiers: "2", isARepeat: false, keyCode: 19)!)
            step(0.8)
            check("⌘2 with a folder open closes it and goes to page 2", home.openPanel == nil && home.currentPage == 1)
            home.goToPage(0); step(0.8)
            // New Folder in edit mode; an empty one goes when edit mode ends.
            home.setEditing(true, animated: false); step(0.3)
            let nk = home.newFolder(); step(0.3)
            check("New Folder adds an empty folder to the page", home.apps.contains { $0.path == nk } && home.nodes.count == countF + 1)
            var extra = [nk]
            while home.pages.range(0).count < home.pages.perPage && extra.count < 40 { extra.append(home.newFolder()) }
            let nk2 = home.newFolder(); step(0.3); extra.append(nk2)
            check("New Folder on a full page stays on that page",
                  home.apps.firstIndex(where: { $0.path == nk2 }).map { home.pageOf(index: $0) == 0 } ?? false)
            if let i = home.apps.firstIndex(where: { $0.path == nk }) { home.openFolder(index: i); step(0.5); shot("folders/06-new-folder"); home.closePanel(animated: false) }
            home.setEditing(false, animated: false); step(0.3)
            check("an empty folder goes when edit mode ends", !home.apps.contains { extra.contains($0.path) } && home.nodes.count == countF)
            // Reduce Motion: a crossfade.
            home.reduceMotion = true
            home.openFolder(index: 0)
            check("Reduce Motion: the folder crossfades open (no zoom)",
                  home.openPanel?.root.animation(forKey: "open") != nil && home.openPanel?.card.animation(forKey: "open") == nil)
            step(0.4); home.closePanel(); step(0.4)
            home.reduceMotion = false
            // Saving: what was saved reads back the same.
            check("folders save and load unchanged", saved.last.map { FolderSet.decode($0.encoded()) == home.folders } ?? false)
            print("folder open, main thread ms: \(openMs.map { String(format: "%.1f", $0) })")
            home.onFoldersChanged = nil
            home.onFolderTiming = nil
            home.setLibrary(all: allApps, top: allApps.map(\.path), folders: FolderSet())
            home.goToPage(0); step(1.0)
        }

        // Pages with different wallpapers (Wave · May next to Aurora next to the sky): the
        // wallpaper must change smoothly while paging, both ways, dragged back and forth over a
        // page boundary and jumping pages, with no frame where a slot shows an old picture or
        // nothing (the flash, 闪屏). Each frame's composite is taken from what the layers hold;
        // a shader frame reaches its layer a frame after it is asked for, as on screen.
        do {
            home.endSearch(animated: false)
            if home.isEditing { home.setEditing(false, animated: false) }
            home.prepareForShow(); home.headlessShowing(true); step(1.0)
            while home.pageCount < 4 { home.addPage() }
            let n = home.pageCount
            let savedIDs = (0..<n).map { home.wallpaperID(forPage: $0) }, savedDefault = home.wallpaper
            home.wallpaper = .named("wave")
            var ids = Array(repeating: "", count: n)
            ids[0] = "wave05"; ids[1] = "aurora"; ids[2] = "vitaSky"
            home.setPageWallpaperIDs(ids)
            home.goToPage(0); step(1.5)
            func luma() -> Double { let c = home.wallpaperComposite(); return 0.2126 * c.r + 0.7152 * c.g + 0.0722 * c.b }
            var last = luma(), lastO = home.snapper.offset, worst = 0.0, worstAt = "", frames = 0, excess = 0.0
            var spread = 0.0
            var trace: [String] = []
            func run(_ label: String, _ count: Int, _ each: (Int) -> Void = { _ in }) {
                for k in 0..<count {
                    each(k); step(1.0 / 120)
                    let l = luma(), d = abs(l - last), o = home.snapper.offset
                    // Crossfading, the brightness can move by the page distance times the spread
                    // between the wallpapers (+ the animated ones' own motion); a flash moves it at once.
                    let allowed = abs(o - lastO) * spread * 1.2 + 0.01
                    excess = max(excess, d - allowed)
                    lastO = o
                    frames += 1
                    trace.append(String(format: "%@\t%d\t%.4f\t%.4f", label, k, home.snapper.offset, l))
                    if d > worst { worst = d; worstAt = String(format: "%@ frame %d, offset %.3f, %.3f → %.3f", label, k, home.snapper.offset, last, l) }
                    last = l
                }
            }
            let tones = (0..<3).map { p -> Double in home.goToPage(p); step(1.5); return luma() }
            spread = tones.max()! - tones.min()!
            home.goToPage(0); step(1.5); last = luma(); lastO = home.snapper.offset
            print(String(format: "wallpaper brightness: Wave · May %.3f, Aurora %.3f, Bubble Sky %.3f", tones[0], tones[1], tones[2]))
            home.goToPage(1); run("May→Aurora", 120)
            home.goToPage(0); run("Aurora→May", 120)
            home.goToPage(1); run("May→Aurora", 120)
            home.goToPage(2); run("Aurora→Sky", 120)
            home.goToPage(1); run("Sky→Aurora", 120)
            home.goToPage(3); run("Aurora→Wave", 120)
            home.goToPage(0); run("jump to May", 140)
            // A drag that wanders back and forth over the May/Aurora boundary, then lets go.
            home.goToPage(1); run("settle", 120)
            var tt = 2_000_000.0
            home.snapper.trackBegan(time: tt)
            let path = [-0.15, 0.1, -0.12, 0.08, -0.3, 0.25]
            for leg in path {
                let steps = 12
                run(String(format: "drag %+.2f", leg), steps) { _ in tt += 1.0 / 120; home.snapper.trackChanged(deltaPages: leg / Double(steps), time: tt) }
            }
            home.snapper.trackEnded(time: tt); run("release", 120)
            try? trace.joined(separator: "\n").write(to: out.appendingPathComponent("wallpaper-transition.tsv"), atomically: true, encoding: .utf8)
            print(String(format: "wallpaper transitions: %d frames, biggest brightness step %.4f (%@)", frames, worst, worstAt))
            check(String(format: "no flash between pages with different wallpapers (biggest step %.3f in a 1/120 s frame, never more than the scroll explains: %+.3f)", worst, excess), excess <= 0)
            // Picking a wallpaper: the very next frame shows the new one, never a blank or the old one.
            home.goToPage(0); step(1.5)
            var pickOK = true
            for id in ["vitaSky", "aurora", "plainDark", "wave05"] {
                home.setWallpaper(id, forPage: 0); step(1.0 / 120)
                let first = luma(); step(0.5); let settled = luma()
                if abs(first - settled) > 0.02 { pickOK = false; print(String(format: "  picking %@: first frame %.3f, then %.3f", id, first, settled)) }
            }
            check("picking a wallpaper shows it from the first frame (no blank frame)", pickOK)
            home.setPageWallpaperIDs(savedIDs); home.wallpaper = savedDefault
            home.goToPage(0); step(1.0)
            home.headlessShowing(false)
        }

        // With a camera housing: the edit screen with its controls, the housing drawn in black.
        if topInset > 0 {
            let homeTop = home.centers.map(\.y).min()! - home.diameter / 2
            check("home top row clears the housing (\(Int(homeTop)) > \(Int(topInset)))", homeTop > topInset)
            let root = LauncherRootView(home: home, settings: LauncherSettings())
            win.contentView = root
            root.frame = CGRect(origin: .zero, size: size)
            home.goToPage(0); step(1.2)
            home.setEditing(true, animated: false); step(0.5)
            root.layoutSubtreeIfNeeded()
            RunLoop.main.run(until: Date().addingTimeInterval(0.3))
            root.layoutSubtreeIfNeeded()
            if let rep = root.bitmapImageRepForCachingDisplay(in: root.bounds) {
                root.cacheDisplay(in: root.bounds, to: rep)
                let ctx = NSGraphicsContext(bitmapImageRep: rep)!
                let cg = ctx.cgContext
                cg.saveGState()
                cg.translateBy(x: 0, y: size.height); cg.scaleBy(x: 1, y: -1)
                home.layer?.render(in: cg)                     // layers (cacheDisplay skips them)
                cg.restoreGState()
                NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = ctx
                for v in root.subviews where v !== home && !v.isHidden {
                    if let r = v.bitmapImageRepForCachingDisplay(in: v.bounds) {
                        v.cacheDisplay(in: v.bounds, to: r)
                        r.draw(in: CGRect(x: v.frame.minX, y: size.height - v.frame.maxY, width: v.frame.width, height: v.frame.height))
                    }
                }
                NSGraphicsContext.restoreGraphicsState()
                cg.setFillColor(.black)
                let notch = CGRect(x: size.width / 2 - 93, y: size.height - topInset, width: 186, height: topInset)
                cg.addPath(CGPath(roundedRect: notch, cornerWidth: 10, cornerHeight: 10, transform: nil)); cg.fillPath()
                cg.fill(CGRect(x: notch.minX, y: size.height - 10, width: notch.width, height: 10))
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("edit/04-safe-area.png"))
            }
            let bar = root.subviews.filter { $0 !== home && !$0.isHidden }.map(\.frame.minY).min() ?? 0
            check("edit controls sit below the housing (top \(Int(bar)) ≥ \(Int(topInset)))", bar >= topInset)
            home.setEditing(false, animated: false)
        }

        if let d = try? JSONSerialization.data(withJSONObject: motion, options: [.prettyPrinted, .sortedKeys]) {
            try? d.write(to: out.appendingPathComponent("motion.json"))
        }
        print("state: \(home.debugState)")
        print("---\n\(pass) passed, \(fail) failed; frames in \(out.path)")
        return fail == 0 ? 0 : 1
    }

    /// A small image of one colour.
    static func solid(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> CGImage {
        let c = CGContext.bitmap(64, 36)!
        c.setFillColor(CGColor(srgbRed: r, green: g, blue: b, alpha: 1)); c.fill(CGRect(x: 0, y: 0, width: 64, height: 36))
        return c.makeImage()!
    }

}
