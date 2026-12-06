import Foundation

/// A folder on the home screen: a name and the apps inside, in order. Apps are named by their
/// key (the app's path), the same key the saved order uses.
public struct AppFolder: Codable, Equatable {
    public var id: String
    public var name: String
    /// The user gave it this name: it no longer follows the apps' category.
    public var renamed: Bool
    public var apps: [String]

    public init(id: String, name: String, renamed: Bool = false, apps: [String]) {
        self.id = id; self.name = name; self.renamed = renamed; self.apps = apps
    }

    public var key: String { FolderSet.key(id) }
}

/// Every folder, and the rules for changing them. The home screen keeps one flat order of
/// keys: an app's path, or a folder's key ("vita-folder:<id>") standing where the folder is.
public struct FolderSet: Codable, Equatable {
    public private(set) var folders: [AppFolder] = []

    public init(_ folders: [AppFolder] = []) { self.folders = folders }

    public static let prefix = "vita-folder:"
    /// A folder holds up to 10 apps.
    public static let maxApps = 10
    public static func key(_ id: String) -> String { prefix + id }
    public static func isFolderKey(_ k: String) -> Bool { k.hasPrefix(prefix) }

    public func folder(key: String) -> AppFolder? { folders.first { $0.key == key } }
    public func folder(containing app: String) -> AppFolder? { folders.first { $0.apps.contains(app) } }
    /// Every app that is inside a folder.
    public var members: Set<String> { Set(folders.flatMap(\.apps)) }

    private func index(_ key: String) -> Int? { folders.firstIndex { $0.key == key } }

    /// A folder of one app (the Vita's "Create Folder" on a selected icon). Returns its key.
    @discardableResult
    public mutating func create(_ app: String, name: String, id: String = UUID().uuidString) -> String {
        detach(app)
        let f = AppFolder(id: id, name: name, apps: [app])
        folders.append(f)
        return f.key
    }

    public func isFull(_ key: String) -> Bool { (folder(key: key)?.apps.count ?? 0) >= Self.maxApps }

    /// A folder of `target` and `dragged` (the app dropped onto it, second). Returns its key.
    @discardableResult
    public mutating func create(_ target: String, _ dragged: String, name: String, id: String = UUID().uuidString) -> String {
        for a in [target, dragged] { detach(a) }
        let f = AppFolder(id: id, name: name, apps: target == dragged ? [target] : [target, dragged])
        folders.append(f)
        return f.key
    }

    /// An empty folder ("New Folder" in edit mode). Returns its key.
    @discardableResult
    public mutating func createEmpty(name: String, id: String = UUID().uuidString) -> String {
        let f = AppFolder(id: id, name: name, apps: [])
        folders.append(f)
        return f.key
    }

    /// Adds `app` to the folder (at the end, or at `at`). An app is in one folder at most; a
    /// full folder (10) takes no more.
    @discardableResult
    public mutating func add(_ app: String, to key: String, at: Int? = nil) -> Bool {
        guard !Self.isFolderKey(app), let f = folder(key: key), !f.apps.contains(app), f.apps.count < Self.maxApps else { return false }
        detach(app)
        guard let j = index(key) else { return false }
        let pos = min(max(at ?? folders[j].apps.count, 0), folders[j].apps.count)
        folders[j].apps.insert(app, at: pos)
        return true
    }

    /// What is left of a folder after an app leaves it.
    public enum Removal: Equatable {
        case kept                        // apps remain
        case removed                     // nothing remains: the folder goes (as on the Vita)
        case notFound
    }

    /// Takes `app` out of the folder. An empty folder is deleted, as on the Vita; a folder of
    /// one app stays a folder.
    public mutating func remove(_ app: String, from key: String) -> Removal {
        guard let i = index(key), let k = folders[i].apps.firstIndex(of: app) else { return .notFound }
        folders[i].apps.remove(at: k)
        return settle(i)
    }

    /// Removes the folder if it is empty (leaving edit mode after "New Folder").
    public mutating func settle(key: String) -> Removal {
        guard let i = index(key) else { return .notFound }
        return settle(i)
    }

    private mutating func settle(_ i: Int) -> Removal {
        guard folders[i].apps.isEmpty else { return .kept }
        folders.remove(at: i)
        return .removed
    }

    public mutating func move(in key: String, from: Int, to: Int) {
        guard let i = index(key), folders[i].apps.indices.contains(from) else { return }
        let a = folders[i].apps.remove(at: from)
        folders[i].apps.insert(a, at: min(max(to, 0), folders[i].apps.count))
    }

