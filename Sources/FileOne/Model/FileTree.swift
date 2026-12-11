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
    var filter = "" { didSet { scheduleFilter() } }
    private(set) var filterRows: [FilterRow] = []
    private(set) var isFiltering = false
    private(set) var filterTruncated = false
    @ObservationIgnored private var filterTask: Task<Void, Never>?

    var rootURL: URL? { root?.url }

    func setRoot(_ url: URL) {
        let url = url.standardizedFileURL
        guard root?.url != url else { return }
        let node = FileNode(url: url, isDirectory: true)
        node.isExpanded = true
        root = node
        load(node)
        if !filter.isEmpty { scheduleFilter() }
    }

    func load(_ node: FileNode, then: (() -> Void)? = nil) {
        guard node.isDirectory, !node.isLoading else { then?(); return }
        node.isLoading = true
        let url = node.url
        Task {
            let entries = await Task.detached(priority: .userInitiated) { FileService.list(url) }.value
            let previous = Dictionary((node.children ?? []).map { ($0.url.path, $0) }, uniquingKeysWith: { a, _ in a })
            node.children = entries.map { previous[$0.url.path] ?? FileNode(url: $0.url, isDirectory: $0.isDirectory) }
            node.isLoading = false
            then?()
        }
    }

    func toggle(_ node: FileNode) {
        guard node.isDirectory else { return }
        node.isExpanded.toggle()
        if node.isExpanded && node.children == nil { load(node) }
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
    }

    /// Shows the file in the tree. Keeps the current root when it contains the file.
    func reveal(_ url: URL) {
        let url = url.standardizedFileURL
        selectedURL = url
        if root == nil || !FileService.isAncestor(root!.url, of: url) || root!.url == url {
            setRoot(url.deletingLastPathComponent())
        }
        guard let root else { return }
        let relative = url.path.dropFirst(root.url.path.count).split(separator: "/").map(String.init)
        expand(root, along: Array(relative.dropLast()))
    }

    private func expand(_ node: FileNode, along components: [String]) {
        node.isExpanded = true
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

    var rows: [TreeRow] {
        guard let root else { return [] }
        var out: [TreeRow] = [TreeRow(node: root, depth: 0)]
        func walk(_ n: FileNode, _ depth: Int) {
            guard n.isExpanded, let children = n.children else { return }
            for c in children {
                out.append(TreeRow(node: c, depth: depth))
                walk(c, depth + 1)
            }
        }
        walk(root, 1)
        return out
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
