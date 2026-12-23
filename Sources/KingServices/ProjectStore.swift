import Foundation
import Observation

/// A mounted external folder (03-projects). Structure is read-only for King; metadata lives in Application Support.
public struct Project: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    /// Last known root path (display + fallback when the bookmark can't be resolved).
    public var path: String
    /// Read-write security-scoped bookmark (plain bookmark when scoping is unavailable).
    public var bookmark: Data?
    public var color: Accent?
    /// "收起目录大纲" remembered per project.
    public var outlineCollapsed: Bool
    /// Expanded folders, as paths relative to the root.
    public var expanded: [String]
    /// Relative paths already copied to the library ("已复制" badge).
    public var copiedToLibrary: [String]

    public init(id: UUID = UUID(), name: String, path: String, bookmark: Data?, color: Accent? = nil,
                outlineCollapsed: Bool = false, expanded: [String] = [], copiedToLibrary: [String] = []) {
        self.id = id; self.name = name; self.path = path; self.bookmark = bookmark; self.color = color
        self.outlineCollapsed = outlineCollapsed; self.expanded = expanded; self.copiedToLibrary = copiedToLibrary
    }

    public var rootURL: URL { URL(fileURLWithPath: path, isDirectory: true) }
}

/// Access state of a project's root.
public enum ProjectAccess: Equatable, Sendable {
    case available(URL)
    /// Folder was moved or deleted (offer "重新定位…").
    case missing
    /// Bookmark can't be resolved / access denied (offer "重新授权").
    case unauthorized
}

/// A row of the project outline.
public struct ProjectNode: Identifiable, Hashable, Sendable {
    public var url: URL
    /// Path relative to the project root.
    public var relativePath: String
    public var name: String
    public var type: ItemType
    public var size: Int64
    /// Visible direct children (folders only).
    public var childCount: Int?
    public var modified: Date?
    public var id: String { relativePath }
    public var isFolder: Bool { type == .folder }
    /// Matched by `.gitignore` (or inside an ignored folder): listed dimmed, skipped by search and counts.
    public var ignored: Bool = false
}

/// Ignore rules for project trees: default folder names plus optional simple `.gitignore` patterns.
public struct IgnoreRules: Sendable, Equatable {
    public static let defaultNames: Set<String> = ["node_modules", ".git", ".DS_Store"]

    public var names: Set<String>
    public var showHidden: Bool
    /// Parsed `.gitignore` patterns, in file order (the last matching pattern wins).
    public var patterns: [Pattern]

    public struct Pattern: Sendable, Equatable {
        public var glob: String
        public var directoryOnly: Bool
        /// Pattern contains a `/` (other than trailing) → matched against the root-relative path.
        public var anchored: Bool
        /// `!pattern`: re-includes paths an earlier pattern ignored.
        public var negated: Bool = false
    }

    public init(names: Set<String> = IgnoreRules.defaultNames, showHidden: Bool = false, patterns: [Pattern] = []) {
        self.names = names; self.showHidden = showHidden; self.patterns = patterns
    }

    /// Hidden `names` (nil = `defaultNames`) plus the root's `.gitignore` when `respectGitignore` is set.
    /// Projects show dot-files (`.env`, `.github`, `.vscode`…); only the hidden names hide them.
    public static func forProject(root: URL, respectGitignore: Bool = true, names: Set<String>? = nil) -> IgnoreRules {
        var rules = IgnoreRules(names: names ?? defaultNames, showHidden: true)
        if respectGitignore, let text = try? String(contentsOf: root.appendingPathComponent(".gitignore"), encoding: .utf8) {
            rules.patterns = parseGitignore(text)
        }
        return rules
    }

