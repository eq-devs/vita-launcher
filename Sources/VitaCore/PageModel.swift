import Foundation

/// How the app list is split into pages. Apps stay in one flat order; `sizes[p]` says how many
/// of them sit on page p (0 for an empty page, at most `perPage`). This lets a page be empty
/// or part-full, like the Vita's edit mode, while the order stays a simple list.
public struct PageModel: Equatable {
    public private(set) var sizes: [Int]
    public let perPage: Int

    /// `sizes` from a saved layout, made to fit `count` apps. With none, pages fill in order.
    public init(count: Int, perPage: Int, sizes saved: [Int]? = nil) {
        self.perPage = max(1, perPage)
        self.sizes = saved?.map { min(max($0, 0), max(1, perPage)) } ?? []
        normalize(count: count)
    }

    public var pageCount: Int { sizes.count }
    public var count: Int { sizes.reduce(0, +) }

    public func start(_ p: Int) -> Int { sizes.prefix(max(0, min(p, sizes.count))).reduce(0, +) }
    public func range(_ p: Int) -> Range<Int> {
        guard p >= 0, p < sizes.count else { return 0..<0 }
        let s = start(p)
        return s..<(s + sizes[p])
    }

    public func page(of index: Int) -> Int {
        var s = 0
        for (p, n) in sizes.enumerated() {
            if index < s + n { return p }
            s += n
        }
        return max(0, sizes.count - 1)
    }

    public func slot(of index: Int) -> Int { index - start(page(of: index)) }

    public func isEmpty(page p: Int) -> Bool { p >= 0 && p < sizes.count && sizes[p] == 0 }

    /// Makes the pages hold exactly `count` apps: trims from the last pages, or fills the last
    /// page and then adds pages. Always at least one page.
    public mutating func normalize(count: Int) {
        if sizes.isEmpty {
            sizes = stride(from: 0, to: max(count, 1), by: perPage).map { min(perPage, count - $0) }
            if sizes.isEmpty || count == 0 { sizes = [0] }
            return
        }
        var total = count - self.count
        var p = sizes.count - 1
        while total < 0 && p >= 0 {
            let take = min(sizes[p], -total)
            sizes[p] -= take; total += take; p -= 1
        }
        while total > 0 {
            if let last = sizes.indices.last, sizes[last] < perPage {
                let add = min(perPage - sizes[last], total)
                sizes[last] += add; total -= add
            } else {
                sizes.append(0)
            }
        }
        if sizes.isEmpty { sizes = [0] }
    }

    /// The app list changed (apps installed or removed while the launcher runs). Each page keeps
    /// the apps it had that are still there, so removing an app on page 1 doesn't shift every
    /// later page by one. A new app joins the page of the app before it in `newKeys` (the first
    /// page if none); a page that overflows passes its last apps on, adding pages at the end.
    /// Empty pages stay. `oldKeys` are the apps in this model's order.
    public func reflowed(oldKeys: [String], newKeys: [String]) -> PageModel {
        var oldPage: [String: Int] = [:]
        for (i, k) in oldKeys.enumerated() where i < count { oldPage[k] = oldPage[k] ?? page(of: i) }
        var out = Array(repeating: 0, count: max(1, sizes.count))
        var cur = 0
        for k in newKeys {
            if let p = oldPage[k] { cur = max(cur, p) }
            out[cur] += 1
        }
        var p = 0
        while p < out.count {
            if out[p] > perPage {
                if p + 1 == out.count { out.append(0) }
                out[p + 1] += out[p] - perPage
                out[p] = perPage
            }
            p += 1
        }
        var m = self
        m.sizes = out
        return m
    }

    /// Moves the app at flat index `i` to page `p`, slot `s`. Returns its new flat index; apply
    /// `list.insert(list.remove(at: i), at: result)` to every list kept in this order. A full
    /// page passes its last app on to the next page (adding one if needed).
    public mutating func move(from i: Int, toPage p: Int, slot s: Int) -> Int {
        let q = page(of: i)
        guard p >= 0, p < sizes.count else { return i }
        if p == q { return start(p) + min(max(s, 0), sizes[p] - 1) }
        sizes[q] -= 1
        let to = start(p) + min(max(s, 0), sizes[p])
        sizes[p] += 1
        var k = p
        while k < sizes.count && sizes[k] > perPage {
            sizes[k] -= 1
            if k + 1 == sizes.count { sizes.append(0) }
            sizes[k + 1] += 1
            k += 1
        }
        return to
    }

    /// Takes the app at flat index `i` out (it went into a folder). Its page keeps its place.
    public mutating func remove(at i: Int) {
        guard i >= 0, i < count else { return }
        sizes[page(of: i)] -= 1
    }

    /// Adds one app on page `p` at flat index `at` (an app came out of a folder). A full page
    /// passes its last app on to the next (adding one if needed).
    public mutating func insert(at i: Int, page p: Int) {
        guard p >= 0, p < sizes.count else { return }
        sizes[p] += 1
        var k = p
        while k < sizes.count && sizes[k] > perPage {
            sizes[k] -= 1
            if k + 1 == sizes.count { sizes.append(0) }
            sizes[k + 1] += 1
            k += 1
        }
    }

    /// Adds an empty page after page `p`. Returns its index.
    @discardableResult
    public mutating func addPage(after p: Int) -> Int {
        let at = min(max(p + 1, 0), sizes.count)
        sizes.insert(0, at: at)
        return at
    }

    /// Removes page `p` if it is empty and not the only page.
    @discardableResult
    public mutating func removePage(_ p: Int) -> Bool {
        guard sizes.count > 1, isEmpty(page: p) else { return false }
        sizes.remove(at: p)
        return true
    }
}
