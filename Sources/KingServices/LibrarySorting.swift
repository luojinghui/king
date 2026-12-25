import Foundation

/// Gallery sections of one folder (02-library §2.2). Each child appears exactly once.
public struct GallerySections: Equatable, Sendable {
    /// Pinned files (not folders).
    public var pinned: [LibraryItem]
    /// Folders in the order shared with the sidebar (`LibrarySorting.folders`).
    public var folders: [LibraryItem]
    /// All other files.
    public var documents: [LibraryItem]
    /// Ids of pinned items rendered as wide cards (first two: markdown with cover, canvas or flow).
    public var wideIDs: Set<UUID>

    public var isEmpty: Bool { pinned.isEmpty && folders.isEmpty && documents.isEmpty }
    public var all: [LibraryItem] { pinned + folders + documents }

    /// Without a pinned section: pinned files lead the documents (the Space page has a 置顶 tab instead).
    public var mergingPinned: GallerySections {
        GallerySections(pinned: [], folders: folders, documents: pinned + documents, wideIDs: [])
    }
}

/// Moves within an ordered id list (sidebar drag to reorder).
public enum ListReorder {
    /// `ids` with `moving` placed right before `target` (nil = at the end). Unknown ids or `moving == target` change nothing.
    public static func place<ID: Equatable>(_ moving: ID, before target: ID?, in ids: [ID]) -> [ID] {
        guard moving != target, ids.contains(moving) else { return ids }
        var rest = ids.filter { $0 != moving }
        guard let target else { return rest + [moving] }
        guard let i = rest.firstIndex(of: target) else { return ids }
        rest.insert(moving, at: i)
        return rest
    }
}

/// Sorting and grouping rules for library listings.
public enum LibrarySorting {
    /// Sorts items: modified/created newest first, name in natural (Finder) order, manual by `order`
    /// (unlisted items follow, newest first). With `pinnedFirst`, pinned items lead.
    public static func sort(_ items: [LibraryItem], by mode: SortMode, manualOrder: [UUID] = [],
                            pinnedFirst: Bool = false) -> [LibraryItem] {
        let rank = Dictionary(manualOrder.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        func byName(_ a: LibraryItem, _ b: LibraryItem) -> Bool {
            a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
        let sorted = items.sorted { a, b in
            if pinnedFirst, a.isPinned != b.isPinned { return a.isPinned }
            switch mode {
            case .modified: return a.modified != b.modified ? a.modified > b.modified : byName(a, b)
            case .created: return a.created != b.created ? a.created > b.created : byName(a, b)
            case .name: return byName(a, b)
            case .manual:
                switch (rank[a.id], rank[b.id]) {
                case let (x?, y?): return x < y
                case (_?, nil): return true
                case (nil, _?): return false
                case (nil, nil): return a.modified != b.modified ? a.modified > b.modified : byName(a, b)
                }
            }
        }
        return sorted
    }

    /// Subfolders in the one order shared by the sidebar tree and the gallery, whatever the sort mode:
    /// as dragged (`order`; folders not in it follow by name), or pinned first then by name when never dragged.
    public static func folders(_ items: [LibraryItem], order: [UUID] = []) -> [LibraryItem] {
        let folders = items.filter(\.isFolder)
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { a, _ in a })
        let dragged = folders.contains { rank[$0.id] != nil }
        return folders.sorted { a, b in
            if dragged {
                let x = rank[a.id] ?? .max, y = rank[b.id] ?? .max
                if x != y { return x < y }
            } else if a.isPinned != b.isPinned {
                return a.isPinned
            }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Flat listing (gallery list view): folders in their shared order, then the files sorted by `mode`.
    public static func list(_ items: [LibraryItem], by mode: SortMode, manualOrder: [UUID] = [],
                            pinnedFirst: Bool = false) -> [LibraryItem] {
        folders(items, order: manualOrder)
            + sort(items.filter { !$0.isFolder }, by: mode, manualOrder: manualOrder, pinnedFirst: pinnedFirst)
    }

    /// Splits a folder listing into pinned / folders / documents; files are sorted by `mode`.
    public static func sections(_ items: [LibraryItem], by mode: SortMode, manualOrder: [UUID] = []) -> GallerySections {
        let ordered = sort(items, by: mode, manualOrder: manualOrder)
        let pinned = ordered.filter { !$0.isFolder && $0.isPinned }
        let folders = folders(items, order: manualOrder)
        let documents = ordered.filter { !$0.isFolder && !$0.isPinned }
        let wide = pinned.filter { ($0.type == .md && $0.meta.cover != nil) || $0.type.isBoard }.prefix(2).map(\.id)
        return GallerySections(pinned: pinned, folders: folders, documents: documents, wideIDs: Set(wide))
    }

    /// Case- and diacritic-insensitive name filter (⌘F in the gallery).
    public static func filter(_ items: [LibraryItem], query: String) -> [LibraryItem] {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        let opts: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]
        // 「#标签」 matches tags only; plain text matches the name or any tag.
        if q.hasPrefix("#") {
            let tag = String(q.dropFirst())
            guard !tag.isEmpty else { return items.filter { !$0.meta.tags.isEmpty } }
            return items.filter { $0.meta.tags.contains { $0.range(of: tag, options: opts) != nil } }
        }
        return items.filter { item in
            item.name.range(of: q, options: opts) != nil || item.meta.tags.contains { $0.range(of: q, options: opts) != nil }
        }
    }
}
