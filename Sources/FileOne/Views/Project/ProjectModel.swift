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
        case .blue: return "蓝"
        case .amber: return "琥珀"
        case .green: return "绿"
        case .rose: return "玫瑰"
        case .violet: return "紫"
        case .teal: return "青"
        case .slate: return "石板"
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
        if now.timeIntervalSince(date) < 60 { return "刚刚" }
        let f = RelativeDateTimeFormatter()
        f.locale = Locale(identifier: "zh_CN")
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
    var id: String { item.rel }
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
final class ProjectModel: FindTarget {
    static let indexLimit = 20_000

    let id: UUID
    @ObservationIgnored unowned let workspace: Workspace

    private(set) var access: ProjectAccess?
    private(set) var root: URL?
    /// Listed folders by relative path.
    private(set) var children: [String: [ProjectItem]] = [:]
    var expanded: Set<String> { didSet { persistExpanded() } }
    var filter = "" { didSet { if filter != oldValue { scheduleContentSearch() } } }
    /// Files whose contents match the filter (rel → first matching line), for the current `contentQuery`.
    private(set) var contentHits: [String: ContentSearchHit] = [:]
    private(set) var contentQuery = ""
    private(set) var contentSearching = false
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
        didSet { UserDefaults.standard.set(outlineMode.rawValue, forKey: "king.project.\(id.uuidString).outlineMode") }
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
        let q = trimmedFilter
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
        guard case .available(let url) = a else { root = nil; return }
        if force || root?.path != url.path {
            root = url
            let s = workspace.settings
            let extra = Set(s.projectIgnoredNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            rules = IgnoreRules.forProject(root: url, respectGitignore: s.projectFollowGitignore, names: extra)
            children = [:]
            index = nil
            indexTask?.cancel()
            indexing = false
            contentQuery = ""
            contentHits = [:]
        }
        git.activate(root: url)
        ensureChildren("")
        for rel in expanded { ensureChildren(rel) }
        if !filter.isEmpty { buildIndex(); scheduleContentSearch(delay: 0) }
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
        indexing = true
        let task = Task { [weak self] in
            let nodes = await Task.detached(priority: .userInitiated) {
                Self.scan(root: root, rules: rules)
            }.value
            guard let self, !Task.isCancelled else { return }
            var out: [String: [ProjectItem]] = [:]
            for (k, v) in nodes { out[k] = v.map(ProjectItem.init) }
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

    /// Names in the index matching the filter.
    var matches: [ProjectItem] {
        let q = trimmedFilter
        guard !q.isEmpty, let index else { return [] }
        return index.values.joined().filter { !$0.ignored && $0.name.localizedCaseInsensitiveContains(q) }
    }

    /// Content hit for a file, when the current filter's content search found one.
    func contentHit(_ rel: String) -> ContentSearchHit? {
        contentQuery == trimmedFilter ? contentHits[rel] : nil
    }

    /// Files matching by content but not by name (only once the search for this filter is done).
    var contentOnlyMatchCount: Int {
        guard contentQuery == trimmedFilter else { return 0 }
        let names = Set(matches.map(\.rel))
        return contentHits.keys.filter { !names.contains($0) }.count
    }

    // MARK: Content search

    /// Debounced search of file contents for the filter (files in the index, text only, ≤ 1 MB).
    @discardableResult
    func scheduleContentSearch(delay: Double = 0.25) -> Task<Void, Never>? {
        contentTask?.cancel()
        let q = trimmedFilter
        guard !q.isEmpty, !showsChanges else {
            contentTask = nil
            contentSearching = false
            return nil
        }
        contentSearching = true
        let task = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled, let self else { return }
            await self.buildIndex(maxAge: Self.indexMaxAge)?.value
            guard !Task.isCancelled, let index = self.index else { return }
            // Sizes in the index can be stale; ContentSearch checks the bytes it reads.
            let files = index.values.joined()
                .filter { !$0.isFolder && !$0.ignored }
                .sorted { $0.rel < $1.rel }
                .map { ContentSearch.File(key: $0.rel, url: $0.url, size: $0.size) }
            let work = Task.detached(priority: .userInitiated) {
                ContentSearch.search(files, query: q, isCancelled: { Task.isCancelled })
            }
            let hits = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { return }
            self.contentHits = hits
            self.contentQuery = q
            self.contentSearching = false
        }
        contentTask = task
        return task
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
            guard let index else { return out }
            var keep = Set<String>()
            var hits = matches.map(\.rel)
            if contentQuery == trimmedFilter { hits += contentHits.keys }
            for rel in hits {
                keep.insert(rel)
                for a in ProjectItem.ancestors(of: rel) { keep.insert(a) }
            }
            func walk(_ rel: String, _ depth: Int) {
                for c in index[rel] ?? [] where keep.contains(c.rel) {
                    out.append(ProjectOutlineRow(item: c, depth: depth))
                    if c.isFolder { walk(c.rel, depth + 1) }
                }
            }
            walk("", 1)
        }
        return out
    }

    // MARK: Expansion

    func toggleExpanded(_ rel: String) {
        if expanded.contains(rel) { expanded.remove(rel) } else { ensureChildren(rel); expanded.insert(rel) }
    }

    /// 全部折叠: keeps the root and the first level.
    func collapseAll() { expanded = [""] }

    func expandAll() {
        let apply = { [weak self] in
            guard let self, let index = self.index else { return }
            self.expanded = Set(index.keys)
        }
        if index != nil { apply(); return }
        let task = buildIndex()
        Task { await task?.value; apply() }
    }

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
        guard !items.isEmpty else { showToast("请先选择或勾选要复制的文件"); return }
        copyRequest = ProjectItemsRequest(items: items)
    }

    func requestBoard(selection: URL?) {
        let items = targets(selection: selection)
        guard !items.isEmpty else { showToast("请先选择或勾选要引用的文件"); return }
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

    // MARK: FindTarget (⌘F drives the outline filter)

    func find(_ q: String, index wanted: Int) async -> (count: Int, index: Int) {
        if outlineCollapsed { setOutlineCollapsed(false) }
        filter = q
        guard !trimmedFilter.isEmpty else { return (0, 0) }
        if showsChanges {
            let n = filteredChanges.count
            return (n, n == 0 ? 0 : ((wanted % n) + n) % n)
        }
        await buildIndex()?.value
        await scheduleContentSearch(delay: 0)?.value
        let n = matches.count + contentOnlyMatchCount
        return (n, n == 0 ? 0 : ((wanted % n) + n) % n)
    }

    func clearFind() { filter = "" }
}

/// Root access recovery (system picker preselecting the old location).
@MainActor
enum ProjectActions {
    static func reauthorize(_ project: Project, workspace: Workspace) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = project.rootURL.deletingLastPathComponent()
        panel.message = "选择项目“\(project.name)”所在的文件夹以授予访问权限"
        panel.prompt = "授权"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workspace.projects.reauthorize(project.id, with: url)
        ProjectModels.shared.model(project.id, workspace: workspace).load(force: true)
    }

    static func openInTerminal(_ url: URL) {
        guard let app = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.Terminal") else { return }
        NSWorkspace.shared.open([url], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration())
    }
}