    /// The user's own name (blank: back to the automatic one, given as `auto`).
    public mutating func rename(_ key: String, to name: String, auto: String? = nil) {
        guard let i = index(key) else { return }
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if n.isEmpty {
            folders[i].renamed = false
            if let auto { folders[i].name = auto }
        } else {
            folders[i].name = n
            folders[i].renamed = true
        }
    }

    /// The automatic name, unless the user named the folder.
    public mutating func setAutoName(_ key: String, _ name: String) {
        guard let i = index(key), !folders[i].renamed else { return }
        folders[i].name = name
    }

    private mutating func detach(_ app: String) {
        for i in folders.indices { folders[i].apps.removeAll { $0 == app } }
    }

    // MARK: The home screen from what is installed

    /// The top-level order and the folders, given the apps installed now (`installed`, in the
    /// catalogue's order), the saved order of keys and the saved folders. Uninstalled apps leave
    /// their folders; an empty one goes. Apps in no folder and not in the saved order (new
    /// ones) go at the end.
    public static func library(installed: [String], savedOrder: [String], folders saved: FolderSet) -> (top: [String], folders: FolderSet) {
        let have = Set(installed)
        var seen = Set<String>()
        var kept: [AppFolder] = []
        for var f in saved.folders {
            f.apps = Array(f.apps.filter { have.contains($0) && seen.insert($0).inserted }.prefix(maxApps))
            if !f.apps.isEmpty { kept.append(f) }
        }
        let fs = FolderSet(kept)
        let inFolders = fs.members
        let folderKeys = Set(kept.map(\.key))
        var top: [String] = []
        var placed = Set<String>()
        func put(_ k: String) { if placed.insert(k).inserted { top.append(k) } }
        for k in savedOrder {
            if folderKeys.contains(k) { put(k) }
            else if have.contains(k) && !inFolders.contains(k) { put(k) }
        }
        for f in kept where !placed.contains(f.key) { put(f.key) }
        for k in installed where !inFolders.contains(k) { put(k) }
        return (top, fs)
    }

    // MARK: Saving

    public func encoded() -> Data { (try? JSONEncoder().encode(folders)) ?? Data("[]".utf8) }

    public static func decode(_ data: Data?) -> FolderSet {
        guard let data, let f = try? JSONDecoder().decode([AppFolder].self, from: data) else { return FolderSet() }
        return FolderSet(f)
    }
}

/// Automatic folder names from the apps' App Store category (`LSApplicationCategoryType`).
public enum FolderNaming {
    static let names: [String: (en: String, zh: String)] = [
        "business": ("Business", "商务"), "developer-tools": ("Developer Tools", "开发者工具"),
        "education": ("Education", "教育"), "entertainment": ("Entertainment", "娱乐"),
        "finance": ("Finance", "财务"), "games": ("Games", "游戏"), "graphics-design": ("Graphics & Design", "图形和设计"),
        "healthcare-fitness": ("Health & Fitness", "健康健美"), "lifestyle": ("Lifestyle", "生活"),
        "medical": ("Medical", "医疗"), "music": ("Music", "音乐"), "news": ("News", "新闻"),
        "photography": ("Photography", "摄影"), "productivity": ("Productivity", "效率"),
        "reference": ("Reference", "参考资料"), "social-networking": ("Social Networking", "社交"),
        "sports": ("Sports", "体育"), "travel": ("Travel", "旅游"), "utilities": ("Utilities", "实用工具"),
        "video": ("Video", "视频"), "weather": ("Weather", "天气"),
    ]

    public static func fallback(chinese: Bool) -> String { chinese ? "文件夹" : "Folder" }

    /// The category the apps share: the one most of them have (more than half of those with a
    /// category, and at least one), else "Folder". "public.app-category.games" and its
    /// subcategories ("public.app-category.action-games") count as Games.
    public static func name(categories: [String?], chinese: Bool) -> String {
        var count: [String: Int] = [:]
        var known = 0
        for c in categories {
            guard let c, let short = shortName(c) else { continue }
            count[short, default: 0] += 1
            known += 1
        }
        guard let best = count.max(by: { $0.value < $1.value || ($0.value == $1.value && $0.key > $1.key) }),
              best.value * 2 > known, let n = names[best.key] else { return fallback(chinese: chinese) }
        return chinese ? n.zh : n.en
    }

    static func shortName(_ category: String) -> String? {
        let s = category.lowercased().replacingOccurrences(of: "public.app-category.", with: "")
        if names[s] != nil { return s }
        if s.hasSuffix("-games") { return "games" }
        return nil
    }
}
