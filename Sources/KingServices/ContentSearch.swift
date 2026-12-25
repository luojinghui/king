import Foundation
import FileOneCore

/// Search options of the project search (Aa · ab · .* and the include / exclude globs).
public struct ContentSearchOptions: Sendable, Hashable {
    public var caseSensitive = false
    public var wholeWord = false
    public var regex = false
    /// Comma-separated globs (VS Code 「包含的文件」/「排除的文件」); empty = no restriction.
    public var include = ""
    public var exclude = ""
    public init(caseSensitive: Bool = false, wholeWord: Bool = false, regex: Bool = false,
                include: String = "", exclude: String = "") {
        self.caseSensitive = caseSensitive; self.wholeWord = wholeWord; self.regex = regex
        self.include = include; self.exclude = exclude
    }
}

/// One match. Positions are UTF-16 based (same units as NSString and CodeMirror / JavaScript).
public struct ContentMatch: Sendable, Hashable, Identifiable {
    /// 1-based line of the match start.
    public var line: Int
    /// 0-based UTF-16 column of the match start in its line.
    public var column: Int
    /// UTF-16 length of the match (may run past the line for multi-line regex matches).
    public var length: Int
    /// The matched text.
    public var text: String
    /// Preview of the line around the match: `before` + `match` (clipped to the line) + `after`.
    public var before: String
    public var match: String
    public var after: String
    public var id: String { "\(line):\(column)" }
    public init(line: Int, column: Int, length: Int, text: String, before: String, match: String, after: String) {
        self.line = line; self.column = column; self.length = length; self.text = text
        self.before = before; self.match = match; self.after = after
    }
}

/// All matches in one file.
public struct ContentFileResult: Sendable, Hashable {
    public var key: String
    public var matches: [ContentMatch]
    public init(key: String, matches: [ContentMatch]) { self.key = key; self.matches = matches }
}

/// A finished search.
public struct ContentSearchResult: Sendable {
    /// Files with matches, sorted by key.
    public var files: [ContentFileResult] = []
    public var totalMatches = 0
    /// The match limit was reached; the result is incomplete.
    public var limitHit = false
    public init() {}
}

/// Cancels a running search from any thread (the work runs on GCD worker threads, outside the task).
public final class SearchCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var cancelled = false
    public init() {}
    public var isCancelled: Bool { lock.lock(); defer { lock.unlock() }; return cancelled }
    public func cancel() { lock.lock(); cancelled = true; lock.unlock() }
}

/// Compiled query: a regular expression for literal, whole-word and regex searches.
public struct ContentMatcher: @unchecked Sendable {
    public let query: String
    public let options: ContentSearchOptions
    let regex: NSRegularExpression
    /// UTF-8 needle for the byte prefilter (literal queries only; nil = no prefilter).
    let needle: [UInt8]?

    public enum Failure: Error, Equatable { case empty, invalidRegex(String) }

    public init(query: String, options: ContentSearchOptions) throws(Failure) {
        guard !query.isEmpty else { throw .empty }
        self.query = query
        self.options = options
        var pattern = options.regex ? query : NSRegularExpression.escapedPattern(for: query)
        if options.wholeWord {
            // Like VS Code: a literal only needs a boundary at an end that is a word character ("foo(" matches "foo(bar)").
            let isWord: (Character?) -> Bool = { c in c.map { $0.isLetter || $0.isNumber || $0 == "_" } ?? false }
            let head = options.regex || isWord(query.first), tail = options.regex || isWord(query.last)
            pattern = (head ? "(?<![\\p{L}\\p{N}_])" : "") + "(?:\(pattern))" + (tail ? "(?![\\p{L}\\p{N}_])" : "")
        }
        var opts: NSRegularExpression.Options = [.anchorsMatchLines]
        if !options.caseSensitive { opts.insert(.caseInsensitive) }
        do { regex = try NSRegularExpression(pattern: pattern, options: opts) } catch {
            throw .invalidRegex(L("Invalid regular expression", zh: "无效的正则表达式"))
        }
        // Byte prefilter: exact bytes when case-sensitive; ASCII-folded only for ASCII queries.
        let bytes = Array(query.utf8)
        if options.regex { needle = nil }
        else if options.caseSensitive { needle = bytes }
        else if bytes.allSatisfy({ $0 < 0x80 }) { needle = bytes.map(ContentSearch.lower) }
        else { needle = nil }
    }

