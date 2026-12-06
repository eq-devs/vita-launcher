import XCTest
@testable import VitaCore

final class GridLayoutTests: XCTestCase {
    func testClassicMatchesTheVideo() {
        let g = GridLayout(density: .classic)
        XCTAssertEqual(g.rows, [4, 5, 4, 5, 4])
        XCTAssertEqual(g.perPage, 22)
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(g.diameter(for: size), 116, accuracy: 0.01)
        let c = g.centers(for: size)
        XCTAssertEqual(c.count, 22)
        // Video: rows at y 137, 325, 507, 690, 878; 4-rows x 480…1438, 5-rows x 320…1598.
        for (r, y) in [137.0, 325, 507, 690, 878].enumerated() {
            let i = [0, 4, 9, 13, 18][r]
            XCTAssertEqual(c[i].y, y, accuracy: 3, "row \(r)")
        }
        XCTAssertEqual(c[0].x, 480, accuracy: 2)
        XCTAssertEqual(c[3].x, 1440, accuracy: 3)
        XCTAssertEqual(c[4].x, 320, accuracy: 2)
        XCTAssertEqual(c[8].x, 1600, accuracy: 3)
        XCTAssertEqual(c[5].x - c[4].x, 320, accuracy: 0.01)
        XCTAssertEqual(GridLayout.labelOffset(diameter: 116), 100, accuracy: 0.01)
        // Scales with the screen height.
        let mac = CGSize(width: 1512, height: 982)
        XCTAssertEqual(g.diameter(for: mac), 116 * 982 / 1080, accuracy: 0.01)
    }

    func testVideoLayoutFitsPortrait() {
        let g = GridLayout(density: .classic)
        let size = CGSize(width: 1080, height: 1920)
        let d = g.diameter(for: size)
        let c = g.centers(for: size)
        XCTAssertEqual(c.count, 22)
        XCTAssertGreaterThan(c.map(\.x).min()! - d / 2, d / 3)          // margin left and right
        XCTAssertLessThan(c.map(\.x).max()! + d / 2, 1080 - d / 3)
    }

    func testLargeIs454At20Percent() {
        let g = GridLayout(density: .large)
        XCTAssertEqual(g.perPage, 13)
        XCTAssertEqual(g.pageCount(for: 85), 7)
        XCTAssertEqual(g.diameter(for: CGSize(width: 1512, height: 982)), floor(982 * 0.2))
    }

    func testPortraitDisplayShrinksToFitWidth() {
        for density in GridLayout.Density.allCases {
            let g = GridLayout(density: density)
            let size = CGSize(width: 1080, height: 1920)
            let d = g.diameter(for: size)
            let c = g.centers(for: size)
            XCTAssertGreaterThanOrEqual(c.map(\.x).min()! - d / 2, 0)
            XCTAssertLessThanOrEqual(c.map(\.x).max()! + d / 2, 1080)
            XCTAssertGreaterThanOrEqual(c.map(\.y).min()! - d / 2, 0)
        }
    }
}

final class PageSnapperTests: XCTestCase {
    private func settle(_ s: inout PageSnapper) -> Int {
        var landed = 0
        for _ in 0..<600 { if s.advance(dt: 1.0 / 120) { landed += 1 } }
        return landed
    }

    func testWheelNotchMovesExactlyOnePage() {
        var s = PageSnapper(pageCount: 5)
        s.step(+1)
        XCTAssertEqual(settle(&s), 1, "landing fires once")
        XCTAssertEqual(s.offset, 1, accuracy: 0.001)
        s.step(-1); s.step(-1)
        _ = settle(&s)
        XCTAssertEqual(s.currentPage, 0, "clamped at first page")
    }

    func testSlowDragPastHalfSnapsForward() {
        var s = PageSnapper(pageCount: 5)
        s.trackBegan(time: 0)
        var t = 0.0
        for _ in 0..<60 { t += 1.0 / 60; s.trackChanged(deltaPages: 0.6 / 60, time: t) }
        s.trackEnded(time: t + 0.2)        // fingers rested: no velocity
        _ = settle(&s)
        XCTAssertEqual(s.currentPage, 1)
    }

    func testSlowShortDragSnapsBack() {
        var s = PageSnapper(pageCount: 5)
        s.trackBegan(time: 0)
        var t = 0.0
        for _ in 0..<30 { t += 1.0 / 60; s.trackChanged(deltaPages: 0.3 / 30, time: t) }
        s.trackEnded(time: t + 0.2)
        _ = settle(&s)
        XCTAssertEqual(s.currentPage, 0)
    }