    public static func parseGitignore(_ text: String) -> [Pattern] {
        text.split(whereSeparator: \.isNewline).compactMap { raw in
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || line.hasPrefix("#") { return nil }
            var negated = false
            if line.hasPrefix("!") { negated = true; line.removeFirst() }
            else if line.hasPrefix("\\!") || line.hasPrefix("\\#") { line.removeFirst() }
            var dirOnly = false
            if line.hasSuffix("/") { dirOnly = true; line.removeLast() }
            let anchored = line.contains("/")
            if line.hasPrefix("/") { line.removeFirst() }
            if line.hasPrefix("**/") { line.removeFirst(3); return line.isEmpty ? nil : Pattern(glob: line, directoryOnly: dirOnly, anchored: false, negated: negated) }
            return line.isEmpty ? nil : Pattern(glob: line, directoryOnly: dirOnly, anchored: anchored, negated: negated)
        }
    }

    /// Hidden or `.gitignore`d: excluded from search, indexes and counts.
    public func isIgnored(name: String, relativePath: String, isDirectory: Bool) -> Bool {
        isHidden(name: name) || isGitIgnored(name: name, relativePath: relativePath, isDirectory: isDirectory)
    }

    /// Never listed: an ignored name, or a dot-file when hidden files are off.
    public func isHidden(name: String) -> Bool {
        names.contains(name) || (!showHidden && name.hasPrefix("."))
    }

    /// `relativePath` itself or one of its ancestor folders matches `.gitignore`.
    public func isInsideGitIgnored(_ relativePath: String) -> Bool {
        guard !patterns.isEmpty, !relativePath.isEmpty else { return false }
        var prefix = ""
        for part in relativePath.split(separator: "/") {
            prefix = prefix.isEmpty ? String(part) : prefix + "/" + part
            if isGitIgnored(name: String(part), relativePath: prefix, isDirectory: true) { return true }
        }
        return false
    }

    public func isGitIgnored(name: String, relativePath: String, isDirectory: Bool) -> Bool {
        var ignored = false
        for p in patterns where (!p.directoryOnly || isDirectory) && p.negated == ignored {
            let subject = p.anchored ? relativePath : name
            if fnmatch(p.glob, subject, p.anchored ? FNM_PATHNAME : 0) == 0 { ignored = !p.negated }
        }
        return ignored
    }
}

