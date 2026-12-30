import AppKit
import Observation
import SwiftUI
import FileOneCore
import KingServices

/// Projects are `KingServices.Project`; the old name stays for shell code (breadcrumbs, inspector).
typealias ProjectRecord = Project

/// Lightweight root reference kept for code written against the v6 record.
struct ProjectRootRef {
    let path: String
    var url: URL { URL(fileURLWithPath: path, isDirectory: true) }
    var exists: Bool { FileService.isDirectory(url) }
}

extension Project {
    var ref: ProjectRootRef { ProjectRootRef(path: path) }
    var accentColor: Color { ProjectStyle.color(color ?? Accent.automatic(for: name)) }
}

extension Workspace {
    /// One-time import of v6 projects (`Application Support/FileOne/library.json`).
    func migrateLegacyProjects() {
        let key = "king.projects.migratedV6"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        if let v6 = V6Data.load() { projects.migrateV6(from: v6) }
    }
}

enum ProjectStyle {
    static func color(_ a: Accent) -> Color {
        switch a {
        case .blue: return Color(red: 0.23, green: 0.48, blue: 0.86)
        case .amber: return Color(red: 0.85, green: 0.56, blue: 0.13)
        case .green: return Color(red: 0.24, green: 0.62, blue: 0.38)
        case .rose: return Color(red: 0.84, green: 0.31, blue: 0.40)
        case .violet: return Color(red: 0.52, green: 0.38, blue: 0.82)
        case .teal: return Color(red: 0.15, green: 0.58, blue: 0.62)
        case .slate: return Color(red: 0.42, green: 0.47, blue: 0.54)
        }
    }

    static func accentName(_ a: Accent) -> String {
        switch a {
        case .blue: return L("Blue", zh: "蓝")
        case .amber: return L("Amber", zh: "琥珀")
        case .green: return L("Green", zh: "绿")
        case .rose: return L("Rose", zh: "玫瑰")
        case .violet: return L("Violet", zh: "紫")
        case .teal: return L("Teal", zh: "青")
        case .slate: return L("Slate", zh: "石板")
        }
    }

    static func size(_ bytes: Int64) -> String {
        let kb = Double(bytes) / 1024
        if kb < 1024 { return String(format: "%.1fKB", kb) }
        return String(format: "%.1fMB", kb / 1024)
    }

    static func symbol(_ item: ProjectItem) -> String {
        item.isFolder ? "folder" : FileKind.forURL(item.url).symbolName
    }

    static func abbreviated(_ path: String) -> String { (path as NSString).abbreviatingWithTildeInPath }

    static func synced(_ date: Date?, now: Date = Date()) -> String {
        guard let date else { return "—" }
        if now.timeIntervalSince(date) < 60 { return L("Just Now", zh: "刚刚") }
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.locale
        return f.localizedString(for: date, relativeTo: now)
    }
}

/// A file or folder in a project outline. `rel` is the root-relative path ("" = the root).
struct ProjectItem: Identifiable, Hashable {
    var rel: String
    var url: URL
    var name: String
    var type: ItemType
    var size: Int64
    var childCount: Int?
    var modified: Date?
    /// `.gitignore`d: shown dimmed, left out of search.
    var ignored = false
    var id: String { rel }
    var isFolder: Bool { type == .folder }
    var isEditableText: Bool { type.isTextEditable && size <= 5 * 1024 * 1024 }

    init(_ n: ProjectNode) {
        rel = n.relativePath; url = n.url; name = n.name; type = n.type
        size = n.size; childCount = n.childCount; modified = n.modified; ignored = n.ignored
    }

    init(rel: String, url: URL, name: String, isFolder: Bool) {
        self.rel = rel; self.url = url; self.name = name
        type = ItemType.forURL(url, isDirectory: isFolder)
        let v = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        size = Int64(v?.fileSize ?? 0); modified = v?.contentModificationDate
    }

    static func parent(of rel: String) -> String {
        guard let i = rel.lastIndex(of: "/") else { return "" }
        return String(rel[..<i])
    }

    /// Ancestor folder paths, root ("") first.
    static func ancestors(of rel: String) -> [String] {
        var out: [String] = []
        var p = rel
        while !p.isEmpty { p = parent(of: p); out.insert(p, at: 0) }
        return out
    }
}