    func testQuickFlickAdvancesOnePageOnly() {
        var s = PageSnapper(pageCount: 5)
        s.trackBegan(time: 0)
        var t = 0.0
        for _ in 0..<6 { t += 1.0 / 120; s.trackChanged(deltaPages: 0.03, time: t) }   // 0.18 page, fast
        s.trackEnded(time: t + 0.005)
        _ = settle(&s)
        XCTAssertEqual(s.currentPage, 1)

        // A very fast, long flick still moves one page per gesture.
        s.trackBegan(time: 10)
        t = 10
        for _ in 0..<10 { t += 1.0 / 120; s.trackChanged(deltaPages: 0.12, time: t) }
        s.trackEnded(time: t + 0.005)
        _ = settle(&s)
        XCTAssertEqual(s.currentPage, 2)
    }

    func testRubberBandAtStart() {
        var s = PageSnapper(pageCount: 3)
        s.trackBegan(time: 0)
        s.trackChanged(deltaPages: -1, time: 0.1)
        XCTAssertGreaterThan(s.offset, -0.5)
        s.trackEnded(time: 0.4)
        _ = settle(&s)
        XCTAssertEqual(s.offset, 0, accuracy: 0.001)
    }
}

final class MotionTests: XCTestCase {
    func testEaseOut() {
        XCTAssertEqual(Motion.easeOut(0), 0); XCTAssertEqual(Motion.easeOut(1), 1); XCTAssertEqual(Motion.easeOut(2), 1)
        XCTAssertEqual(Motion.easeOut(0.5), 0.875, accuracy: 1e-12)
    }
}

final class WavePaletteTests: XCTestCase {
    func testTwelveTonesCycle() {
        XCTAssertEqual(WavePalette.tones.count, 12)
        XCTAssertEqual(WavePalette.tone(page: 12), WavePalette.tone(page: 0))
        XCTAssertEqual(WavePalette.tone(page: -1), WavePalette.tone(page: 11))
    }

    func testColourFollowsScroll() {
        let a = WavePalette.tone(page: 1), b = WavePalette.tone(page: 2)
        let mid = WavePalette.color(offset: 1.5, pageCount: 4)
        XCTAssertEqual(mid.r, (a.r + b.r) / 2, accuracy: 1e-9)
        XCTAssertEqual(mid.b, (a.b + b.b) / 2, accuracy: 1e-9)
        // Overshoot past a page still blends a little; a pull past the ends keeps the end colour.
        XCTAssertNotEqual(WavePalette.color(offset: 2.03, pageCount: 4), WavePalette.tone(page: 2))
        XCTAssertEqual(WavePalette.color(offset: -0.2, pageCount: 4), WavePalette.tone(page: 0))
        XCTAssertEqual(WavePalette.color(offset: 3.2, pageCount: 4), WavePalette.tone(page: 3))
    }
}

final class PageModelTests: XCTestCase {
    func testFillsInOrder() {
        let m = PageModel(count: 50, perPage: 22)
        XCTAssertEqual(m.sizes, [22, 22, 6])
        XCTAssertEqual(m.page(of: 44), 2)
        XCTAssertEqual(m.slot(of: 45), 1)
        XCTAssertEqual(PageModel(count: 0, perPage: 22).sizes, [0])
    }

    func testSavedSizesFollowAppChanges() {
        XCTAssertEqual(PageModel(count: 30, perPage: 22, sizes: [10, 0, 5]).sizes, [10, 0, 20])     // new apps fill the last page
        XCTAssertEqual(PageModel(count: 12, perPage: 22, sizes: [10, 0, 5]).sizes, [10, 0, 2])      // removed apps leave from the end
        XCTAssertEqual(PageModel(count: 50, perPage: 22, sizes: [22, 22]).sizes, [22, 22, 6])
    }

    func testMoveToEmptyPageAndOverflow() {
        var m = PageModel(count: 44, perPage: 22)
        let p = m.addPage(after: 0)
        XCTAssertEqual(m.sizes, [22, 0, 22])
        let to = m.move(from: 3, toPage: p, slot: 5)
        XCTAssertEqual(m.sizes, [21, 1, 22])
        XCTAssertEqual(to, 21)                         // first (only) app of page 2
        // Moving into a full page passes its last app on.
        var f = PageModel(count: 44, perPage: 22)
        _ = f.move(from: 30, toPage: 0, slot: 0)
        XCTAssertEqual(f.sizes, [22, 22])
        XCTAssertFalse(f.removePage(0))
        XCTAssertTrue(m.removePage(m.addPage(after: 2)))
    }
}