    /// Whether `s` contains a match (file names).
    public func matches(_ s: String) -> Bool {
        regex.firstMatch(in: s, range: NSRange(location: 0, length: (s as NSString).length)) != nil
    }
}

/// Text search over file contents (project search). Binary files (NUL in the first 8 KB) and files
/// over `maxFileSize` are skipped. Files are searched in parallel.
public enum ContentSearch {
    public static let maxFileSize = 2 * 1024 * 1024
    public static let defaultLimit = 20_000
    /// Preview context kept before the match (UTF-16 units) and the preview's total budget.
    static let previewBefore = 36
    static let previewLength = 220

    public struct File: Sendable {
        public var key: String
        public var url: URL
        public var size: Int64
        public init(key: String, url: URL, size: Int64) { self.key = key; self.url = url; self.size = size }
    }

    /// Searches `files`, stopping once `limit` matches were collected or the search is cancelled.
    public static func search(_ files: [File], matcher: ContentMatcher, limit: Int = defaultLimit,
                              cancel: SearchCancellation = SearchCancellation()) -> ContentSearchResult {
        let lock = NSLock()
        var found: [ContentFileResult] = []
        var total = 0
        var limitHit = false
        let remaining: () -> Int = { lock.lock(); defer { lock.unlock() }; return limitHit ? 0 : limit - total }
        DispatchQueue.concurrentPerform(iterations: files.count) { i in
            guard !cancel.isCancelled else { return }
            let budget = remaining()
            guard budget > 0 else { return }
            let f = files[i]
            // `size` may be stale (indexed before an edit), so check the bytes actually read.
            guard let data = try? Data(contentsOf: f.url, options: .mappedIfSafe),
                  !data.isEmpty, data.count <= maxFileSize,
                  let ms = matches(in: data, matcher: matcher, max: budget, cancel: cancel), !ms.isEmpty else { return }
            lock.lock()
            let room = limit - total
            if room > 0 {
                let kept = ms.count > room ? Array(ms.prefix(room)) : ms
                found.append(ContentFileResult(key: f.key, matches: kept))
                total += kept.count
                if total >= limit { limitHit = true }
            } else {
                limitHit = true
            }
            lock.unlock()
        }
        var result = ContentSearchResult()
        result.files = found.sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
        result.totalMatches = total
        result.limitHit = limitHit
        return result
    }