struct ProjectOutlineRow: Identifiable {
    let item: ProjectItem
    let depth: Int
    /// A search result line under `item` (filter mode); nil for file and folder rows.
    var match: ContentMatch? = nil
    var id: String { match.map { "\(item.rel)#\($0.id)" } ?? item.rel }
}

/// Items waiting for the 复制到文库 / 引用到画板 dialogs.
struct ProjectItemsRequest: Identifiable {
    let id = UUID()
    let items: [ProjectItem]
}

struct ProjectToast: Identifiable {
    let id = UUID()
    let text: String
    var actionTitle: String?
    var action: (() -> Void)?
}

/// Per-project view state: lazily listed tree, expansion, filter, checks, counts.
@MainActor
final class ProjectModels {
    static let shared = ProjectModels()
    private var models: [UUID: ProjectModel] = [:]

    func model(_ id: UUID, workspace: Workspace) -> ProjectModel {
        if let m = models[id] { return m }
        let m = ProjectModel(id: id, workspace: workspace)
        models[id] = m
        return m
    }

    func drop(_ id: UUID) { models.removeValue(forKey: id) }

    /// The model if the project was opened in this run (no side effects).
    func existingModel(_ id: UUID) -> ProjectModel? { models[id] }
}

@MainActor @Observable
final class ProjectModel {
    nonisolated static let indexLimit = 20_000

    let id: UUID
    @ObservationIgnored unowned let workspace: Workspace

