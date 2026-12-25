import Foundation
import Observation
import FileOneCore

/// The library: a real folder (default `~/Documents/King`) plus its `.king` data (02-library §1).
///
/// Owns the per-library services (identity, metadata, trash, file operations) and rebuilds them when the root
/// changes. UI observes `revision`, bumped after every in-app change or external change notification.
@MainActor @Observable
public final class LibraryStore {
    public private(set) var root: URL
    /// Bumped whenever library content or metadata changed; observe it to refresh views.
    public private(set) var revision = 0
    /// Show dot-files (`.king` is never shown).
    public var showHiddenFiles = false

    @ObservationIgnored public private(set) var identity: FileIdentityService
    @ObservationIgnored public private(set) var metadata: MetadataStore
    @ObservationIgnored public private(set) var trash: TrashService
    @ObservationIgnored public private(set) var operations: FileOperations

    public init(root: URL = KingDirectories.defaultLibraryRoot) {
        self.root = root
        let s = Self.makeServices(root)
        identity = s.0; metadata = s.1; trash = s.2; operations = s.3
    }

    private static func makeServices(_ root: URL) -> (FileIdentityService, MetadataStore, TrashService, FileOperations) {
        let identity = FileIdentityService(root: root)
        let metadata = MetadataStore(root: root)
        return (identity, metadata, TrashService(root: root, identity: identity, metadata: metadata),
                FileOperations(root: root, identity: identity, metadata: metadata))
    }

    public var privateFolder: URL { root.appendingPathComponent(KingLayout.privateFolder, isDirectory: true) }
    public var inbox: URL {
        for name in KingLayout.inboxNames {
            let url = root.appendingPathComponent(name, isDirectory: true)
            if FileIO.isDirectory(url) { return url }
        }
        return root.appendingPathComponent(KingLayout.inboxName, isDirectory: true)
    }
    public var exists: Bool { FileIO.isDirectory(root) }
    public var isInitialized: Bool { FileIO.isDirectory(privateFolder) }

    // MARK: Setup

    /// Creates the library on first run: root, `收件箱/`, `欢迎使用 King.md` (pinned, 👋, teal) and `.king/`.
    /// Existing libraries only get a missing `.king/`. Returns true when the root was newly created.
    @discardableResult
    public func initializeIfNeeded() throws -> Bool {
        let fm = FileManager.default
        let fresh = !FileIO.exists(root)
        // `.king/library.json` marks a library King has initialized; folders it never set up get the welcome kit once.
        let marker = privateFolder.appendingPathComponent("library.json")
        if fresh || !LibraryRelocation.isNonEmptyDirectory(root) || !FileIO.exists(marker) {
            try fm.createDirectory(at: inbox, withIntermediateDirectories: true)
            let welcomeExists = KingLayout.welcomeNames.contains { FileIO.exists(root.appendingPathComponent($0)) }
            let welcome = root.appendingPathComponent(KingLayout.welcomeName)
            if !welcomeExists {
                try Data(KingLayout.welcomeContent.utf8).write(to: welcome)
                try fm.createDirectory(at: privateFolder, withIntermediateDirectories: true)
                if let id = identity.id(for: welcome) {
                    metadata.set(ItemMeta(pinned: true, color: .teal, emoji: "👋"), for: id)
                }
                if let id = identity.id(for: inbox) {
                    metadata.set(ItemMeta(color: .slate, desc: KingLayout.inboxDescription), for: id)
                }
            }
        }
        try fm.createDirectory(at: privateFolder, withIntermediateDirectories: true)
        if !FileIO.exists(marker) { try Data(#"{"version":1}"#.utf8).write(to: marker) }
        touch()
        return fresh
    }

    /// Points the store at another root ("只切换"): loads its `.king` or initializes a new library there.
    public func switchRoot(to newRoot: URL) throws {
        root = newRoot
        let s = Self.makeServices(newRoot)
        identity = s.0; metadata = s.1; trash = s.2; operations = s.3
        try initializeIfNeeded()
    }

    /// Moves the library to `newRoot` (with progress, rollback on failure), then switches to it.
    public func relocate(to newRoot: URL, progress: (@Sendable (RelocationProgress) -> Void)? = nil) async throws {
        let moved = try await LibraryRelocation(from: root, to: newRoot).run(progress: progress)
        try switchRoot(to: moved)
        metadata.reload()
    }

    /// Call after external changes (WatchService): re-links ids and reloads metadata/trash.
    @discardableResult
    public func externalChange() -> ReconcileReport {
        let report = identity.reconcile()
        metadata.reload()
        trash.reload()
        touch()
        return report
    }

    /// Bumps `revision`.
    public func touch() { revision &+= 1 }

    // MARK: Listing

    /// Whether a child name is shown in listings.
    public func isVisible(name: String) -> Bool {
        if name == KingLayout.privateFolder || name == ".DS_Store" { return false }
        if name.hasPrefix(".") { return showHiddenFiles }
        return true
    }

    /// Direct children of `folder` (default: root) with ids and metadata.
    public func items(in folder: URL? = nil) throws -> [LibraryItem] {
        let dir = folder ?? root
        let keys: [URLResourceKey] = [.isDirectoryKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey]
        let urls = try FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: keys, options: [])
            .filter { isVisible(name: $0.lastPathComponent) }
        let ids = identity.ids(for: urls)
        return urls.compactMap { url in ids[url].flatMap { makeItem(url, id: $0, keys: keys) } }
    }

    /// One item by URL (assigns an id if needed).
    public func item(at url: URL) -> LibraryItem? {
        guard let id = identity.id(for: url) else { return nil }
        return makeItem(url, id: id, keys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey])
    }

