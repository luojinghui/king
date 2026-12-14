import Foundation
import Observation
import FileOneCore

@MainActor @Observable
final class FileNode: Identifiable {
    let url: URL
    let isDirectory: Bool
    var children: [FileNode]?
    var isExpanded = false
    var isLoading = false
    /// The loading indicator, shown only when a listing takes noticeably long.
    var showsSpinner = false
    /// Callbacks waiting for an in-flight load of this directory.
    @ObservationIgnored var loadWaiters: [() -> Void] = []

    nonisolated var id: String { url.path }
    var name: String { url.lastPathComponent }
    var kind: FileKind { FileKind.forURL(url) }

    init(url: URL, isDirectory: Bool) {
        self.url = url.standardizedFileURL
        self.isDirectory = isDirectory
    }
}

struct TreeRow: Identifiable {
    let node: FileNode
    let depth: Int
    var id: String { node.id }
}

struct FilterRow: Identifiable, Hashable {
    let url: URL
    let isDirectory: Bool
    let depth: Int
    var id: String { url.path }
}

/// The Files panel: browsing root, lazily loaded nodes, selection and filtering.
@MainActor @Observable
final class FileTreeModel {
    private(set) var root: FileNode?
    var selectedURL: URL?
    /// Bumped by every reveal so the panel scrolls even when the selection is unchanged.
    private(set) var revealCount = 0
    var filter = "" { didSet { scheduleFilter() } }
    private(set) var filterRows: [FilterRow] = []
    private(set) var isFiltering = false
    private(set) var filterTruncated = false
    @ObservationIgnored private var filterTask: Task<Void, Never>?

    var rootURL: URL? { root?.url }

    func setRoot(_ url: URL) {
        let url = url.standardizedFileURL
        guard root?.url.path != url.path else { return }
        let node = FileNode(url: url, isDirectory: true)
        node.isExpanded = true
        root = node
        rebuildRows()
        load(node)
        if !filter.isEmpty { scheduleFilter() }
    }

