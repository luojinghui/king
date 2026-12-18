import Foundation

/// A content hit: the first matching line (1-based) and its trimmed text.
public struct ContentSearchHit: Sendable, Hashable {
    public var line: Int
    public var snippet: String
    public init(line: Int, snippet: String) { self.line = line; self.snippet = snippet }
}

/// Plain-text search over file contents (project outline filter). Byte-level, ASCII case-insensitive,
/// UTF-8 query; binary files (NUL in the first 8 KB) and files over `maxFileSize` are skipped.
public enum ContentSearch {
    public static let maxFileSize = 1 * 1024 * 1024
    public static let snippetLength = 120

    public struct File: Sendable {
        public var key: String
        public var url: URL
        public var size: Int64
        public init(key: String, url: URL, size: Int64) { self.key = key; self.url = url; self.size = size }
    }

    /// Searches `files` in order, stopping after `limit` hits or when `isCancelled` returns true.
    public static func search(_ files: [File], query: String, limit: Int = 5000,
                              isCancelled: () -> Bool = { false }) -> [String: ContentSearchHit] {
        let needle = Array(query.utf8).map(lower)
        guard !needle.isEmpty else { return [:] }
        var out: [String: ContentSearchHit] = [:]
        for f in files {
            if out.count >= limit || isCancelled() { break }
            // `size` may be stale (indexed before an edit), so check the bytes actually read.
            guard let data = try? Data(contentsOf: f.url, options: .mappedIfSafe),
                  !data.isEmpty, data.count <= maxFileSize else { continue }
            if let hit = firstHit(in: data, needle: needle) { out[f.key] = hit }
        }
        return out
    }

    /// First match of an already lowercased needle in `data`, or nil (also nil for binary data).
    static func firstHit(in data: Data, needle: [UInt8]) -> ContentSearchHit? {
        data.withUnsafeBytes { (raw: UnsafeRawBufferPointer) -> ContentSearchHit? in
            let b = raw.bindMemory(to: UInt8.self)
            let n = b.count, m = needle.count
            guard m <= n else { return nil }
            if memchr(raw.baseAddress!, 0, min(n, 8192)) != nil { return nil }
            let first = needle[0]
            let firstUpper = first >= 97 && first <= 122 ? first - 32 : first
            var i = 0
            let end = n - m
            while i <= end {
                let c = b[i]
                if c == first || c == firstUpper {
                    var j = 1
                    while j < m && lower(b[i + j]) == needle[j] { j += 1 }
                    if j == m { return hit(b, at: i) }
                }
                i += 1
            }
            return nil
        }
    }

    private static func hit(_ b: UnsafeBufferPointer<UInt8>, at i: Int) -> ContentSearchHit {
        var line = 1
        var start = 0
        for k in 0..<i where b[k] == 10 { line += 1; start = k + 1 }
        var stop = i
        while stop < b.count && b[stop] != 10 && b[stop] != 13 { stop += 1 }
        // Keep the snippet short, centred loosely on the match.
        let from = max(start, i - 40)
        let to = min(stop, from + snippetLength * 3)
        var text = String(decoding: UnsafeBufferPointer(rebasing: b[from..<to]), as: UTF8.self)
            .trimmingCharacters(in: .whitespaces)
        text = text.replacingOccurrences(of: "\u{FFFD}", with: "")
        if text.count > snippetLength { text = String(text.prefix(snippetLength)) + "…" }
        if from > start { text = "…" + text }
        return ContentSearchHit(line: line, snippet: text)
    }

    @inline(__always) static func lower(_ c: UInt8) -> UInt8 { c >= 65 && c <= 90 ? c + 32 : c }
}
