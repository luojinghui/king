import Foundation

/// Where an indexed item lives.
public enum QuickOpenScope: Codable, Hashable, Sendable {
    case library
    case project(UUID)
}

/// One file or folder in the quick open index (05-find-open §2, 09-data DATA-06).
public struct QuickOpenEntry: Codable, Hashable, Sendable {
    public var path: String
    public var name: String
    public var isFolder: Bool
    public var scope: QuickOpenScope
    /// Parent folder relative to the scope root ("" at the root).
    public var folder: String
    public var modified: Double
    /// Markdown: first `#` heading.
    public var title: String?
    /// Markdown: `#`–`###` headings (capped).
    public var headings: [String]

    public init(path: String, name: String, isFolder: Bool, scope: QuickOpenScope, folder: String, modified: Double,
                title: String? = nil, headings: [String] = []) {
        self.path = path; self.name = name; self.isFolder = isFolder; self.scope = scope; self.folder = folder
        self.modified = modified; self.title = title; self.headings = headings
    }

    public var url: URL { URL(fileURLWithPath: path, isDirectory: isFolder) }
    public var type: ItemType { ItemType.forURL(url, isDirectory: isFolder) }
}

/// A search hit: the entry, what matched, and the score (higher is better).
public struct QuickOpenMatch: Sendable, Hashable {
    public var entry: QuickOpenEntry
    public var score: Int
    /// Set when the match came from a Markdown heading rather than the name.
    public var heading: String?
}

/// Fuzzy matching on lowercased unicode scalars: every query character must appear in order; contiguous runs,
/// word starts and early positions score higher. Substring hits get a large bonus.
public enum FuzzyMatcher {
    public typealias Scalars = [Unicode.Scalar]

    public static func prepare(_ s: String) -> Scalars { Array(s.lowercased().unicodeScalars) }

    public static func score(_ q: Scalars, _ s: Scalars) -> Int? {
        guard !q.isEmpty else { return 0 }
        guard q.count <= s.count else { return nil }
        // Substring fast path.
        if let start = firstIndex(of: q, in: s) {
            var score = 1000 - min(start, 50) * 4 - min(s.count - q.count, 100)
            if start == 0 { score += 400 } else if isBoundary(s, start) { score += 200 }
            if q.count == s.count { score += 300 }
            return score
        }
        var qi = 0, score = 0, last = -2, firstHit = -1
        for (i, ch) in s.enumerated() where qi < q.count {
            guard ch == q[qi] else { continue }
            if firstHit < 0 { firstHit = i }
            score += 10
            if i == last + 1 { score += 15 }
            if isBoundary(s, i) { score += 12 }
            last = i
            qi += 1
        }
        guard qi == q.count else { return nil }
        return score - min(firstHit, 30) - (s.count - q.count) / 4
    }

    static func isBoundary(_ s: Scalars, _ i: Int) -> Bool {
        if i == 0 { return true }
        let p = s[i - 1]
        return p == " " || p == "-" || p == "_" || p == "/" || p == "." || p == "·"
    }

    static func firstIndex(of q: Scalars, in s: Scalars) -> Int? {
        guard q.count <= s.count else { return nil }
        let first = q[0]
        var i = 0
        let end = s.count - q.count
        while i <= end {
            if s[i] == first {
                var j = 1
                while j < q.count && s[i + j] == q[j] { j += 1 }
                if j == q.count { return i }
            }
            i += 1
        }
        return nil
    }
}

/// File-name and Markdown-heading index of the library and projects, cached in `Caches/King/quickopen.json`
/// (rebuildable). Scans run off the main thread; searching is synchronous and takes a few ms for 10k entries.
public final class QuickOpenIndex: @unchecked Sendable {
    /// Per-scope cap so a huge project can't stall the index.
    public static let scopeLimit = 30_000
    static let headingLimit = 30
    static let headingReadBytes = 96 * 1024

    struct Prepared {
        var entry: QuickOpenEntry
        var name: FuzzyMatcher.Scalars
        var title: FuzzyMatcher.Scalars
        var path: FuzzyMatcher.Scalars
        var headings: [FuzzyMatcher.Scalars]
    }

    private struct CacheFile: Codable { var version: Int; var entries: [QuickOpenEntry] }

    public let cacheURL: URL?
    private let state = Locked<[QuickOpenScope: [Prepared]]>([:])

    private let cacheLoaded = Locked(false)

