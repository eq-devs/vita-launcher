import AppKit
import VitaCore

struct AppEntry: Hashable {
    let url: URL
    let name: String
    let bundleID: String?
    /// A folder on the home screen: its id, and the apps inside (in order).
    var folderID: String? = nil
    var members: [AppEntry] = []
    /// The key the order is saved by: the app's path, or "vita-folder:<id>".
    var path: String { folderID.map(FolderSet.key) ?? url.path }
    var isFolder: Bool { folderID != nil }
    /// What its bubble looks like: a folder's changes with the apps inside.
    var artKey: String { isFolder ? path + "|" + members.map(\.path).joined(separator: "|") : url.path }

    static func folder(_ f: AppFolder, members: [AppEntry]) -> AppEntry {
        AppEntry(url: URL(fileURLWithPath: "/" + f.key), name: f.name, bundleID: nil, folderID: f.id, members: members)
    }

    /// The app's App Store category (`LSApplicationCategoryType`), for naming folders.
    var category: String? { Bundle(url: url)?.infoDictionary?["LSApplicationCategoryType"] as? String }
}

/// Finds apps in /Applications, /System/Applications and ~/Applications (plus one level of
/// plain subfolders such as Utilities). It scans on open; a Spotlight query that watches
/// for installs replaces this in phase 6.
enum AppCatalog {
    static var roots: [URL] {
        let fm = FileManager.default
        return [
            URL(fileURLWithPath: "/Applications"),
            URL(fileURLWithPath: "/System/Applications"),
            fm.homeDirectoryForCurrentUser.appendingPathComponent("Applications"),
        ]
    }

    static func scan() -> [AppEntry] {
        let fm = FileManager.default
        var seen = Set<String>()
        var out: [AppEntry] = []

        func add(_ url: URL) {
            let bundle = Bundle(url: url)
            let id = bundle?.bundleIdentifier
            let key = id ?? url.path
            guard !seen.contains(key), id != "com.eq.vitalauncher" else { return }   // not itself
            // Skip background-only helpers.
            if let info = bundle?.infoDictionary,
               (info["LSBackgroundOnly"] as? Bool) == true { return }
            seen.insert(key)
            var name = fm.displayName(atPath: url.path)
            if name.hasSuffix(".app") { name = String(name.dropLast(4)) }
            out.append(AppEntry(url: url, name: name, bundleID: id))
        }

        func walk(_ dir: URL, depth: Int) {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.isDirectoryKey],
                                                          options: [.skipsHiddenFiles]) else { return }
            for item in items {
                if item.pathExtension == "app" { add(item) }
                else if depth > 0, (try? item.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                    walk(item, depth: depth - 1)
                }
            }
        }

        for root in roots { walk(root, depth: 1) }
        out.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        return out
    }
}
