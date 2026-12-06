import XCTest
@testable import VitaCore

final class FolderTests: XCTestCase {
    func testCreateAddRemoveDissolve() {
        var f = FolderSet()
        let k = f.create("/A.app", "/B.app", name: "Utilities", id: "1")
        XCTAssertEqual(k, "vita-folder:1")
        XCTAssertEqual(f.folder(key: k)?.apps, ["/A.app", "/B.app"])
        XCTAssertTrue(f.add("/C.app", to: k))
        XCTAssertTrue(f.add("/D.app", to: k, at: 0))
        XCTAssertEqual(f.folder(key: k)?.apps, ["/D.app", "/A.app", "/B.app", "/C.app"])
        XCTAssertFalse(f.add("vita-folder:2", to: k), "no folders in folders")
        // An app is in one folder at most.
        let k2 = f.create("/E.app", "/C.app", name: "Folder", id: "2")
        XCTAssertEqual(f.folder(key: k)?.apps, ["/D.app", "/A.app", "/B.app"])
        XCTAssertEqual(f.folder(containing: "/C.app")?.key, k2)
        XCTAssertEqual(f.remove("/D.app", from: k), .kept)
        XCTAssertEqual(f.remove("/A.app", from: k), .kept, "a folder of one app stays (Vita)")
        XCTAssertEqual(f.folder(key: k)?.apps, ["/B.app"])
        XCTAssertEqual(f.remove("/B.app", from: k), .removed, "an empty folder is deleted")
        XCTAssertNil(f.folder(key: k))
        XCTAssertEqual(f.remove("/X.app", from: k2), .notFound)
        XCTAssertEqual(f.members, ["/E.app", "/C.app"])
    }

    func testEmptyFolderAndSettle() {
        var f = FolderSet()
        let k = f.createEmpty(name: "Folder", id: "n")
        XCTAssertEqual(f.folder(key: k)?.apps, [])
        f.add("/A.app", to: k)
        XCTAssertEqual(f.settle(key: k), .kept)
        _ = f.remove("/A.app", from: k)
        let k2 = f.createEmpty(name: "Folder", id: "m")
        XCTAssertEqual(f.settle(key: k2), .removed)
        XCTAssertTrue(f.folders.isEmpty)
    }

    func testReorderAndRename() {
        var f = FolderSet()
        let k = f.create("/A.app", "/B.app", name: "Utilities", id: "1")
        f.add("/C.app", to: k)
        f.move(in: k, from: 0, to: 2)
        XCTAssertEqual(f.folder(key: k)?.apps, ["/B.app", "/C.app", "/A.app"])
        f.setAutoName(k, "Games")
        XCTAssertEqual(f.folder(key: k)?.name, "Games")
        f.rename(k, to: "  Mine ")
        XCTAssertEqual(f.folder(key: k)?.name, "Mine")
        f.setAutoName(k, "Utilities")
        XCTAssertEqual(f.folder(key: k)?.name, "Mine", "a name the user gave stays")
        f.rename(k, to: " ", auto: "Utilities")
        XCTAssertEqual(f.folder(key: k)?.name, "Utilities")
        XCTAssertEqual(f.folder(key: k)?.renamed, false)
    }

    func testPersistence() {
        var f = FolderSet()
        let k = f.create("/A.app", "/B.app", name: "开发者工具", id: "1")
        f.rename(k, to: "Tools")
        let back = FolderSet.decode(f.encoded())
        XCTAssertEqual(back, f)
        XCTAssertEqual(FolderSet.decode(nil), FolderSet())
        XCTAssertEqual(FolderSet.decode(Data("garbage".utf8)), FolderSet())
    }