/// Lazy directory listing for project outlines (folders first, natural name order).
public enum ProjectTree {
    /// With `includeGitIgnored`, `.gitignore`d entries are listed with `ignored` set (hidden names never are).
    public static func children(of directory: URL, root: URL, rules: IgnoreRules, includeGitIgnored: Bool = false) -> [ProjectNode] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .fileSizeKey, .contentModificationDateKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys, options: []) else { return [] }
        let dirRel = FileIO.relativePath(of: directory, to: root) ?? ""
        let parentIgnored = includeGitIgnored && rules.isInsideGitIgnored(dirRel)
        var nodes: [ProjectNode] = []
        for url in urls {
            let v = try? url.resourceValues(forKeys: Set(keys))
            let isDir = v?.isDirectory ?? false
            let name = url.lastPathComponent
            let rel = FileIO.relativePath(of: url, to: root) ?? name
            if rules.isHidden(name: name) { continue }
            let ignored = parentIgnored || rules.isGitIgnored(name: name, relativePath: rel, isDirectory: isDir)
            if ignored && !includeGitIgnored { continue }
            var count: Int?
            if isDir {
                let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
                count = names.filter { n in
                    if rules.isHidden(name: n) { return false }
                    if ignored { return true }
                    let childDir = FileIO.isDirectory(url.appendingPathComponent(n))
                    return includeGitIgnored || !rules.isGitIgnored(name: n, relativePath: rel + "/" + n, isDirectory: childDir)
                }.count
            }
            nodes.append(ProjectNode(url: url, relativePath: rel, name: name,
                                     type: ItemType.forURL(url, isDirectory: isDir),
                                     size: isDir ? 0 : Int64(v?.fileSize ?? 0), childCount: count,
                                     modified: v?.contentModificationDate, ignored: ignored))
        }
        return sort(nodes)
    }

    public static func sort(_ nodes: [ProjectNode]) -> [ProjectNode] {
        nodes.sorted { a, b in
            if a.isFolder != b.isFolder { return a.isFolder }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// Number of files (not folders) under `root` respecting the rules.
    public static func fileCount(root: URL, rules: IgnoreRules) -> Int {
        var count = 0
        var stack = [root]
        while let dir = stack.popLast() {
            guard let names = try? FileManager.default.contentsOfDirectory(atPath: dir.path) else { continue }
            for n in names {
                let url = dir.appendingPathComponent(n)
                let isDir = FileIO.isDirectory(url)
                let rel = FileIO.relativePath(of: url, to: root) ?? n
                if rules.isIgnored(name: n, relativePath: rel, isDirectory: isDir) { continue }
                if isDir { stack.append(url) } else { count += 1 }
            }
        }
        return count
    }
}

/// Mounted projects persisted in `Application Support/King/projects.json`.
@MainActor @Observable
public final class ProjectStore {
    public private(set) var projects: [Project] = []
    @ObservationIgnored public let fileURL: URL
    /// Roots currently opened with `startAccessingSecurityScopedResource`.
    @ObservationIgnored private var accessing: [UUID: URL] = [:]

    private struct FileModel: Codable { var version: Int; var projects: [Project] }

    public init(directories: KingDirectories = .standard) {
        fileURL = directories.projectsFile
        projects = FileIO.readJSON(FileModel.self, from: fileURL)?.projects ?? []
    }

    public func project(_ id: UUID) -> Project? { projects.first { $0.id == id } }

    // MARK: Manage

    /// Adds a folder (or returns the existing project for the same path).
    @discardableResult
    public func add(_ url: URL, name: String? = nil, color: Accent? = nil) -> Project {
        let path = url.standardizedFileURL.path
        if let existing = projects.first(where: { $0.path == path }) { return existing }
        let p = Project(name: name ?? url.lastPathComponent, path: path, bookmark: Self.makeBookmark(url), color: color)
        projects.append(p)
        save()
        return p
    }

    /// Removes the project entry; never touches files on disk.
    public func remove(_ id: UUID) {
        endAccess(id)
        projects.removeAll { $0.id == id }
        save()
    }

    public func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.map { projects[$0] }
        var rest = projects.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        let insertAt = destination - source.filter { $0 < destination }.count
        rest.insert(contentsOf: moving, at: max(0, min(insertAt, rest.count)))
        projects = rest
        save()
    }

    /// Puts a project right before `target` (nil = last).
    public func place(_ id: UUID, before target: UUID?) {
        let ids = projects.map(\.id)
        let placed = ListReorder.place(id, before: target, in: ids)
        guard placed != ids else { return }
        projects = placed.compactMap(project)
        save()
    }

    /// Re-authorizes or relocates a project with a freshly picked folder URL.
    public func reauthorize(_ id: UUID, with url: URL) {
        endAccess(id)
        update(id) { p in
            p.path = url.standardizedFileURL.path
            p.bookmark = Self.makeBookmark(url)
        }
    }

    /// Mutates one project and persists.
    public func update(_ id: UUID, _ body: (inout Project) -> Void) {
        guard let i = projects.firstIndex(where: { $0.id == id }) else { return }
        body(&projects[i])
        save()
    }

    public func markCopied(_ id: UUID, relativePaths: [String]) {
        update(id) { p in
            var seen = Set(p.copiedToLibrary)
            for path in relativePaths where seen.insert(path).inserted { p.copiedToLibrary.append(path) }
        }
    }

    // MARK: Access

    /// Resolves the root (following the bookmark), starts security-scoped access, and refreshes stale bookmarks.
    public func access(_ id: UUID) -> ProjectAccess {
        guard let p = project(id) else { return .missing }
        if let url = accessing[id] { return FileIO.isDirectory(url) ? .available(url) : .missing }
        var url = p.rootURL
        if let data = p.bookmark {
            var stale = false
            if let resolved = (try? URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                                        relativeTo: nil, bookmarkDataIsStale: &stale))
                ?? (try? URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil, bookmarkDataIsStale: &stale)) {
                url = resolved
                if resolved.startAccessingSecurityScopedResource() { accessing[id] = resolved }
                if stale || resolved.standardizedFileURL.path != p.path {
                    update(id) { $0.path = resolved.standardizedFileURL.path; $0.bookmark = Self.makeBookmark(resolved) ?? $0.bookmark }
                }
            }
        }
        guard FileIO.isDirectory(url) else { return .missing }
        guard FileManager.default.isReadableFile(atPath: url.path) else { return .unauthorized }
        return .available(url)
    }

    public func endAccess(_ id: UUID) {
        accessing.removeValue(forKey: id)?.stopAccessingSecurityScopedResource()
    }

    // MARK: Tree

    /// Rules for a project (defaults + its `.gitignore`).
    public func ignoreRules(for id: UUID, respectGitignore: Bool = true, names: Set<String>? = nil) -> IgnoreRules {
        guard let p = project(id) else { return IgnoreRules() }
        return IgnoreRules.forProject(root: p.rootURL, respectGitignore: respectGitignore, names: names)
    }

    /// Children of `directory` (nil = project root).
    public func children(of id: UUID, directory: URL? = nil, rules: IgnoreRules? = nil) -> [ProjectNode] {
        guard case .available(let root) = access(id) else { return [] }
        return ProjectTree.children(of: directory ?? root, root: root, rules: rules ?? ignoreRules(for: id))
    }

    /// File count for the sidebar row (run off the main actor for big trees).
    public nonisolated static func fileCount(root: URL, rules: IgnoreRules) async -> Int {
        ProjectTree.fileCount(root: root, rules: rules)
    }

    // MARK: Migration

    /// Imports v6 projects (`Application Support/FileOne/library.json`). Read-only on the old file; idempotent by path.
    @discardableResult
    public func migrateV6(from legacy: V6Data) -> Int {
        var added = 0
        for old in legacy.projects where !projects.contains(where: { $0.path == old.path }) {
            var bookmark = old.bookmark
            let url = URL(fileURLWithPath: old.path, isDirectory: true)
            if let upgraded = Self.makeBookmark(url) { bookmark = upgraded }
            projects.append(Project(name: url.lastPathComponent, path: old.path, bookmark: bookmark))
            added += 1
        }
        if added > 0 { save() }
        return added
    }

    // MARK: Persistence

    public func save() {
        try? FileIO.writeJSON(FileModel(version: 1, projects: projects), to: fileURL)
    }

    static func makeBookmark(_ url: URL) -> Data? {
        (try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil))
            ?? (try? url.bookmarkData(options: [], includingResourceValuesForKeys: nil, relativeTo: nil))
    }
}