/// Apps installed or removed while the launcher runs.
final class PageReflowTests: XCTestCase {
    private func keys(_ n: Int) -> [String] { (0..<n).map { String(format: "app%03d", $0) } }

    func testRemovingAnAppKeepsLaterPagesInPlace() {
        let m = PageModel(count: 50, perPage: 22, sizes: [22, 22, 6])
        var new = keys(50); new.remove(at: 3)                     // an app on page 1 is uninstalled
        let r = m.reflowed(oldKeys: keys(50), newKeys: new)
        XCTAssertEqual(r.sizes, [21, 22, 6])                      // not [22, 22, 5]: pages 2 and 3 don't shift
    }

    func testNewAppJoinsThePageOfTheAppBeforeIt() {
        let m = PageModel(count: 30, perPage: 22, sizes: [10, 20])
        var new = keys(30); new.insert("new", at: 12)             // sorts in on page 2
        XCTAssertEqual(m.reflowed(oldKeys: keys(30), newKeys: new).sizes, [10, 21])
    }

    func testAFullPageOverflowsAndAddsAPage() {
        let m = PageModel(count: 44, perPage: 22, sizes: [22, 22])
        var new = keys(44); new.insert("new", at: 0)
        XCTAssertEqual(m.reflowed(oldKeys: keys(44), newKeys: new).sizes, [22, 22, 1])
    }

    func testEmptyPagesStay() {
        let m = PageModel(count: 5, perPage: 22, sizes: [2, 0, 3])
        var new = keys(5); new.remove(at: 0)
        XCTAssertEqual(m.reflowed(oldKeys: keys(5), newKeys: new).sizes, [1, 0, 3])
    }

    func testFirstCatalogueFillsPagesInOrder() {
        let m = PageModel(count: 0, perPage: 22)
        XCTAssertEqual(m.reflowed(oldKeys: [], newKeys: keys(50)).sizes, [22, 22, 6])
    }

    func testEverythingRemovedLeavesOneEmptyPage() {
        let m = PageModel(count: 3, perPage: 22)
        XCTAssertEqual(m.reflowed(oldKeys: keys(3), newKeys: []).sizes, [0])
    }
}

final class WallpaperPreviewColourTests: XCTestCase {
    func testMonthlyThumbnailShowsThisMonthsColour() {
        let w = Wallpaper.named("waveMonthly")
        XCTAssertEqual(w.previewColor(page: 1, colorFollowsPage: true, month: 12), WavePalette.tone(page: 11))
        XCTAssertNotEqual(w.previewColor(page: 1, colorFollowsPage: true, month: 12), w.ownColor)
    }
    func testPageColourWallpaperPreviewsThePageTone() {
        XCTAssertEqual(Wallpaper.named("wave").previewColor(page: 3, colorFollowsPage: true), WavePalette.tone(page: 3))
        XCTAssertEqual(Wallpaper.named("wave").previewColor(page: 3, colorFollowsPage: false), Wallpaper.named("wave").ownColor)
        XCTAssertEqual(Wallpaper.named("wave07").previewColor(page: 3, colorFollowsPage: true), WavePalette.tone(page: 6))
    }
}

final class WallpaperListTests: XCTestCase {
    func testThirtyFourBuiltInsWithUniqueIDs() {
        XCTAssertEqual(Wallpaper.all.filter { $0.kind != .custom }.count, 34)
        XCTAssertEqual(Set(Wallpaper.all.map(\.id)).count, Wallpaper.all.count)
        XCTAssertEqual(Wallpaper.named("nope").id, Wallpaper.defaultID)
        XCTAssertEqual(Wallpaper.named("image:/a/b.jpg").imagePath, "/a/b.jpg")
    }
}

/// MacBook displays have a camera housing in the top 32–38 pt.
final class SafeAreaLayoutTests: XCTestCase {
    func testNotchedMacBookLayoutIsUnchangedWhenItAlreadyClears() {
        let g = GridLayout(density: .classic)
        let size = CGSize(width: 1512, height: 982)                // 14" MacBook Pro, notch 32 pt
        XCTAssertEqual(g.centers(for: size, topInset: 32), g.centers(for: size))
        XCTAssertEqual(g.diameter(for: size, topInset: 32), g.diameter(for: size))
    }

