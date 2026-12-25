import Foundation

/// Rules of the recent files list (spec/v7/17-space-nav.md §4): newest first, one entry per file.
public enum RecentList {
    public static let limit = 200
    /// Autosaves of the file already on top don't rewrite the list more often than this.
    public static let refreshInterval: TimeInterval = 60

    /// Whether opening or saving `path` now would leave the list as good as it is.
    public static func isCurrent(_ path: String, first: (path: String, date: Date)?, now: Date = Date()) -> Bool {
        guard let first, first.path == path else { return false }
        return (0..<refreshInterval).contains(now.timeIntervalSince(first.date))
    }

    /// Puts `entry` on top, dropping older entries of the same file and whatever exceeds the limit.
    public static func placing<Entry>(_ entry: Entry, in entries: [Entry], path: (Entry) -> String) -> [Entry] {
        let key = path(entry)
        return Array(([entry] + entries.filter { path($0) != key }).prefix(limit))
    }
}