    /// Item for an id, when the file exists.
    public func item(id: UUID) -> LibraryItem? {
        guard let url = identity.resolve(id) else { return nil }
        return makeItem(url, id: id, keys: [.isDirectoryKey, .creationDateKey, .contentModificationDateKey, .fileSizeKey])
    }

    private func makeItem(_ url: URL, id: UUID, keys: [URLResourceKey]) -> LibraryItem? {
        guard let v = try? url.resourceValues(forKeys: Set(keys)) else { return nil }
        let isDir = v.isDirectory ?? false
        var count: Int?
        if isDir {
            count = ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).filter(isVisible(name:)).count
        }
        return LibraryItem(id: id, url: url, name: url.lastPathComponent, type: ItemType.forURL(url, isDirectory: isDir),
                           created: v.creationDate ?? v.contentModificationDate ?? Date(),
                           modified: v.contentModificationDate ?? Date(),
                           size: Int64(v.fileSize ?? 0), childCount: count, meta: metadata.meta(for: id))
    }

    /// Sort settings of a folder (defaults: modified, pinned-first off).
    public func sortMode(of folder: URL) -> (mode: SortMode, pinnedFirst: Bool, order: [UUID]) {
        guard let id = folderID(folder) else { return (.modified, false, []) }
        let m = metadata.meta(for: id)
        return (m.sort ?? .modified, m.pinnedFirst ?? false, m.order ?? [])
    }

    /// Remembers the sort mode of a folder.
    public func setSort(_ mode: SortMode, pinnedFirst: Bool? = nil, for folder: URL) {
        guard let id = folderID(folder) else { return }
        metadata.update(id) { m in
            m.sort = mode
            if let pinnedFirst { m.pinnedFirst = pinnedFirst }
        }
        touch()
    }

    /// Saves the manual order (switches the folder to `.manual`).
    public func setManualOrder(_ ids: [UUID], for folder: URL) {
        guard let id = folderID(folder) else { return }
        metadata.update(id) { m in m.order = ids; m.sort = .manual }
        touch()
    }

    /// Puts the subfolder `url` right before `sibling` (nil = last) in `parent`. Keeps the parent's sort mode,
    /// which only applies to files.
    public func placeFolder(_ url: URL, before sibling: URL?, in parent: URL) {
        guard let parentID = folderID(parent), let children = try? items(in: parent) else { return }
        let old = metadata.meta(for: parentID).order ?? []
        let folders = LibrarySorting.folders(children, order: old)
        func id(_ u: URL) -> UUID? {
            folders.first { FileIO.comparablePath($0.url) == FileIO.comparablePath(u) }?.id
        }
        guard let moving = id(url) else { return }
        let target = sibling.flatMap(id)
        if sibling != nil && target == nil { return }
        let ids = folders.map(\.id)
        let placed = ListReorder.place(moving, before: target, in: ids)
        guard placed != ids else { return }
        // Keep the order of files (if any) and drop ids that are gone.
        let files = Set(children.filter { !$0.isFolder }.map(\.id))
        metadata.update(parentID) { $0.order = placed + old.filter(files.contains) }
        touch()
    }

    /// Whether the subfolders of `parent` were reordered by hand.
    public func hasFolderOrder(in parent: URL) -> Bool { !sortMode(of: parent).order.isEmpty }

    /// Back to the default folder order.
    public func resetFolderOrder(in parent: URL) {
        guard let id = folderID(parent) else { return }
        metadata.update(id) { $0.order = nil }
        touch()
    }

    /// Sorted flat listing of a folder using its remembered sort settings.
    public func sortedItems(in folder: URL? = nil) throws -> [LibraryItem] {
        let dir = folder ?? root
        let s = sortMode(of: dir)
        return LibrarySorting.list(try items(in: dir), by: s.mode, manualOrder: s.order, pinnedFirst: s.pinnedFirst)
    }

    /// Gallery sections of a folder using its remembered sort mode.
    public func sections(in folder: URL? = nil) throws -> GallerySections {
        let dir = folder ?? root
        let s = sortMode(of: dir)
        return LibrarySorting.sections(try items(in: dir), by: s.mode, manualOrder: s.order)
    }

    /// All pinned items across the library, newest first (智能视图「置顶」).
    public func pinnedItems() -> [LibraryItem] {
        metadata.pinnedIDs.compactMap { item(id: $0) }.sorted { $0.modified > $1.modified }
    }

    /// Folder tree helper for the sidebar: visible subfolders of `folder` in their shared order.
    public func subfolders(of folder: URL? = nil) -> [LibraryItem] {
        LibrarySorting.folders((try? items(in: folder)) ?? [], order: sortMode(of: folder ?? root).order)
    }

    /// Relative path of a URL inside the library ("" = root), nil when outside.
    public func relativePath(of url: URL) -> String? { FileIO.relativePath(of: url, to: root) }

    private func folderID(_ folder: URL) -> UUID? {
        if FileIO.comparablePath(folder) == FileIO.comparablePath(root) { return Self.rootMetaID }
        return identity.id(for: folder)
    }

    /// Metadata key used for the library root folder (its sort settings, description).
    public static let rootMetaID = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!

    // MARK: Mutations (bump revision)

    @discardableResult
    public func create(_ kind: NewItemKind, in folder: URL? = nil) throws -> URL {
        defer { touch() }
        return try operations.create(kind, in: folder ?? root)
    }

    @discardableResult
    public func createFile(named name: String, in folder: URL? = nil) throws -> URL {
        defer { touch() }
        return try operations.createFile(named: name, in: folder ?? root)
    }

    @discardableResult
    public func rename(_ url: URL, to name: String) throws -> URL {
        defer { touch() }
        return try operations.rename(url, to: name)
    }

    @discardableResult
    public func move(_ url: URL, into folder: URL) throws -> URL {
        defer { touch() }
        return try operations.move(url, into: folder)
    }

    @discardableResult
    public func moveToTrash(_ url: URL, mode: TrashMode = .king) throws -> TrashEntry? {
        defer { touch() }
        return try trash.moveToTrash(url, mode: mode)
    }

    @discardableResult
    public func restore(_ entry: TrashEntry) throws -> URL {
        defer { touch() }
        return try trash.restore(entry)
    }

    public func updateMeta(_ id: UUID, _ body: (inout ItemMeta) -> Void) {
        metadata.update(id, body)
        touch()
    }
}
