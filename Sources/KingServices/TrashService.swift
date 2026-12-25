import Foundation
import FileOneCore

/// One item in the King trash (`<library>/.king/trash.json`).
public struct TrashEntry: Codable, Identifiable, Hashable, Sendable {
    /// File id of the trashed item (its metadata stays keyed by this id until purge).
    public var id: UUID
    /// Original path relative to the library root, e.g. `产品设计/2026/旧草稿.md`.
    public var originalPath: String
    /// Location inside `.king/trash/`, relative to that folder (normally equal to `originalPath`).
    public var storedPath: String
    public var deletedAt: Date
    public var isFolder: Bool
    /// Ids of descendants (folders), keyed by path relative to the item.
    public var childIDs: [String: UUID]?

    public var name: String { (originalPath as NSString).lastPathComponent }
    /// Original parent folder, relative to the library ("" = library root). Shown as "来自 …".
    public var originalFolder: String { (originalPath as NSString).deletingLastPathComponent }
}

/// Automatic purge period (02-library §7).
public enum TrashRetention: Int, Codable, Sendable, CaseIterable {
    case days7 = 7
    case days30 = 30
    case never = 0

    public var days: Int? { self == .never ? nil : rawValue }
}

/// Where deleted library files go.
public enum TrashMode: String, Codable, Sendable { case king, system }

public enum TrashError: Error, Equatable { case notInLibrary, notFound }

/// King's own trash inside the library: `.king/trash/` keeps the original relative paths, `trash.json` records
/// ids, original paths and deletion times. Restores recreate missing ancestors and never overwrite.
public final class TrashService: @unchecked Sendable {
    public static let restoreSuffix = L(" (restored)", zh: "（恢复）")

    public let root: URL
    public let identity: FileIdentityService
    public let metadata: MetadataStore
    private let state: Locked<[TrashEntry]>

    public var trashFolder: URL {
        root.appendingPathComponent(KingLayout.privateFolder).appendingPathComponent(KingLayout.trashFolder, isDirectory: true)
    }
    private var indexURL: URL { root.appendingPathComponent(KingLayout.privateFolder).appendingPathComponent(KingLayout.trashFile) }

    private struct FileModel: Codable { var version: Int; var items: [TrashEntry] }

    public init(root: URL, identity: FileIdentityService, metadata: MetadataStore) {
        self.root = root; self.identity = identity; self.metadata = metadata
        let url = root.appendingPathComponent(KingLayout.privateFolder).appendingPathComponent(KingLayout.trashFile)
        state = Locked(FileIO.readJSON(FileModel.self, from: url)?.items ?? [])
    }

    /// Trashed items, newest first.
    public var entries: [TrashEntry] { state.current.sorted { $0.deletedAt > $1.deletedAt } }

    /// Current location of a trashed item (for quick look).
    public func storedURL(_ entry: TrashEntry) -> URL { trashFolder.appendingPathComponent(entry.storedPath) }

    // MARK: Delete

    /// Moves a library item into the King trash (or the system Trash with `.system`, which forgets the id).
    @discardableResult
    public func moveToTrash(_ url: URL, mode: TrashMode = .king, now: Date = Date()) throws -> TrashEntry? {
        guard let rel = FileIO.relativePath(of: url, to: root), !rel.isEmpty,
              !rel.hasPrefix(KingLayout.privateFolder + "/") else { throw TrashError.notInLibrary }
        guard FileIO.exists(url) else { throw TrashError.notFound }
        if mode == .system {
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
            let ids = identity.forget(url)
            metadata.remove(ids.values)
            return nil
        }
        let id = identity.id(for: url) ?? UUID()
        let isDir = FileIO.isDirectory(url)
        let parent = trashFolder.appendingPathComponent((rel as NSString).deletingLastPathComponent, isDirectory: true)
        try FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        let dest = FileIO.uniqueURL(for: url.lastPathComponent, in: parent, isFolder: isDir)
        try FileManager.default.moveItem(at: url, to: dest)
        var ids = identity.forget(url)
        ids[""] = nil
        let entry = TrashEntry(id: id, originalPath: rel, storedPath: FileIO.relativePath(of: dest, to: trashFolder) ?? rel,
                               deletedAt: now, isFolder: isDir, childIDs: ids.isEmpty ? nil : ids)
        state.withLock { $0.append(entry) }
        persist()
        return entry
    }