    func load(_ node: FileNode, then: (() -> Void)? = nil) {
        guard node.isDirectory else { then?(); return }
        if let then { node.loadWaiters.append(then) }
        // A load already in flight will run the waiters when it finishes.
        guard !node.isLoading else { return }
        node.isLoading = true
        let url = node.url
        // Most folders list in a few milliseconds; only show the spinner for slow ones.
        let spinner = Task {
            try? await Task.sleep(for: .milliseconds(150))
            if !Task.isCancelled { node.showsSpinner = true }
        }
        Task {
            let entries = await Task.detached(priority: .userInitiated) { FileService.list(url) }.value
            let previous = Dictionary((node.children ?? []).map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            node.children = entries.map { previous[$0.url.path] ?? FileNode(url: $0.url, isDirectory: $0.isDirectory) }
            node.isLoading = false
            spinner.cancel()
            node.showsSpinner = false
            if node === root || rows.contains(where: { $0.node === node }) { rebuildRows() }
            let waiters = node.loadWaiters
            node.loadWaiters = []
            waiters.forEach { $0() }
        }
    }

    func toggle(_ node: FileNode) {
        guard node.isDirectory else { return }
        node.isExpanded.toggle()
        rebuildRows()
        if node.isExpanded && node.children == nil { load(node) }
    }

    /// Toggles the visible folder at `path`. Looked up at click time so row views never act on a
    /// stale node left over from a previous root.
    func toggle(path: String) {
        guard let node = rows.first(where: { $0.id == path })?.node else { return }
        toggle(node)
    }

    /// Collapses every sub-directory; the root and its direct entries stay visible.
    func collapseAll() {
        guard let root else { return }
        func collapse(_ n: FileNode) {
            for c in n.children ?? [] where c.isDirectory {
                c.isExpanded = false
                collapse(c)
            }
        }
        collapse(root)
        root.isExpanded = true
        rebuildRows()
    }

    /// Shows the file in the tree, opening each folder level from the root down to the file.
    /// - Parameter preferredRoot: root to use when the current one doesn't contain the file
    ///   (the file's project, or a folder a couple of levels above it).
    func reveal(_ url: URL, preferredRoot: URL? = nil) {
        let url = url.standardizedFileURL
        selectedURL = url
        revealCount += 1
        let keepCurrent = root.map { FileService.isAncestor($0.url, of: url) && $0.url != url } ?? false
        if !keepCurrent {
            setRoot(preferredRoot ?? Self.defaultRoot(for: url))
        }
        guard let root else { return }
        let relative = url.path.dropFirst(root.url.path.count).split(separator: "/").map(String.init)
        expand(root, along: Array(relative.dropLast()))
    }

    /// The file's folder, going up at most `levels` more, but never above the home folder
    /// or to a volume root such as "/" or "/Volumes/X".
    nonisolated static func defaultRoot(for file: URL, levels: Int = 2) -> URL {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL.path
        var dir = file.standardizedFileURL.deletingLastPathComponent()
        for _ in 0..<levels {
            let parent = dir.deletingLastPathComponent()
            let path = parent.path
            let components = parent.pathComponents.count
            if path == "/" || components <= 2 { break }                 // "/" or "/Users", "/Volumes"
            if parent.pathComponents.first == "/" && parent.pathComponents.dropFirst().first == "Volumes" && components <= 3 { break }
            if path == home || home.hasPrefix(path + "/") { break }     // never root at or above the home folder
            dir = parent
        }
        return dir
    }

    private func expand(_ node: FileNode, along components: [String]) {
        if !node.isExpanded {
            node.isExpanded = true
            rebuildRows()
        }
        guard let first = components.first else {
            if node.children == nil { load(node) }
            return
        }
        let next = {
            if let child = node.children?.first(where: { $0.name == first && $0.isDirectory }) {
                self.expand(child, along: Array(components.dropFirst()))
            }
        }
        if node.children == nil { load(node, then: next) } else { next() }
    }

    /// Reloads directories that are currently loaded, keeping expansion state.
    func refresh() {
        guard let root else { return }
        func reload(_ n: FileNode) {
            guard n.isDirectory, n.children != nil else { return }
            load(n) { for c in n.children ?? [] where c.isExpanded { reload(c) } }
        }
        reload(root)
        if !filter.isEmpty { scheduleFilter() }
    }

    /// Visible rows in display order. Stored and rebuilt after structural changes, so the panel
    /// doesn't walk the whole tree several times per update.
    private(set) var rows: [TreeRow] = []

    private func rebuildRows() {
        guard let root else { rows = []; return }
        var out: [TreeRow] = [TreeRow(node: root, depth: 0)]
        func walk(_ n: FileNode, _ depth: Int) {
            guard n.isExpanded, let children = n.children else { return }
            for c in children {
                out.append(TreeRow(node: c, depth: depth))
                walk(c, depth + 1)
            }
        }
        walk(root, 1)
        rows = out
    }

    // MARK: Filtering

    private func scheduleFilter() {
        filterTask?.cancel()
        let query = filter.trimmingCharacters(in: .whitespaces)
        guard !query.isEmpty, let rootURL = root?.url else {
            filterRows = []
            isFiltering = false
            return
        }
        isFiltering = true
        filterTask = Task {
            try? await Task.sleep(for: .milliseconds(180))
            if Task.isCancelled { return }
            let result = await Task.detached(priority: .userInitiated) {
                Self.search(root: rootURL, query: query)
            }.value
            if Task.isCancelled { return }
            filterRows = result.rows
            filterTruncated = result.truncated
            isFiltering = false
        }
    }

    /// Matches file and folder names below `root`, keeping the parent path of each match.
    nonisolated static func search(root: URL, query: String, limit: Int = 500, scanLimit: Int = 60_000)
        -> (rows: [FilterRow], truncated: Bool) {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let e = fm.enumerator(at: root, includingPropertiesForKeys: keys,
                                    options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return ([], false) }
        var matches: [(URL, Bool)] = []
        var scanned = 0
        var truncated = false
        for case let url as URL in e {
            scanned += 1
            if scanned > scanLimit || matches.count >= limit { truncated = true; break }
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            if isDir, url.lastPathComponent == "node_modules" { e.skipDescendants() }
            if url.lastPathComponent.localizedCaseInsensitiveContains(query) {
                matches.append((url.standardizedFileURL, isDir))
            }
        }
        // Build a tree of matches plus their ancestors, sorted like the browser.
        let rootPath = root.standardizedFileURL.path
        var nodes: [String: Bool] = [:] // path -> isDirectory
        for (url, isDir) in matches {
            nodes[url.path] = isDir
            var parent = url.deletingLastPathComponent()
            while parent.path.count > rootPath.count, parent.path.hasPrefix(rootPath) {
                nodes[parent.path] = true
                parent = parent.deletingLastPathComponent()
            }
        }
        var childrenOf: [String: [String]] = [:]
        for path in nodes.keys {
            childrenOf[(path as NSString).deletingLastPathComponent, default: []].append(path)
        }
        var rows: [FilterRow] = []
        func emit(_ parent: String, _ depth: Int) {
            let kids = (childrenOf[parent] ?? []).sorted { a, b in
                let da = nodes[a] ?? false, db = nodes[b] ?? false
                if da != db { return da }
                return (a as NSString).lastPathComponent.localizedStandardCompare((b as NSString).lastPathComponent) == .orderedAscending
            }
            for k in kids {
                rows.append(FilterRow(url: URL(fileURLWithPath: k), isDirectory: nodes[k] ?? false, depth: depth))
                emit(k, depth + 1)
            }
        }
        emit(rootPath, 1)
        return (rows, truncated)
    }
}