    func testTopRowClearsTheInsetOnEverySize() {
        for density in GridLayout.Density.allCases {
            let g = GridLayout(density: density)
            for size in [CGSize(width: 1512, height: 982), CGSize(width: 1728, height: 1117), CGSize(width: 1280, height: 720),
                         CGSize(width: 1470, height: 956), CGSize(width: 900, height: 300), CGSize(width: 1080, height: 1920)] {
                for inset in [CGFloat(32), 38, 120] {
                    let c = g.centers(for: size, topInset: inset)
                    let d = g.diameter(for: size, topInset: inset)
                    let top = c.map(\.y).min()! - d / 2 - d * 0.031
                    XCTAssertGreaterThanOrEqual(top, inset, "\(density) \(size) inset \(inset)")
                    XCTAssertEqual(c.count, g.perPage)
                }
            }
        }
    }

    func testNoInsetIsTheOrdinaryLayout() {
        let g = GridLayout(density: .classic)
        let size = CGSize(width: 1920, height: 1080)
        XCTAssertEqual(g.centers(for: size, topInset: 0), g.centers(for: size))
    }
}

final class AppSearchTests: XCTestCase {
    let names = ["Visual Studio Code", "Calculator", "Calendar", "System Settings", "Safari", "Activity Monitor",
                 "微信", "Notes", "Café Mode", "TextEdit", "Contacts"]
    lazy var keys = names.map { AppSearch.key(name: $0, otherNames: $0 == "System Settings" ? ["System Preferences"] : []) }
    func find(_ q: String, opens: [Int] = []) -> [String] { AppSearch.search(q, keys: keys, opens: opens).map { names[$0] } }

    func testPrefixBeforeSubstring() {
        XCTAssertEqual(find("cal"), ["Calculator", "Calendar"])
        XCTAssertEqual(find("calc").first, "Calculator")
        XCTAssertEqual(find("CALCULATOR").first, "Calculator")
    }
    func testWordStartAndInitials() {
        XCTAssertEqual(find("studio").first, "Visual Studio Code")
        XCTAssertEqual(find("vsc").first, "Visual Studio Code")
        XCTAssertEqual(find("sp").first, "System Settings")         // System Preferences
        XCTAssertEqual(find("am").first, "Activity Monitor")
        XCTAssertEqual(find("edit").first, "TextEdit")               // camel-case word
    }
    func testAccentsAndCase() {
        XCTAssertEqual(find("cafe").first, "Café Mode")
        XCTAssertEqual(find("CAFÉ").first, "Café Mode")
    }
    func testPinyinFullAndInitials() {
        XCTAssertEqual(find("weixin").first, "微信")
        XCTAssertEqual(find("wx").first, "微信")
        XCTAssertEqual(find("微").first, "微信")
    }
    func testSubsequenceIsLast() {
        let r = find("cnts")
        XCTAssertTrue(r.contains("Contacts"))
        XCTAssertFalse(find("zzq").contains { _ in true })
    }
    func testOpensBreakTies() {
        let cal = names.firstIndex(of: "Calendar")!
        var opens = Array(repeating: 0, count: names.count); opens[cal] = 5
        XCTAssertEqual(find("cal", opens: opens), ["Calendar", "Calculator"])
    }
    func testExactBeatsPrefix() {
        let k = ["Notes Pro", "Notes"].map { AppSearch.key(name: $0) }
        XCTAssertEqual(AppSearch.search("notes", keys: k, opens: []), [1, 0])
    }
    func testEmptyAndSpaces() {
        XCTAssertEqual(find(""), [])
        XCTAssertEqual(find("   "), [])
        XCTAssertEqual(find("visual studio").first, "Visual Studio Code")
    }
    func testTypingState() {
        var s = SearchText()
        s.type(" ")
        XCTAssertFalse(s.isActive)                       // a leading space doesn't start a search
        s.type("ca\u{1B}l")                              // control characters ignored
        XCTAssertEqual(s.text, "cal")
        s.backspace()
        XCTAssertEqual(s.text, "ca")
        XCTAssertTrue(s.escape())                        // first Esc clears
        XCTAssertFalse(s.isActive)
        XCTAssertFalse(s.escape())                       // second Esc is the launcher's
        s.backspace()
        XCTAssertEqual(s.text, "")
    }
    func testSpeed() {
        let many = (0..<500).map { AppSearch.key(name: "App Number \($0) Tool") } + keys
        let t = Date()
        for q in ["a", "ap", "app", "num", "tool", "ant"] { _ = AppSearch.search(q, keys: many, opens: []) }
        XCTAssertLessThan(Date().timeIntervalSince(t) / 6, 0.005)   // per keystroke, 511 apps, debug build
    }
}