    // MARK: Restore

    /// Restores an entry to its original folder, recreating missing ancestors. A name clash appends `（恢复）`
    /// (then `（恢复） 2`, …). Returns the restored URL.
    @discardableResult
    public func restore(_ entry: TrashEntry) throws -> URL {
        let source = storedURL(entry)
        guard FileIO.exists(source) else {
            state.withLock { $0.removeAll { $0.id == entry.id } }
            persist()
            throw TrashError.notFound
        }
        let folder = root.appendingPathComponent(entry.originalFolder, isDirectory: true)
        var dirs: [URL] = []
        var d = folder
        while !FileIO.exists(d), FileIO.isInside(d, root) { dirs.append(d); d = d.deletingLastPathComponent() }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for dir in dirs.reversed() { identity.id(for: dir) }

        var target = folder.appendingPathComponent(entry.name, isDirectory: entry.isFolder)
        if FileIO.exists(target) {
            let (base, ext) = FileIO.splitName(entry.name, isFolder: entry.isFolder)
            let name = ext.isEmpty ? base + Self.restoreSuffix : "\(base)\(Self.restoreSuffix).\(ext)"
            target = FileIO.uniqueURL(for: name, in: folder, isFolder: entry.isFolder)
        }
        try FileManager.default.moveItem(at: source, to: target)
        identity.register(target, as: entry.id)
        if let children = entry.childIDs { identity.restore(children, at: target) }
        state.withLock { $0.removeAll { $0.id == entry.id } }
        pruneEmptyFolders(from: source.deletingLastPathComponent())
        persist()
        return target
    }

    // MARK: Purge

    /// Permanently deletes an entry and its metadata.
    public func purge(_ entry: TrashEntry) throws {
        let url = storedURL(entry)
        if FileIO.exists(url) { try FileManager.default.removeItem(at: url) }
        metadata.remove([entry.id] + (entry.childIDs.map { Array($0.values) } ?? []))
        state.withLock { $0.removeAll { $0.id == entry.id } }
        pruneEmptyFolders(from: url.deletingLastPathComponent())
        persist()
    }

    /// Permanently deletes everything in the trash.
    public func emptyAll() throws {
        for e in entries { try purge(e) }
        if FileIO.exists(trashFolder) { try? FileManager.default.removeItem(at: trashFolder) }
    }

    /// Purges entries deleted more than `retention` days before `now`. Returns the purged entries.
    @discardableResult
    public func autoPurge(retention: TrashRetention, now: Date = Date()) -> [TrashEntry] {
        guard let days = retention.days else { return [] }
        let cutoff = now.addingTimeInterval(-Double(days) * 86_400)
        let old = entries.filter { $0.deletedAt < cutoff }
        for e in old { try? purge(e) }
        return old
    }

    /// Reloads `trash.json` (e.g. after a sync change).
    public func reload() {
        state.withLock { $0 = FileIO.readJSON(FileModel.self, from: indexURL)?.items ?? [] }
    }

    private func pruneEmptyFolders(from dir: URL) {
        var d = dir
        while FileIO.isInside(d, trashFolder), FileIO.comparablePath(d) != FileIO.comparablePath(trashFolder) {
            let contents = (try? FileManager.default.contentsOfDirectory(atPath: d.path))?.filter { $0 != ".DS_Store" } ?? []
            guard contents.isEmpty else { break }
            try? FileManager.default.removeItem(at: d)
            d = d.deletingLastPathComponent()
        }
    }

    private func persist() {
        try? FileIO.writeJSON(FileModel(version: 1, items: state.current), to: indexURL)
    }
}