    func testLibraryFromInstalledApps() {
        var f = FolderSet()
        let k = f.create("/B.app", "/C.app", name: "F", id: "1")
        f.add("/D.app", to: k)
        // Saved: A, folder, E. Installed now: A, B, C, D, E, N (new).
        var r = FolderSet.library(installed: ["/A.app", "/B.app", "/C.app", "/D.app", "/E.app", "/N.app"],
                                  savedOrder: ["/A.app", k, "/E.app"], folders: f)
        XCTAssertEqual(r.top, ["/A.app", k, "/E.app", "/N.app"])
        XCTAssertEqual(r.folders, f)
        // C uninstalled: it leaves the folder.
        r = FolderSet.library(installed: ["/A.app", "/B.app", "/D.app", "/E.app"], savedOrder: ["/A.app", k, "/E.app"], folders: f)
        XCTAssertEqual(r.folders.folder(key: k)?.apps, ["/B.app", "/D.app"])
        // C and D uninstalled: a folder of one app stays.
        r = FolderSet.library(installed: ["/A.app", "/B.app", "/E.app"], savedOrder: ["/A.app", k, "/E.app"], folders: f)
        XCTAssertEqual(r.top, ["/A.app", k, "/E.app"])
        XCTAssertEqual(r.folders.folder(key: k)?.apps, ["/B.app"])
        // All its apps gone: the folder goes.
        r = FolderSet.library(installed: ["/A.app", "/E.app"], savedOrder: ["/A.app", k, "/E.app"], folders: f)
        XCTAssertEqual(r.top, ["/A.app", "/E.app"])
        // A folder missing from the saved order still shows (at the end); an app in a folder
        // that is also in the saved order shows only in the folder.
        r = FolderSet.library(installed: ["/A.app", "/B.app", "/C.app", "/D.app"], savedOrder: ["/B.app", "/A.app"], folders: f)
        XCTAssertEqual(r.top, ["/A.app", k])
        // No saved order: catalogue order, folders first-come.
        r = FolderSet.library(installed: ["/A.app", "/B.app", "/C.app", "/D.app"], savedOrder: [], folders: FolderSet())
        XCTAssertEqual(r.top, ["/A.app", "/B.app", "/C.app", "/D.app"])
    }

    func testCreateFromOneAppAndTheLimit() {
        var f = FolderSet()
        let k = f.create("/A.app", name: "Folder", id: "1")
        XCTAssertEqual(f.folder(key: k)?.apps, ["/A.app"])
        for n in 1..<10 { XCTAssertTrue(f.add("/X\(n).app", to: k)) }
        XCTAssertTrue(f.isFull(k))
        XCTAssertFalse(f.add("/Y.app", to: k), "10 apps at most")
        XCTAssertEqual(f.folder(key: k)?.apps.count, 10)
        XCTAssertFalse(f.add("/X1.app", to: k), "already in")
        // A saved folder of more than 10 keeps the first 10; the rest come back to the home screen.
        let big = FolderSet([AppFolder(id: "b", name: "B", apps: (0..<12).map { "/Z\($0).app" })])
        let r = FolderSet.library(installed: (0..<12).map { "/Z\($0).app" }, savedOrder: ["vita-folder:b"], folders: big)
        XCTAssertEqual(r.folders.folders.first?.apps.count, 10)
        XCTAssertEqual(r.top, ["vita-folder:b", "/Z10.app", "/Z11.app"])
    }

    func testAutoNames() {
        let dev = "public.app-category.developer-tools"
        XCTAssertEqual(FolderNaming.name(categories: [dev, dev], chinese: false), "Developer Tools")
        XCTAssertEqual(FolderNaming.name(categories: [dev, dev], chinese: true), "开发者工具")
        XCTAssertEqual(FolderNaming.name(categories: ["public.app-category.utilities", nil], chinese: false), "Utilities")
        XCTAssertEqual(FolderNaming.name(categories: ["public.app-category.action-games", "public.app-category.games"], chinese: false), "Games")
        XCTAssertEqual(FolderNaming.name(categories: [dev, "public.app-category.utilities"], chinese: false), "Folder")
        XCTAssertEqual(FolderNaming.name(categories: [nil, nil], chinese: true), "文件夹")
    }

    func testPageInsertRemove() {
        var p = PageModel(count: 5, perPage: 3)        // [3, 2]
        p.remove(at: 1)
        XCTAssertEqual(p.sizes, [2, 2])
        p.insert(at: 1, page: 0)
        XCTAssertEqual(p.sizes, [3, 2])
        p.insert(at: 1, page: 0)                        // full: the last app moves on
        XCTAssertEqual(p.sizes, [3, 3])
        p.insert(at: 0, page: 0)
        XCTAssertEqual(p.sizes, [3, 3, 1])
    }
}