    /// All matches in `data` (at most `max`), or nil for binary data.
    static func matches(in data: Data, matcher: ContentMatcher, max: Int,
                        cancel: SearchCancellation? = nil) -> [ContentMatch]? {
        let ok: Bool = data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return false }
            if memchr(base, 0, min(raw.count, 8192)) != nil { return false }
            if let needle = matcher.needle {
                return contains(raw.bindMemory(to: UInt8.self), needle: needle, folded: !matcher.options.caseSensitive)
            }
            return true
        }
        guard ok else { return matcher.needle == nil ? nil : [] }
        let ns: NSString = NSString(data: data, encoding: String.Encoding.utf8.rawValue)
            ?? (String(decoding: data, as: UTF8.self) as NSString)
        return matches(in: ns, matcher: matcher, max: max, cancel: cancel)
    }

    static func matches(in ns: NSString, matcher: ContentMatcher, max: Int,
                        cancel: SearchCancellation? = nil) -> [ContentMatch] {
        var out: [ContentMatch] = []
        var lines: LineIndex?
        matcher.regex.enumerateMatches(in: ns as String, range: NSRange(location: 0, length: ns.length)) { m, _, stop in
            guard let r = m?.range, r.length > 0 else { return }
            if lines == nil { lines = LineIndex(ns) }
            out.append(makeMatch(r, in: ns, lines: lines!))
            if out.count >= max || (out.count % 256 == 0 && cancel?.isCancelled == true) { stop.pointee = true }
        }
        return out
    }

    private static func makeMatch(_ r: NSRange, in ns: NSString, lines: LineIndex) -> ContentMatch {
        let (line, start) = lines.line(containing: r.location)
        var end = lines.end(ofLineStartingAt: start)
        // Drop the \r of CRLF line endings from the preview.
        if end > start, ns.character(at: end - 1) == 13 { end -= 1 }
        let matchEnd = min(NSMaxRange(r), max(end, r.location))
        // Before: up to `previewBefore` units, leading whitespace trimmed, cut on a character boundary.
        var from = max(start, r.location - previewBefore)
        if from > start { from = ns.rangeOfComposedCharacterSequence(at: from).location }
        var before = ns.substring(with: NSRange(location: from, length: r.location - from))
        if from > start { before = "…" + before } else { before = String(before.drop(while: { $0 == " " || $0 == "\t" })) }
        let match = ns.substring(with: NSRange(location: r.location, length: matchEnd - r.location))
        let afterBudget = max(0, previewLength - (matchEnd - from))
        var to = min(end, matchEnd + afterBudget)
        if to < end, to > matchEnd {
            let c = ns.rangeOfComposedCharacterSequence(at: to)
            if c.location < to { to = c.location }
        }
        var after = ns.substring(with: NSRange(location: matchEnd, length: max(0, to - matchEnd)))
        if to < end { after += "…" }
        return ContentMatch(line: line, column: r.location - start, length: r.length,
                            text: ns.substring(with: r), before: before, match: match, after: after)
    }

    /// Byte search: exact, or ASCII case-folded with an already lowercased needle.
    static func contains(_ b: UnsafeBufferPointer<UInt8>, needle: [UInt8], folded: Bool) -> Bool {
        let n = b.count, m = needle.count
        guard m > 0, m <= n else { return false }
        if !folded {
            return needle.withUnsafeBytes { nd in memmem(b.baseAddress!, n, nd.baseAddress!, m) != nil }
        }
        let first = needle[0]
        let firstUpper = first >= 97 && first <= 122 ? first - 32 : first
        var i = 0
        let end = n - m
        while i <= end {
            let c = b[i]
            if c == first || c == firstUpper {
                var j = 1
                while j < m && lower(b[i + j]) == needle[j] { j += 1 }
                if j == m { return true }
            }
            i += 1
        }
        return false
    }

    @inline(__always) static func lower(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }

    /// Index of the match at (`line`, `column`) among the case-insensitive occurrences of `text` in
    /// `source`; used to reveal a match in views without line positions (rendered Markdown).
    public static func occurrence(of text: String, line: Int, column: Int, in source: String) -> Int {
        let ns = source as NSString
        guard !text.isEmpty, line >= 1 else { return 0 }
        let lines = LineIndex(ns)
        let offset = min(ns.length, lines.start(ofLine: line) + column)
        var n = 0
        var search = NSRange(location: 0, length: offset)
        while search.length > 0 {
            let r = ns.range(of: text, options: [.caseInsensitive], range: search)
            if r.location == NSNotFound { break }
            n += 1
            let next = NSMaxRange(r)
            search = NSRange(location: next, length: max(0, offset - next))
        }
        return n
    }
}

/// UTF-16 offsets of line starts ("\n" separated; "\r\n" keeps the "\r" in the line).
struct LineIndex {
    private var starts: [Int] = [0]
    private let length: Int

    init(_ ns: NSString) {
        length = ns.length
        var buf = [unichar](repeating: 0, count: length)
        ns.getCharacters(&buf, range: NSRange(location: 0, length: length))
        for (i, c) in buf.enumerated() where c == 10 { starts.append(i + 1) }
    }

