import Foundation

/// Type-to-find: ranks app names against what was typed. The keys are worked out once per app
/// (when the app list loads), so a keystroke only compares small ASCII-folded strings.
public enum AppSearch {
    /// Everything a name can be found by, folded (lower case, no accents).
    public struct Key: Equatable {
        /// Whole names: the display name, the file name if different, and for Chinese names the
        /// pinyin run together ("weixin").
        public var names: [[UInt8]] = []
        /// Words of every name ("visual", "studio", "code"; pinyin syllables "wei", "xin").
        public var words: [[UInt8]] = []
        /// First letters of the words of each name ("vsc", "wx").
        public var initials: [[UInt8]] = []
        /// Name for sorting ties.
        public var sortName = ""
    }

    public enum Rank: Int, Comparable {
        case subsequence = 1, substring, initials, wordPrefix, prefix, exact
        public static func < (a: Rank, b: Rank) -> Bool { a.rawValue < b.rawValue }
    }

    /// Lower case, accents removed (é → e), full-width → half-width.
    public static func fold(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil).lowercased()
    }

    /// Latin letters for a name in Chinese characters ("微信" → "wei xin"), or nil if it has none.
    public static func pinyin(_ s: String) -> String? {
        guard s.unicodeScalars.contains(where: { (0x3400...0x9FFF).contains($0.value) }) else { return nil }
        let m = NSMutableString(string: s)
        guard CFStringTransform(m, nil, kCFStringTransformToLatin, false),
              CFStringTransform(m, nil, kCFStringTransformStripDiacritics, false) else { return nil }
        return m as String
    }

    /// Splits on anything that isn't a letter or digit, and at lower→upper case steps ("iMovie"
    /// stays one word; "TextEdit" → "text", "edit").
    static func words(_ s: String) -> [String] {
        var out: [String] = [], cur = ""
        var prevLower = false
        for ch in s {
            if !(ch.isLetter || ch.isNumber) {
                if !cur.isEmpty { out.append(cur); cur = "" }
                prevLower = false
                continue
            }
            if ch.isUppercase && prevLower && cur.count > 1 { out.append(cur); cur = "" }
            cur.append(ch)
            prevLower = ch.isLowercase
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }

    public static func key(name: String, otherNames: [String] = []) -> Key {
        var k = Key()
        k.sortName = fold(name)
        var seen = Set<String>()
        func add(_ raw: String) {
            let ws = words(raw).map(fold)
            guard !ws.isEmpty else { return }
            let whole = fold(raw)
            guard seen.insert(whole).inserted else { return }
            k.names.append(Array(whole.utf8))
            k.names.append(Array(ws.joined().utf8))
            k.words += ws.map { Array($0.utf8) }
            if ws.count > 1 { k.initials.append(ws.map { $0.utf8.first! }) }
        }
        for n in [name] + otherNames {
            add(n)
            if let p = pinyin(n) { add(p) }
        }
        return k
    }

    /// How well `q` (already folded) matches, or nil.
    public static func rank(_ q: [UInt8], _ k: Key) -> Rank? {
        guard !q.isEmpty else { return nil }
        if k.names.contains(q) { return .exact }
        if k.names.contains(where: { $0.starts(with: q) }) { return .prefix }
        if k.words.contains(where: { $0.starts(with: q) }) { return .wordPrefix }
        if q.count > 1, k.initials.contains(where: { $0.starts(with: q) }) { return .initials }
        if k.names.contains(where: { contains($0, q) }) { return .substring }
        if q.count > 1, k.names.contains(where: { isSubsequence(q, of: $0) }) { return .subsequence }
        return nil
    }

    /// Indices of the apps that match, best first; ties go to the more often opened app, then
    /// by name.
    public static func search(_ query: String, keys: [Key], opens: [Int]) -> [Int] {
        let q = Array(fold(query).filter { !$0.isWhitespace }.utf8)
        guard !q.isEmpty else { return [] }
        var hits: [(i: Int, r: Rank)] = []
        hits.reserveCapacity(keys.count)
        for (i, k) in keys.enumerated() { if let r = rank(q, k) { hits.append((i, r)) } }
        hits.sort {
            if $0.r != $1.r { return $0.r > $1.r }
            let a = $0.i < opens.count ? opens[$0.i] : 0, b = $1.i < opens.count ? opens[$1.i] : 0
            if a != b { return a > b }
            return keys[$0.i].sortName < keys[$1.i].sortName
        }
        return hits.map(\.i)
    }

    static func contains(_ s: [UInt8], _ q: [UInt8]) -> Bool {
        guard q.count <= s.count else { return false }
        for start in 0...(s.count - q.count) where s[start] == q[0] {
            var ok = true
            for j in 1..<q.count where s[start + j] != q[j] { ok = false; break }
            if ok { return true }
        }
        return false
    }

    static func isSubsequence(_ q: [UInt8], of s: [UInt8]) -> Bool {
        var j = 0
        for c in s where j < q.count && c == q[j] { j += 1 }
        return j == q.count
    }
}

/// The search typed into the launcher: what has been typed so far. Esc clears it (a second Esc
/// is the launcher's own), Backspace takes a character off.
public struct SearchText: Equatable {
    public private(set) var text = ""
    public init() {}
    public var isActive: Bool { !text.isEmpty }

    /// Typed characters (control characters and a leading space are ignored).
    public mutating func type(_ s: String) {
        for ch in s where !(ch.isASCII && (ch.asciiValue ?? 0) < 32) && ch != "\u{7F}" {
            if text.isEmpty && ch.isWhitespace { continue }
            text.append(ch)
        }
    }
    public mutating func backspace() { if !text.isEmpty { text.removeLast() } }
    /// Returns true if there was a search to clear (so Esc did something).
    public mutating func escape() -> Bool { defer { text = "" }; return !text.isEmpty }
}
