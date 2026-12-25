import Foundation
import Observation
import CryptoKit
import FileOneCore
import KingServices

/// SwiftUI (DeveloperToolsSupport) also exports `LibraryItem`; views use this alias.
typealias KingItem = LibraryItem

/// What the shell needs from the library: its root, folder listings and counts for the sidebar.
@MainActor
protocol LibraryProviding: AnyObject {
    var rootURL: URL { get }
    /// Bumped whenever listings may have changed; views read it to re-render.
    var version: Int { get }
    /// Visible children: folders (same order as `subfolders`), then files by name.
    func children(of folder: URL) -> [URL]
    /// Visible child folders in the order shared by the sidebar and the gallery.
    func subfolders(of folder: URL) -> [URL]
    func isFolder(_ url: URL) -> Bool
    var pinnedCount: Int { get }
    var trashCount: Int { get }
    /// Re-reads the disk (after file operations made outside the store).
    func refresh()
}

extension LibraryProviding {
    func contains(_ url: URL) -> Bool { FileService.isAncestor(rootURL, of: url) }

    /// Folders from the library root (inclusive) down to `url`'s folder.
    func ancestorFolders(of url: URL) -> [URL] {
        guard contains(url) else { return [] }
        var out: [URL] = []
        var cur = isFolder(url) ? url.standardizedFileURL : url.standardizedFileURL.deletingLastPathComponent()
        while FileService.isAncestor(rootURL, of: cur) {
            out.insert(cur, at: 0)
            if cur.path == rootURL.standardizedFileURL.path { break }
            cur = cur.deletingLastPathComponent()
        }
        return out
    }
}

/// Bottom toast (spec 02 §6–7): message plus an optional action (撤销 / 打开 / 查看).
struct LibraryToast: Identifiable {
    let id = UUID()
    var message: String
    var actionTitle: String?
    var action: (@MainActor () -> Void)?
    /// 0…1 while an import runs.
    var progress: Double?
}

/// The library (spec 02), backed by `KingServices.LibraryStore` and kept live by FSEvents.
/// Also holds gallery UI state shared by the gallery, sidebar and inspector.
@MainActor @Observable
final class KingLibrary: LibraryProviding {
    static var inboxName: String { KingLayout.inboxName }

    let store: LibraryStore
    @ObservationIgnored let thumbnails = ThumbnailService()
    @ObservationIgnored private var watcher: WatchService?

    // Gallery UI state.
    var toast: LibraryToast?
    /// Paths that play the 1.8 s `fresh` glow.
    var fresh: Set<String> = []
    /// Item being renamed inline in the gallery.
    var renamingURL: URL?
    var renameError: String?
    /// Quick Look overlay target.
    var quickLookURL: URL?
    /// Path of the folder card / sidebar row under a drag.
    var dropTargetPath: String?
    /// ⌘F filter of the visible gallery.
    var filterQuery = ""
    /// The 「全部 / 最近 / 置顶」 control that has keyboard focus.
    @ObservationIgnored var spaceTabsFocus: UUID?

    @ObservationIgnored private var cache: [String: [LibraryItem]] = [:]
    @ObservationIgnored private var folderCache: [String: [URL]] = [:]
    @ObservationIgnored private var cacheRevision = -1
    @ObservationIgnored private var toastTask: Task<Void, Never>?
    @ObservationIgnored var summaries: [String: CardSummary] = [:]

    @ObservationIgnored private var rootObserver: NSObjectProtocol?

    init(root: URL? = nil) {
        store = LibraryStore(root: (root ?? AppSettings.shared.libraryURL).standardizedFileURL)
        try? store.initializeIfNeeded()
        startWatching()
        // Settings → 文库 → 更改… moves or switches the root, then posts this (spec 08 §4).
        rootObserver = NotificationCenter.default.addObserver(forName: .kingLibraryRootDidChange, object: nil,
                                                              queue: .main) { [weak self] note in
            guard let url = note.object as? URL else { return }
            MainActor.assumeIsolated { self?.switchRoot(to: url) }
        }
    }

    /// Points the library at a new root (already moved or chosen by the settings flow).
    func switchRoot(to url: URL) {
        guard url.standardizedFileURL.path != rootURL.path else { return }
        try? store.switchRoot(to: url.standardizedFileURL)
        try? store.initializeIfNeeded()
        cache.removeAll()
        folderCache.removeAll()
        summaries.removeAll()
        startWatching()
    }

    var rootURL: URL { store.root.standardizedFileURL }
    var version: Int { store.revision }

    private func startWatching() {
        watcher?.stop()
        let w = WatchService(roots: [store.root], ignoredComponents: [KingLayout.privateFolder])
        w.start { urls in
            Task { @MainActor [weak self] in
                self?.store.externalChange()
                BoardController.filesDidChange(Array(urls))
            }
        }
        watcher = w
    }

