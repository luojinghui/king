import Foundation
import Observation
import FileOneCore

/// A file or folder reference that can survive moves through a bookmark.
struct FileReference: Codable, Equatable {
    var path: String
    var bookmark: Data?

    init(url: URL) {
        path = url.standardizedFileURL.path
        bookmark = try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    var url: URL { URL(fileURLWithPath: path) }

    var exists: Bool { FileManager.default.fileExists(atPath: path) }

    /// Returns the current location, following the bookmark if the file was moved.
    mutating func resolve() -> URL? {
        if exists { return url }
        guard let bookmark else { return nil }
        var stale = false
        guard let resolved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                                      relativeTo: nil, bookmarkDataIsStale: &stale),
              FileManager.default.fileExists(atPath: resolved.path),
              !resolved.path.contains("/.Trash/") else { return nil }
        self = FileReference(url: resolved)
        return resolved
    }
}

struct LegacyProjectRecord: Codable, Identifiable, Equatable {
    var id = UUID()
    var ref: FileReference
    var name: String { ref.url.lastPathComponent }
}

struct RecentRecord: Codable, Identifiable, Equatable {
    var ref: FileReference
    var lastOpened: Date
    var id: String { ref.path }
}

struct SessionState: Codable {
    /// v6: open tabs. Read once to migrate; v7 writes only `location`.
    var tabs: [FileReference] = []
    var activePath: String?
    /// v7: where the window was.
    var location: StoredLocation?
}

private struct LibraryFile: Codable {
    var projects: [LegacyProjectRecord] = []
    var recents: [RecentRecord] = []
    var selectedProjectID: UUID?
}

/// Projects, recents and the session list, persisted in Application Support.
@MainActor @Observable
final class Library {
    var projects: [LegacyProjectRecord] = []
    var recents: [RecentRecord] = []
    var selectedProjectID: UUID?
    @ObservationIgnored private let directory: URL

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FileOne", isDirectory: true)
        self.directory = base
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        load()
    }

    private var libraryURL: URL { directory.appendingPathComponent("library.json") }
    private var sessionURL: URL { directory.appendingPathComponent("session.json") }

    private func load() {
        guard let data = try? Data(contentsOf: libraryURL),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return }
        projects = file.projects
        recents = Array(file.recents.prefix(RecentList.limit))
        selectedProjectID = file.selectedProjectID
        // Follow moved files silently.
        for i in projects.indices { _ = projects[i].ref.resolve() }
        for i in recents.indices { _ = recents[i].ref.resolve() }
    }

    func save() {
        let file = LibraryFile(projects: projects, recents: recents, selectedProjectID: selectedProjectID)
        if let data = try? JSONEncoder().encode(file) {
            try? data.write(to: libraryURL, options: .atomic)
        }
    }

    // MARK: Projects

    @discardableResult
    func addProject(_ url: URL) -> LegacyProjectRecord {
        let path = url.standardizedFileURL.path
        if let existing = projects.first(where: { $0.ref.path == path }) {
            selectedProjectID = existing.id
            save()
            return existing
        }
        let record = LegacyProjectRecord(ref: FileReference(url: url))
        projects.append(record)
        selectedProjectID = record.id
        save()
        return record
    }

    func removeProject(_ id: UUID) {
        projects.removeAll { $0.id == id }
        if selectedProjectID == id { selectedProjectID = nil }
        save()
    }

    func relocateProject(_ id: UUID, to url: URL) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        projects[i].ref = FileReference(url: url)
        save()
    }

    // MARK: Recents

    /// A file was opened, or its edits were saved.
    func noteOpened(_ url: URL) {
        let top = recents.first.map { (path: $0.ref.path, date: $0.lastOpened) }
        guard !RecentList.isCurrent(url.standardizedFileURL.path, first: top) else { return }
        let record = RecentRecord(ref: FileReference(url: url), lastOpened: Date())
        recents = RecentList.placing(record, in: recents) { $0.ref.path }
        save()
    }

    func removeRecent(_ url: URL) {
        let path = url.standardizedFileURL.path
        recents.removeAll { $0.ref.path == path || $0.ref.url.standardizedFileURL.path == path }
        save()
    }

    func relocateRecent(_ oldPath: String, to url: URL) {
        guard let i = recents.firstIndex(where: { $0.ref.path == oldPath }) else { return }
        recents[i].ref = FileReference(url: url)
        save()
    }

    /// Updates references after a rename or move. Directories update every child path.
    func replaceURL(_ old: URL, with new: URL) {
        let oldPath = old.standardizedFileURL.path
        let newPath = new.standardizedFileURL.path
        func rewrite(_ p: String) -> String? {
            if p == oldPath { return newPath }
            if p.hasPrefix(oldPath + "/") { return newPath + p.dropFirst(oldPath.count) }
            return nil
        }
        for i in recents.indices {
            if let p = rewrite(recents[i].ref.path) { recents[i].ref = FileReference(url: URL(fileURLWithPath: p)) }
        }
        for i in projects.indices {
            if let p = rewrite(projects[i].ref.path) { projects[i].ref = FileReference(url: URL(fileURLWithPath: p)) }
        }
        save()
    }

    // MARK: Session

    func saveSession(_ state: SessionState) {
        if let data = try? JSONEncoder().encode(state) {
            try? data.write(to: sessionURL, options: .atomic)
        }
    }

    func loadSession() -> SessionState {
        guard let data = try? Data(contentsOf: sessionURL),
              let state = try? JSONDecoder().decode(SessionState.self, from: data) else { return SessionState() }
        return state
    }
}