    /// `loadCacheNow: false` defers reading the cache to `loadCacheIfNeeded()` (call it off the main thread:
    /// a large index takes a noticeable moment to decode).
    public init(cacheURL: URL? = KingDirectories.standard.caches.appendingPathComponent("quickopen.json"),
                loadCacheNow: Bool = true) {
        self.cacheURL = cacheURL
        if loadCacheNow { loadCacheIfNeeded() }
    }

    /// Reads the cache once; scopes already rebuilt in memory are kept.
    public func loadCacheIfNeeded() {
        let first = cacheLoaded.withLock { done -> Bool in
            defer { done = true }
            return !done
        }
        if first { loadCache() }
    }

    public var count: Int { state.current.values.reduce(0) { $0 + $1.count } }
    public var scopes: Set<QuickOpenScope> { Set(state.current.keys) }

    public func entries(in scope: QuickOpenScope) -> [QuickOpenEntry] { state.current[scope]?.map(\.entry) ?? [] }

    // MARK: Build

    /// Rescans `root` for `scope`, reusing headings of unchanged Markdown files, then persists the cache.
    /// `isIgnored(name, relativePath, isDirectory)` filters items (hidden files, `.king`, gitignore…).
    /// `persist: false` skips writing the cache (callers rebuilding several scopes save once at the end).
    public func rebuild(scope: QuickOpenScope, root: URL, persist: Bool = true,
                       isIgnored: (String, String, Bool) -> Bool = { name, _, _ in name.hasPrefix(".") }) {
        let previous = Dictionary((state.current[scope] ?? []).map { ($0.entry.path, $0.entry) }, uniquingKeysWith: { a, _ in a })
        let entries = Self.scan(scope: scope, root: root, previous: previous, isIgnored: isIgnored)
        replace(scope: scope, with: entries)
        if persist { saveCache() }
    }

    /// Replaces a scope's entries (tests and incremental updates).
    public func replace(scope: QuickOpenScope, with entries: [QuickOpenEntry]) {
        let prepared = entries.map(Self.prepare)
        state.withLock { $0[scope] = prepared }
    }

    /// Drops scopes no longer present (removed projects).
    public func retain(scopes keep: Set<QuickOpenScope>) {
        let changed = state.withLock { map -> Bool in
            let before = map.count
            map = map.filter { keep.contains($0.key) }
            return map.count != before
        }
        if changed { saveCache() }
    }