/// Data read from v6 (`Application Support/FileOne/library.json`), see 09-data §7.
public struct V6Data: Sendable, Equatable {
    public struct Ref: Sendable, Equatable {
        public var path: String
        public var bookmark: Data?
    }
    public struct Recent: Sendable, Equatable {
        public var path: String
        public var bookmark: Data?
        public var lastOpened: Date
    }

    public var projects: [Ref] = []
    public var recents: [Recent] = []

    public init(projects: [Ref] = [], recents: [Recent] = []) { self.projects = projects; self.recents = recents }

    private struct FileReference: Decodable { var path: String; var bookmark: Data? }
    private struct ProjectRecord: Decodable { var ref: FileReference }
    private struct RecentRecord: Decodable { var ref: FileReference; var lastOpened: Date }
    private struct LibraryFile: Decodable { var projects: [ProjectRecord]?; var recents: [RecentRecord]? }

    /// Reads `library.json` from the v6 folder (never writes). Nil when absent or unreadable.
    public static func load(from directory: URL = KingDirectories.legacyV6) -> V6Data? {
        guard let data = try? Data(contentsOf: directory.appendingPathComponent("library.json")),
              let file = try? JSONDecoder().decode(LibraryFile.self, from: data) else { return nil }
        return V6Data(projects: (file.projects ?? []).map { Ref(path: $0.ref.path, bookmark: $0.ref.bookmark) },
                      recents: (file.recents ?? []).map { Recent(path: $0.ref.path, bookmark: $0.ref.bookmark, lastOpened: $0.lastOpened) })
    }
}