    private(set) var access: ProjectAccess?
    private(set) var root: URL?
    /// Listed folders by relative path.
    private(set) var children: [String: [ProjectItem]] = [:]
    var expanded: Set<String> { didSet { persistExpanded() } }
    var changesFilter = ""
    var trimmedChangesFilter: String { changesFilter.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var collapsedSearchFolders: Set<String> = []
    var filter = "" { didSet { if filter != oldValue { filterDidChange() } } }
    /// Aa · ab · .* and include / exclude globs of the project search.
    var searchOptions = ContentSearchOptions() {
        didSet {
            guard searchOptions != oldValue else { return }
            filterDidChange(delay: 0.15)
        }
    }
    /// 包含 / 排除 fields shown under the filter.
    var showsSearchDetails = false
    /// Search results for `searchedQuery` + `searchedOptions` (rel → matches in the file).
    private(set) var contentHits: [String: [ContentMatch]] = [:]
    /// Files whose names match (same matcher and globs as the content search).
    private(set) var nameHits: [ProjectItem] = []
    private(set) var matchTotal = 0
    /// Matches per folder (rel, including the root "") for the badges.
    private(set) var folderMatchCounts: [String: Int] = [:]
    private(set) var limitHit = false
    private(set) var searchError: String?
    private(set) var searchedQuery = ""
    private(set) var searchedOptions = ContentSearchOptions()
    private(set) var contentSearching = false
    /// Result files collapsed in the filter tree.
    var collapsedHitFiles: Set<String> = []
    /// The result line last opened ("rel#line:column").
    private(set) var activeMatch: String?
    /// Full tree (for filter / expand all), built in the background.
    private(set) var index: [String: [ProjectItem]]?
    private(set) var indexing = false
    var checked: Set<String> = []
    private(set) var flashID: String?
    private(set) var scrollTarget: String?
    private(set) var scrollToken = 0
    private(set) var fileCount: Int?
    private(set) var syncedAt: Date?
    var copyRequest: ProjectItemsRequest?
    var boardRequest: ProjectItemsRequest?
    var toast: ProjectToast?
    /// Git state (spec/v7/12-git.md); `.none` for non-repositories.
    let git = ProjectGit()
    /// Current Git branch (nil when not a repository, detached or not yet read).
    var branchName: String? { git.branch?.head }
    /// 文件 | 变更, remembered per project.
    var outlineMode: OutlineMode {
        didSet {
            guard oldValue != outlineMode else { return }
            UserDefaults.standard.set(outlineMode.rawValue, forKey: "king.project.\(id.uuidString).outlineMode")
            KingLog.info("search", "outline \(oldValue.rawValue) -> \(outlineMode.rawValue)")
            if !searchQuery.isEmpty { scheduleContentSearch(delay: 0) }
        }
    }
    /// Project-relative path of the change shown in the diff view.
    var selectedChange: String?
    @ObservationIgnored private var rules = IgnoreRules()
    @ObservationIgnored private var indexTask: Task<Void, Never>?
    @ObservationIgnored private var countTask: Task<Void, Never>?
    @ObservationIgnored private var contentTask: Task<Void, Never>?
    /// When `index` was last built; content searches rescan once it is older than `indexMaxAge`
    /// so files added, edited or removed on disk since then are searched correctly.
    @ObservationIgnored private var indexBuiltAt: Date?
    static let indexMaxAge: TimeInterval = 3

    init(id: UUID, workspace: Workspace) {
        self.id = id
        self.workspace = workspace
        let saved = workspace.projects.project(id)?.expanded ?? []
        expanded = Set(saved).union([""])
        outlineMode = OutlineMode(rawValue: UserDefaults.standard.string(forKey: "king.project.\(id.uuidString).outlineMode") ?? "") ?? .files
        git.model = self
    }

    /// The 变更 page is showing (a repository and the mode selected).
    var showsChanges: Bool { outlineMode == .changes && git.isRepo }

    /// Selects a change: the diff view shows it; existing files also become the project selection so
    /// ✎ 编辑 and the toolbar work on them.
    func selectChange(_ c: ProjectChange) {
        selectedChange = c.rel
        if c.kind != .deleted, let url = url(for: c.rel), FileManager.default.fileExists(atPath: url.path) {
            workspace.selectInProject(url)
        } else {
            workspace.selectInProject(nil)   // toolbar actions must not act on the previous file
        }
    }

    /// 文件 | 变更. Entering 变更 picks the open file when it changed, else the first change.
    func setOutlineMode(_ mode: OutlineMode, selection: URL?) {
        outlineMode = mode
        guard mode == .changes, git.change(selectedChange) == nil else { return }
        if let rel = rel(for: selection), let c = git.change(rel) { selectChange(c) }
        else if let first = orderedChanges.first { selectChange(first) }
    }

    /// ↑↓ / ⌥↓ past the last change: the neighbouring change file.
    @discardableResult
    func selectAdjacentChange(_ dir: Int, in list: [ProjectChange]) -> Bool {
        guard !list.isEmpty else { return false }
        let i = list.firstIndex { $0.rel == selectedChange } ?? (dir > 0 ? -1 : list.count)
        let j = i + dir
        guard list.indices.contains(j) else { return false }
        selectChange(list[j])
        return true
    }

    /// 打开文件: back to the 文件 page with the file selected and revealed.
    func openChangeInFiles(_ rel: String) {
        guard let url = url(for: rel), FileManager.default.fileExists(atPath: url.path) else { return }
        // A navigation, not a selection change: ← comes back to this diff (the current entry's
        // snapshot records 变更 + the change when it is left).
        workspace.goWithinProject(selection: url, snapshot: LocationSnapshot(projectOutlineMode: OutlineMode.files.rawValue))
        outlineMode = .files
        focus(on: url)
    }

    /// Filtered changes in on-screen order (grouped by folder when 按目录 is on).
    var orderedChanges: [ProjectChange] {
        let list = filteredChanges
        guard UserDefaults.standard.string(forKey: "king.git.changesLayout") == "tree" else { return list }
        return Dictionary(grouping: list, by: \.dir)
            .sorted { $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .flatMap(\.value)
    }

    /// Changes matching the outline filter.
    var filteredChanges: [ProjectChange] {
        let q = trimmedChangesFilter
        guard !q.isEmpty else { return git.changes }
        return git.changes.filter { $0.rel.localizedCaseInsensitiveContains(q) }
    }

    var project: Project? { workspace.projects.project(id) }
    var isAvailable: Bool { if case .available = access { return true }; return false }
    var outlineCollapsed: Bool { project?.outlineCollapsed ?? false }
    var copied: Set<String> { Set(project?.copiedToLibrary ?? []) }

    // MARK: Loading

    /// Resolves the root and lists the root plus remembered expanded folders.
    func load(force: Bool = false) {
        let a = workspace.projects.access(id)
        access = a
        guard case .available(let url) = a else { root = nil; KingLog.warn("project", "load \(id): unavailable \(a)"); return }
        KingLog.info("project", "load \(url.path) force=\(force) expanded=\(expanded.count) filter=\(filter.isEmpty ? "-" : "set")")
        if force || root?.path != url.path {
            root = url
            let s = workspace.settings
            let extra = Set(s.projectIgnoredNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            rules = IgnoreRules.forProject(root: url, respectGitignore: s.projectFollowGitignore, names: extra)
            children = [:]
            index = nil
            indexTask?.cancel()
            indexing = false
            clearSearchResults()
        }
        git.activate(root: url)
        ensureChildren("")
        for rel in expanded { ensureChildren(rel) }
        if !searchQuery.isEmpty { scheduleContentSearch(delay: 0) }
        if fileCount == nil || force { recount() }
    }

    func refresh() {
        load(force: true)
        git.scheduleRefresh(delay: 0)
        workspace.libraryRoot.refresh()
    }

    func ensureChildren(_ rel: String) {
        guard let root, children[rel] == nil else { return }
        let dir = rel.isEmpty ? root : root.appendingPathComponent(rel)
        guard FileService.isDirectory(dir) else { return }
        children[rel] = ProjectTree.children(of: dir, root: root, rules: rules, includeGitIgnored: true).map(ProjectItem.init)
    }

    private func recount() {
        guard let root else { return }
        let rules = self.rules
        countTask?.cancel()
        countTask = Task {
            let n = await ProjectStore.fileCount(root: root, rules: rules)
            guard !Task.isCancelled else { return }
            fileCount = n
            syncedAt = Date()
        }
    }

    /// Builds the full tree off the main actor (capped at `indexLimit` items). With `maxAge`, an
    /// existing index older than that is rebuilt (the old one stays visible until replaced).
    @discardableResult
    func buildIndex(maxAge: TimeInterval? = nil) -> Task<Void, Never>? {
        if let indexTask, indexing { return indexTask }
        if index != nil {
            guard let maxAge, let built = indexBuiltAt, Date().timeIntervalSince(built) > maxAge else { return nil }
        }
        guard let root else { return nil }
        let rules = self.rules
        KingLog.info("search", "index start")
        indexing = true
        let task = Task { [weak self] in
            let nodes = await Task.detached(priority: .userInitiated) {
                Self.scan(root: root, rules: rules)
            }.value
            guard let self, !Task.isCancelled else { return }
            var out: [String: [ProjectItem]] = [:]
            for (k, v) in nodes { out[k] = v.map(ProjectItem.init) }
            KingLog.info("search", "index ready folders=\(out.count)")
            self.index = out
            self.indexBuiltAt = Date()
            for (k, v) in out where self.children[k] == nil { self.children[k] = v }
            self.indexing = false
        }
        indexTask = task
        return task
    }

    nonisolated private static func scan(root: URL, rules: IgnoreRules) -> [String: [ProjectNode]] {
        var out: [String: [ProjectNode]] = [:]
        var queue: [(URL, String)] = [(root, "")]
        var n = 0
        while let next = queue.popLast() {
            let (dir, rel) = next
            // Ignored entries are listed (dimmed) but never descended into or searched.
            let kids = ProjectTree.children(of: dir, root: root, rules: rules, includeGitIgnored: true)
            out[rel] = kids
            n += kids.count
            if n > indexLimit { break }
            for k in kids where k.isFolder && !k.ignored { queue.append((k.url, k.relativePath)) }
        }
        return out
    }

    // MARK: Rows

    func rel(for url: URL?) -> String? {
        guard let url, let root else { return nil }
        let r = root.standardizedFileURL.path, p = url.standardizedFileURL.path
        if p == r { return "" }
        guard p.hasPrefix(r + "/") else { return nil }
        return String(p.dropFirst(r.count + 1))
    }

    func url(for rel: String) -> URL? {
        guard let root else { return nil }
        return rel.isEmpty ? root : root.appendingPathComponent(rel)
    }

    func item(for rel: String) -> ProjectItem? {
        let parent = ProjectItem.parent(of: rel)
        if let hit = children[parent]?.first(where: { $0.rel == rel }) { return hit }
        guard let url = url(for: rel) else { return nil }
        let name = rel.isEmpty ? (project?.name ?? url.lastPathComponent) : url.lastPathComponent
        return ProjectItem(rel: rel, url: url, name: name, isFolder: FileService.isDirectory(url))
    }

    var trimmedFilter: String { filter.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// The text searched for: the filter as typed (spaces count) unless it is blank.
    var searchQuery: String { trimmedFilter.isEmpty ? "" : filter }

    /// The results belong to the current query and options.
    var searchIsCurrent: Bool { searchedQuery == searchQuery && searchedOptions == searchOptions }

    /// Names in the index matching the filter (only once the search for this filter is done).
    var matches: [ProjectItem] { searchIsCurrent ? nameHits : [] }

    /// Matches in a file for the current search.
    func contentMatches(_ rel: String) -> [ContentMatch] {
        searchIsCurrent ? contentHits[rel] ?? [] : []
    }

    /// Files matching by content but not by name (only once the search for this filter is done).
    var contentOnlyMatchCount: Int {
        guard searchIsCurrent else { return 0 }
        let names = Set(nameHits.map(\.rel))
        return contentHits.keys.filter { !names.contains($0) }.count
    }

    // MARK: Content search

    private func filterDidChange(delay: Double = 0.25) {
        collapsedSearchFolders = []
        collapsedHitFiles = []
        if trimmedFilter.isEmpty {
            clearSearchResults()
            clearRevealHighlight()
        }
        scheduleContentSearch(delay: delay)
    }

    private func clearSearchResults() {
        contentHits = [:]
        nameHits = []
        matchTotal = 0
        folderMatchCounts = [:]
        limitHit = false
        searchError = nil
        searchedQuery = ""
        collapsedHitFiles = []
    }

    /// Debounced search of names and file contents (files in the index, text only, ≤ 2 MB).
    @discardableResult
    func scheduleContentSearch(delay: Double = 0.25) -> Task<Void, Never>? {
        if contentSearching { KingLog.info("search", "cancel pending search") }
        contentTask?.cancel()
        let q = searchQuery
        let options = searchOptions
        guard !q.isEmpty, !showsChanges else {
            contentTask = nil
            contentSearching = false
            return nil
        }
        KingLog.info("search", "schedule file search")
        searchError = nil
        contentSearching = true
        let task = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            await self.buildIndex(maxAge: Self.indexMaxAge)?.value
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    self.contentSearching = false
                    self.contentTask = nil
                }
            }
            guard let index = self.index else {
                self.clearSearchResults()
                self.searchError = L("Index unavailable. Refresh the outline.", zh: "索引不可用，请刷新目录大纲。")
                KingLog.warn("search", "index unavailable")
                return
            }
            let matcher: ContentMatcher
            do { matcher = try ContentMatcher(query: q, options: options) } catch {
                self.clearSearchResults()
                if case .invalidRegex(let message)? = error as? ContentMatcher.Failure { self.searchError = message }
                self.searchedQuery = q
                self.searchedOptions = options
                KingLog.warn("search", "invalid search pattern")
                return
            }
            let globs = PathGlobFilter(include: options.include, exclude: options.exclude)
            let items = index.values.joined().filter { !$0.ignored && (globs.isEmpty || globs.allows($0.rel)) }
            let names = items.filter { !$0.isFolder && matcher.matches($0.name) }
            // Sizes in the index can be stale; ContentSearch checks the bytes it reads.
            let files = items.filter { !$0.isFolder }
                .map { ContentSearch.File(key: $0.rel, url: $0.url, size: $0.size) }
            let cancel = SearchCancellation()
            let work = Task.detached(priority: .userInitiated) {
                ContentSearch.search(files, matcher: matcher, cancel: cancel)
            }
            let result = await withTaskCancellationHandler { await work.value } onCancel: { cancel.cancel() }
            guard !Task.isCancelled else { return }
            var hits: [String: [ContentMatch]] = [:]
            var folders: [String: Int] = [:]
            for f in result.files {
                hits[f.key] = f.matches
                for a in ProjectItem.ancestors(of: f.key) { folders[a, default: 0] += f.matches.count }
            }
            self.contentHits = hits
            self.nameHits = names
            self.matchTotal = result.totalMatches
            self.folderMatchCounts = folders
            self.limitHit = result.limitHit
            self.searchError = nil
            self.searchedQuery = q
            self.searchedOptions = options
            KingLog.info("search", "complete names=\(names.count) files=\(hits.count) matches=\(result.totalMatches)")
        }
        contentTask = task
        return task
    }

    /// Files matching by name only (no content matches), for the summary line.
    var contentOnlyNameCount: Int {
        guard searchIsCurrent else { return 0 }
        return nameHits.filter { contentHits[$0.rel] == nil }.count
    }

    var hasCollapsedResults: Bool { !collapsedSearchFolders.isEmpty || !collapsedHitFiles.isEmpty }

    func setAllHitsCollapsed(_ collapsed: Bool) {
        if !collapsed { collapsedSearchFolders = [] }
        collapsedHitFiles = collapsed ? Set(contentHits.keys) : []
    }

    func toggleHitsCollapsed(_ rel: String) {
        if collapsedHitFiles.contains(rel) { collapsedHitFiles.remove(rel) } else { collapsedHitFiles.insert(rel) }
    }

    /// Opens the file and reveals the match: selected, all matches highlighted, scrolled into view.
    func reveal(_ match: ContentMatch, in rel: String) {
        guard let url = url(for: rel) else { return }
        activeMatch = "\(rel)#\(match.id)"
        workspace.revealSearchMatch(url, SearchReveal(
            line: match.line, column: match.column, length: match.length, text: match.text, query: searchedQuery,
            caseSensitive: searchedOptions.caseSensitive, wholeWord: searchedOptions.wholeWord, regex: searchedOptions.regex))
    }

    /// Removes the result highlights left in the open document.
    private func clearRevealHighlight() {
        guard activeMatch != nil else { return }
        activeMatch = nil
        workspace.active?.findTarget?.clearFind()
    }

    var rows: [ProjectOutlineRow] {
        guard let root else { return [] }
        var rootItem = ProjectItem(rel: "", url: root, name: root.lastPathComponent, isFolder: true)
        rootItem.childCount = children[""]?.count
        var out = [ProjectOutlineRow(item: rootItem, depth: 0)]
        if trimmedFilter.isEmpty {
            guard expanded.contains("") else { return out }
            func walk(_ rel: String, _ depth: Int) {
                for c in children[rel] ?? [] {
                    out.append(ProjectOutlineRow(item: c, depth: depth))
                    if c.isFolder && expanded.contains(c.rel) { walk(c.rel, depth + 1) }
                }
            }
            walk("", 1)
        } else {
            // An unfiltered child count must never masquerade as a search result.
            guard let index, searchIsCurrent, !nameHits.isEmpty || !contentHits.isEmpty else { return [] }
            guard isFolderExpanded("") else { return out }
            var keep = Set<String>()
            let hits = nameHits.map(\.rel) + contentHits.keys
            for rel in hits {
                keep.insert(rel)
                for a in ProjectItem.ancestors(of: rel) { keep.insert(a) }
            }
            func walk(_ rel: String, _ depth: Int) {
                for c in index[rel] ?? [] where keep.contains(c.rel) {
                    out.append(ProjectOutlineRow(item: c, depth: depth))
                    if c.isFolder {
                        if isFolderExpanded(c.rel) { walk(c.rel, depth + 1) }
                        continue
                    }
                    guard !collapsedHitFiles.contains(c.rel) else { continue }
                    for m in contentMatches(c.rel) { out.append(ProjectOutlineRow(item: c, depth: depth + 1, match: m)) }
                }
            }
            walk("", 1)
        }
        return out
    }

    // MARK: Expansion

    func isFolderExpanded(_ rel: String) -> Bool {
        trimmedFilter.isEmpty ? expanded.contains(rel) : !collapsedSearchFolders.contains(rel)
    }

    func toggleExpanded(_ rel: String) {
        if !trimmedFilter.isEmpty {
            if !collapsedSearchFolders.insert(rel).inserted { collapsedSearchFolders.remove(rel) }
            return
        }
        if expanded.contains(rel) { expanded.remove(rel) } else { ensureChildren(rel); expanded.insert(rel) }
    }

    /// 全部收起: keeps the root and the first level.
    func collapseAll() { expanded = [""] }

    private func persistExpanded() {
        let list = expanded.filter { !$0.isEmpty }.sorted()
        guard project?.expanded != list else { return }
        workspace.projects.update(id) { $0.expanded = list }
    }

    func setOutlineCollapsed(_ collapsed: Bool) {
        workspace.projects.update(id) { $0.outlineCollapsed = collapsed }
    }

    func toggleOutline() { setOutlineCollapsed(!outlineCollapsed) }

    /// ◎ 聚焦当前文件: shows the outline, clears the filter, collapses every other folder so only
    /// the current file's ancestors stay expanded, then centers and flashes it.
    func focus(on url: URL?) {
        guard let rel = rel(for: url), !rel.isEmpty else { return }
        if outlineCollapsed { setOutlineCollapsed(false) }
        if !filter.isEmpty { filter = "" }
        var e: Set<String> = [""]
        for a in ProjectItem.ancestors(of: rel) { ensureChildren(a); e.insert(a) }
        expanded = e
        scrollTarget = rel
        flashID = rel
        // Let the outline lay out the newly expanded rows before scrolling.
        Task {
            try? await Task.sleep(for: .milliseconds(60))
            scrollToken += 1
            try? await Task.sleep(for: .milliseconds(1400))
            if flashID == rel { flashID = nil }
        }
    }

    // MARK: Moving (outline drag)

    /// The outline row under a drag and the folder it would move into (nil = not possible here).
    struct DropHover: Equatable {
        var row: String
        var folder: String?
    }
    var dropHover: DropHover?

    /// What dragging `item` moves: the checked set when it is part of it, otherwise just the item.
    func dragged(_ item: ProjectItem) -> [String] {
        checked.contains(item.rel) ? checked.sorted() : [item.rel]
    }

    /// Items moved on disk: expansion, checks and 「已复制」 marks follow, then the tree is listed again.
    func itemsMoved(_ steps: [ProjectMove.Step]) {
        func now(_ rel: String) -> String { ProjectMove.relocated(rel, by: steps) }
        expanded = Set(expanded.map(now))
        checked = Set(checked.map(now))
        if let list = project?.copiedToLibrary, list.map(now) != list {
            workspace.projects.update(id) { $0.copiedToLibrary = list.map(now) }
        }
        refresh()
    }

    /// Opens the target folder and flashes the first moved row at its sorted place.
    func revealMoved(_ rels: [String], in folder: String) {
        for a in ProjectItem.ancestors(of: folder) + [folder] { ensureChildren(a); expanded.insert(a) }
        guard let first = rels.first else { return }
        flashID = first
        Task {
            try? await Task.sleep(for: .milliseconds(1400))
            if flashID == first { flashID = nil }
        }
    }

    // MARK: Checks

    func toggleChecked(_ rel: String) {
        if checked.contains(rel) { checked.remove(rel) } else { checked.insert(rel) }
    }

    var checkedItems: [ProjectItem] { checked.sorted().compactMap(item(for:)) }

    /// Checked items, or the selected item when nothing is checked.
    func targets(selection: URL?) -> [ProjectItem] {
        if !checked.isEmpty { return checkedItems }
        guard let rel = rel(for: selection), !rel.isEmpty, let item = item(for: rel) else { return [] }
        return [item]
    }

    func requestCopy(selection: URL?) {
        let items = targets(selection: selection)
        guard !items.isEmpty else { showToast(L("Select or check files to copy first", zh: "请先选择或勾选要复制的文件")); return }
        copyRequest = ProjectItemsRequest(items: items)
    }

    func requestBoard(selection: URL?) {
        let items = targets(selection: selection)
        guard !items.isEmpty else { showToast(L("Select or check files to reference first", zh: "请先选择或勾选要引用的文件")); return }
        boardRequest = ProjectItemsRequest(items: items)
    }

    func showToast(_ text: String, actionTitle: String? = nil, action: (() -> Void)? = nil) {
        let t = ProjectToast(text: text, actionTitle: actionTitle, action: action)
        toast = t
        Task {
            try? await Task.sleep(for: .seconds(4))
            if toast?.id == t.id { toast = nil }
        }
    }

    // MARK: Outline search (⇧⌘F, or ⌘F with no searchable file selected)

    /// Set to focus the outline search field; the outline panel consumes it (also when it's only
    /// about to appear, expanded from the collapsed rail).
    var wantsSearchFocus = false

    func focusSearch() {
        if outlineCollapsed { setOutlineCollapsed(false) }
        wantsSearchFocus = true
    }
}

/// Root access recovery (system picker preselecting the old location).
@MainActor
enum ProjectActions {
    static func reauthorize(_ project: Project, workspace: Workspace) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = project.rootURL.deletingLastPathComponent()
        panel.message = L("Choose the folder containing Project “\(project.name)” to grant access", zh: "选择项目“\(project.name)”所在的文件夹以授予访问权限")
        panel.prompt = L("Authorize", zh: "授权")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workspace.projects.reauthorize(project.id, with: url)
        ProjectModels.shared.model(project.id, workspace: workspace).load(force: true)
    }

    static func openInTerminal(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