    static func scan(scope: QuickOpenScope, root: URL, previous: [String: QuickOpenEntry],
                     isIgnored: (String, String, Bool) -> Bool) -> [QuickOpenEntry] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey, .contentModificationDateKey]
        var out: [QuickOpenEntry] = []
        var queue: [(URL, String)] = [(root.standardizedFileURL, "")]
        while let next = queue.popLast() {
            let (dir, rel) = next
            guard let urls = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: []) else { continue }
            for url in urls {
                let name = url.lastPathComponent
                let v = try? url.resourceValues(forKeys: Set(keys))
                let isDir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
                let childRel = rel.isEmpty ? name : rel + "/" + name
                if isIgnored(name, childRel, isDir) { continue }
                let modified = v?.contentModificationDate?.timeIntervalSince1970 ?? 0
                var entry = QuickOpenEntry(path: url.path, name: name, isFolder: isDir, scope: scope, folder: rel,
                                           modified: modified)
                if !isDir, ItemType.forURL(url, isDirectory: false) == .md {
                    if let old = previous[url.path], old.modified == modified {
                        entry.title = old.title; entry.headings = old.headings
                    } else {
                        (entry.title, entry.headings) = headings(of: url)
                    }
                }
                out.append(entry)
                if out.count >= scopeLimit { return out }
                if isDir { queue.append((url, childRel)) }
            }
        }
        return out
    }

    /// First `#` heading and `#`–`###` headings outside code fences.
    static func headings(of url: URL) -> (String?, [String]) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return (nil, []) }
        defer { try? handle.close() }
        let data = (try? handle.read(upToCount: headingReadBytes)) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        return parseHeadings(text)
    }

    public static func parseHeadings(_ text: String) -> (title: String?, headings: [String]) {
        var title: String?
        var out: [String] = []
        var inFence = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: true) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { inFence.toggle(); continue }
            guard !inFence, line.hasPrefix("#") else { continue }
            let level = line.prefix(while: { $0 == "#" }).count
            guard level <= 3 else { continue }
            let rest = line.dropFirst(level)
            guard rest.first == " " else { continue }
            let h = rest.trimmingCharacters(in: CharacterSet(charactersIn: " #"))
            guard !h.isEmpty else { continue }
            if level == 1 && title == nil { title = h }
            out.append(h)
            if out.count >= headingLimit { break }
        }
        return (title, out)
    }

    static func prepare(_ e: QuickOpenEntry) -> Prepared {
        Prepared(entry: e, name: FuzzyMatcher.prepare(e.name), title: FuzzyMatcher.prepare(e.title ?? ""),
                 path: FuzzyMatcher.prepare(e.folder.isEmpty ? e.name : e.folder + "/" + e.name),
                 headings: e.headings.map(FuzzyMatcher.prepare))
    }

    // MARK: Search

    /// Best `limit` matches. Space-separated tokens must all match; a token containing `/` matches the
    /// relative path (`2026/方案`). Name hits beat title hits, which beat heading hits.
    public func search(_ query: String, limit: Int = 9) -> [QuickOpenMatch] {
        let tokens = query.split(whereSeparator: { $0 == " " }).map { Token(FuzzyMatcher.prepare(String($0))) }
        guard !tokens.isEmpty, limit > 0 else { return [] }
        let lists = Array(state.current.values)
        // Keep only the best `limit` hits as (score, list, index, heading) — no per-hit allocations.
        var top: [(score: Int, list: Int, index: Int, heading: Int)] = []
        top.reserveCapacity(limit + 1)
        func better(_ a: (score: Int, list: Int, index: Int, heading: Int), _ b: (score: Int, list: Int, index: Int, heading: Int)) -> Bool {
            if a.score != b.score { return a.score > b.score }
            let ea = lists[a.list][a.index], eb = lists[b.list][b.index]
            if ea.name.count != eb.name.count { return ea.name.count < eb.name.count }
            return ea.entry.modified > eb.entry.modified
        }
        for (li, list) in lists.enumerated() {
            for i in list.indices {
                guard let (score, heading) = Self.match(list[i], tokens) else { continue }
                let hit = (score: score, list: li, index: i, heading: heading)
                if top.count == limit, let last = top.last, !better(hit, last) { continue }
                let at = top.firstIndex { better(hit, $0) } ?? top.count
                top.insert(hit, at: at)
                if top.count > limit { top.removeLast() }
            }
        }
        return top.map { h in
            let p = lists[h.list][h.index]
            var heading = h.heading >= 0 ? p.entry.headings[h.heading] : nil
            if heading == p.entry.title { heading = nil }
            return QuickOpenMatch(entry: p.entry, score: h.score, heading: heading)
        }
    }

    struct Token {
        var scalars: FuzzyMatcher.Scalars
        var isPath: Bool
        init(_ s: FuzzyMatcher.Scalars) { scalars = s; isPath = s.contains("/") }
    }

    /// Score and the index of the heading that matched (-1: none).
    static func match(_ p: Prepared, _ tokens: [Token]) -> (Int, Int)? {
        var total = 0
        var heading = -1
        for t in tokens {
            var best: Int?
            if t.isPath {
                best = FuzzyMatcher.score(t.scalars, p.path)
            } else {
                if let s = FuzzyMatcher.score(t.scalars, p.name) { best = s + 200 }
                if !p.title.isEmpty, let s = FuzzyMatcher.score(t.scalars, p.title), s + 120 > (best ?? .min) { best = s + 120 }
                if best == nil || best! < 900 {
                    for (i, h) in p.headings.enumerated() {
                        if let s = FuzzyMatcher.score(t.scalars, h), s > (best ?? .min) {
                            best = s
                            heading = i
                        }
                    }
                }
                if best == nil, let s = FuzzyMatcher.score(t.scalars, p.path) { best = s - 100 }
            }
            guard let b = best else { return nil }
            total += b
        }
        return (total + (p.entry.isFolder ? 0 : 5), heading)
    }

    // MARK: Cache

    private func loadCache() {
        guard let cacheURL, let file = FileIO.readJSON(CacheFile.self, from: cacheURL), file.version == 1 else { return }
        var map: [QuickOpenScope: [Prepared]] = [:]
        for e in file.entries { map[e.scope, default: []].append(Self.prepare(e)) }
        // Scopes rebuilt or replaced before the cache was read are newer than the cache.
        state.withLock { current in current = map.merging(current) { _, new in new } }
    }

    public func saveCache() {
        guard let cacheURL else { return }
        let entries = state.current.values.flatMap { $0.map(\.entry) }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileIO.writeJSON(CacheFile(version: 1, entries: entries), to: cacheURL, pretty: false)
    }

    /// Deletes the cache file and the in-memory index (Settings → 清除缓存).
    public func clear() {
        cacheLoaded.withLock { $0 = true }
        state.withLock { $0 = [:] }
        if let cacheURL { try? FileManager.default.removeItem(at: cacheURL) }
    }
}
