import Foundation
import Observation

/// One recent entry: a library file (by id, path as hint) or an external file kept from v6.
public struct RecentEntry: Codable, Identifiable, Hashable, Sendable {
    /// Library file id; nil for external files.
    public var fileID: UUID?
    /// Library-relative path for library files, absolute path for external ones.
    public var path: String
    public var lastOpened: Date
    /// Bookmark for external files.
    public var bookmark: Data?

    public var isExternal: Bool { fileID == nil }
    public var id: String { fileID?.uuidString ?? "ext:\(path)" }

    public init(fileID: UUID?, path: String, lastOpened: Date, bookmark: Data? = nil) {
        self.fileID = fileID; self.path = path; self.lastOpened = lastOpened; self.bookmark = bookmark
    }
}

/// Recently opened/edited library files (02-library §8), max 200, newest first. Stored in `recents.json`.
@MainActor @Observable
public final class RecentsStore {
    public static let limit = 200

    public private(set) var entries: [RecentEntry] = []
    @ObservationIgnored public let fileURL: URL

    private struct FileModel: Codable { var version: Int; var items: [RecentEntry] }

    public init(directories: KingDirectories = .standard) {
        fileURL = directories.recentsFile
        entries = FileIO.readJSON(FileModel.self, from: fileURL)?.items ?? []
    }

    /// Records an open/edit of a library file (dedupes by id, moves to front).
    public func note(fileID: UUID, path: String, at date: Date = Date()) {
        entries.removeAll { $0.fileID == fileID }
        insert(RecentEntry(fileID: fileID, path: path, lastOpened: date))
    }

    /// Records an external (non-library) file.
    public func noteExternal(_ url: URL, at date: Date = Date()) {
        let path = url.standardizedFileURL.path
        entries.removeAll { $0.isExternal && $0.path == path }
        let bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
        insert(RecentEntry(fileID: nil, path: path, lastOpened: date, bookmark: bookmark))
    }

    public func remove(fileID: UUID) {
        entries.removeAll { $0.fileID == fileID }
        save()
    }

    public func remove(_ entry: RecentEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    public func clear() {
        entries = []
        save()
    }

    /// Refreshes the path hint after an in-app rename/move.
    public func updatePath(fileID: UUID, to path: String) {
        guard let i = entries.firstIndex(where: { $0.fileID == fileID }) else { return }
        entries[i].path = path
        save()
    }

    /// Imports v6 recents: files inside `libraryRoot` become library entries (ids assigned through `identity`),
    /// others are kept as external entries. Returns the number imported.
    @discardableResult
    public func migrateV6(_ legacy: V6Data, libraryRoot: URL, identity: FileIdentityService?) -> Int {
        var count = 0
        for r in legacy.recents.sorted(by: { $0.lastOpened < $1.lastOpened }) {
            let url = URL(fileURLWithPath: r.path)
            if let rel = FileIO.relativePath(of: url, to: libraryRoot), !rel.isEmpty, FileIO.exists(url),
               let id = identity?.id(for: url) {
                entries.removeAll { $0.fileID == id }
                entries.insert(RecentEntry(fileID: id, path: rel, lastOpened: r.lastOpened), at: 0)
            } else {
                entries.removeAll { $0.isExternal && $0.path == r.path }
                entries.insert(RecentEntry(fileID: nil, path: r.path, lastOpened: r.lastOpened, bookmark: r.bookmark), at: 0)
            }
            count += 1
        }
        entries.sort { $0.lastOpened > $1.lastOpened }
        trim()
        save()
        return count
    }

    private func insert(_ e: RecentEntry) {
        entries.insert(e, at: 0)
        trim()
        save()
    }

    private func trim() {
        if entries.count > Self.limit { entries.removeLast(entries.count - Self.limit) }
    }

    public func save() {
        try? FileIO.writeJSON(FileModel(version: 1, items: entries), to: fileURL, pretty: false)
    }
}