    // MARK: Listing

    private func validateCache() {
        if cacheRevision != store.revision { cache.removeAll(); folderCache.removeAll(); cacheRevision = store.revision }
    }

    /// Direct children with ids and metadata. Folders outside the library get synthetic ids.
    func items(in folder: URL) -> [LibraryItem] {
        let _ = store.revision
        validateCache()
        let key = folder.standardizedFileURL.path
        if let hit = cache[key] { return hit }
        let out: [LibraryItem]
        if contains(folder) {
            out = (try? store.items(in: folder.standardizedFileURL)) ?? []
        } else {
            out = FileService.list(folder).filter { !$0.name.hasPrefix(".") }.compactMap { Self.externalItem($0.url) }
        }
        cache[key] = out
        return out
    }

    static func externalItem(_ url: URL) -> LibraryItem? {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
        let isDir = v.isDirectory ?? false
        let digest = Array(Insecure.MD5.hash(data: Data(url.standardizedFileURL.path.utf8)))
        let id = UUID(uuid: (digest[0], digest[1], digest[2], digest[3], digest[4], digest[5], digest[6], digest[7],
                             digest[8], digest[9], digest[10], digest[11], digest[12], digest[13], digest[14], digest[15]))
        return LibraryItem(id: id, url: url, name: url.lastPathComponent, type: ItemType.forURL(url, isDirectory: isDir),
                           created: v.creationDate ?? Date(), modified: v.contentModificationDate ?? Date(),
                           size: Int64(v.fileSize ?? 0),
                           childCount: isDir ? FileService.list(url).count : nil, meta: ItemMeta())
    }

    func item(at url: URL) -> LibraryItem? {
        let path = url.standardizedFileURL.path
        if let hit = items(in: url.deletingLastPathComponent()).first(where: { $0.url.standardizedFileURL.path == path }) {
            return hit
        }
        return contains(url) ? store.item(at: url) : Self.externalItem(url)
    }

    func children(of folder: URL) -> [URL] {
        subfolders(of: folder) + items(in: folder).filter { !$0.isFolder }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map(\.url)
    }

    func subfolders(of folder: URL) -> [URL] {
        let items = items(in: folder)
        let key = folder.standardizedFileURL.path
        if let hit = folderCache[key] { return hit }
        let out = LibrarySorting.folders(items, order: sort(of: folder).order).map(\.url)
        folderCache[key] = out
        return out
    }

    func isFolder(_ url: URL) -> Bool { FileService.isDirectory(url) && !FileService.isPackage(url) }

    var pinnedItems: [LibraryItem] { let _ = store.revision; return store.pinnedItems() }
    var pinnedCount: Int { pinnedItems.count }
    var trashEntries: [TrashEntry] { let _ = store.revision; return store.trash.entries }
    var trashCount: Int { trashEntries.count }

    func refresh() { store.touch() }

    // MARK: Sorting (per folder, in metadata)

    func sort(of folder: URL) -> (mode: SortMode, pinnedFirst: Bool, order: [UUID]) {
        let _ = store.revision
        return contains(folder) ? store.sortMode(of: folder) : (.name, false, [])
    }

    func setSort(_ mode: SortMode, pinnedFirst: Bool, for folder: URL) {
        guard contains(folder) else { return }
        let cur = store.sortMode(of: folder)
        guard cur.mode != mode || cur.pinnedFirst != pinnedFirst else { return }
        store.setSort(mode, pinnedFirst: pinnedFirst, for: folder)
    }

    // MARK: Feedback

    func showToast(_ message: String, action: String? = nil, duration: Double = 5,
                   perform: (@MainActor () -> Void)? = nil) {
        toast = LibraryToast(message: message, actionTitle: action, action: perform)
        toastTask?.cancel()
        toastTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(duration))
            guard !Task.isCancelled else { return }
            self?.toast = nil
        }
    }

    func markFresh(_ urls: [URL]) {
        let paths = Set(urls.map(\.standardizedFileURL.path))
        fresh.formUnion(paths)
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.9))
            self?.fresh.subtract(paths)
        }
    }

    func isFresh(_ url: URL) -> Bool { fresh.contains(url.standardizedFileURL.path) }
}

/// ⌘F in a gallery filters the cards (spec 02 §8, 05 §1.1).
@MainActor
final class GalleryFilterTarget: FindTarget {
    weak var library: KingLibrary?
    var count: (String) -> Int = { _ in 0 }

    init(library: KingLibrary) { self.library = library }

    func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
        library?.filterQuery = q
        let n = count(q)
        return (n, n == 0 ? 0 : ((index % n) + n) % n)
    }

    func clearFind() { library?.filterQuery = "" }
}