    /// 1-based line and its start offset for `offset`.
    func line(containing offset: Int) -> (Int, Int) {
        var lo = 0, hi = starts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if starts[mid] <= offset { lo = mid } else { hi = mid - 1 }
        }
        return (lo + 1, starts[lo])
    }

    func start(ofLine line: Int) -> Int { starts[min(max(line, 1), starts.count) - 1] }

    /// End of the line (excluding its "\n").
    func end(ofLineStartingAt start: Int) -> Int {
        let (line, _) = self.line(containing: start)
        return line < starts.count ? starts[line] - 1 : length
    }
}

/// VS Code style include / exclude globs (comma separated). A pattern without "/" matches any path
/// component (`*.ts`, `node_modules`); one with "/" is relative to the root (`src/**/*.ts`). Matching
/// a folder matches everything inside it.
public struct PathGlobFilter: Sendable {
    private let include: [NSRegularExpression]
    private let exclude: [NSRegularExpression]

    public init(include: String, exclude: String) {
        self.include = Self.compile(include)
        self.exclude = Self.compile(exclude)
    }

    public var isEmpty: Bool { include.isEmpty && exclude.isEmpty }

    public func allows(_ rel: String) -> Bool {
        if !include.isEmpty && !include.contains(where: { Self.matches($0, rel) }) { return false }
        return !exclude.contains { Self.matches($0, rel) }
    }

    private static func matches(_ re: NSRegularExpression, _ rel: String) -> Bool {
        re.firstMatch(in: rel, range: NSRange(location: 0, length: (rel as NSString).length)) != nil
    }

    static func compile(_ list: String) -> [NSRegularExpression] {
        split(list).compactMap { raw in
            var p = raw.trimmingCharacters(in: .whitespaces)
            if p.hasPrefix("./") { p.removeFirst(2) }
            while p.hasSuffix("/") { p.removeLast() }
            guard !p.isEmpty else { return nil }
            let body = regexBody(p)
            // No "/": any component; otherwise anchored at the root. Either way folders cover their contents.
            let pattern = p.contains("/") ? "^\(body)(?:/.*)?$" : "(?:^|/)\(body)(?:/.*)?$"
            return try? NSRegularExpression(pattern: pattern)
        }
    }

    /// Splits on commas outside `{…}`.
    static func split(_ s: String) -> [String] {
        var out: [String] = [], cur = "", depth = 0
        for ch in s {
            if ch == "{" { depth += 1 } else if ch == "}" { depth = max(0, depth - 1) }
            if ch == ",", depth == 0 { out.append(cur); cur = "" } else { cur.append(ch) }
        }
        out.append(cur)
        return out
    }

    static func regexBody(_ glob: String) -> String {
        var out = ""
        let chars = Array(glob)
        var i = 0, braces = 0
        while i < chars.count {
            let c = chars[i]
            switch c {
            case "*":
                if i + 1 < chars.count, chars[i + 1] == "*" {
                    i += 1
                    if i + 1 < chars.count, chars[i + 1] == "/" { i += 1; out += "(?:.*/)?" } else { out += ".*" }
                } else { out += "[^/]*" }
            case "?": out += "[^/]"
            case "{": braces += 1; out += "(?:"
            case "}" where braces > 0: braces -= 1; out += ")"
            case "," where braces > 0: out += "|"
            case "[":
                if let close = chars[(i + 1)...].firstIndex(of: "]") {
                    var cls = String(chars[(i + 1)..<close])
                    if cls.hasPrefix("!") { cls = "^" + cls.dropFirst() }
                    out += "[\(cls.replacingOccurrences(of: "\\", with: "\\\\"))]"
                    i = close
                } else { out += "\\[" }
            default:
                out += NSRegularExpression.escapedPattern(for: String(c))
            }
            i += 1
        }
        return out
    }
}
