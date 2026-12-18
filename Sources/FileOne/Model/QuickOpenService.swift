import Foundation
import Observation
import KingServices

/// Keeps the ⌘K index of the library and every reachable project fresh (spec 05 §2, FND-05 / DATA-06).
/// The cached index answers immediately; rescans run in the background on launch and whenever the panel
/// opens, and `revision` bumps when results may have changed.
@MainActor @Observable
final class QuickOpenService {
    static let shared = QuickOpenService()

    /// The cache is read on the first refresh, off the main thread.
    @ObservationIgnored let index = QuickOpenIndex(loadCacheNow: false)
    private(set) var revision = 0
    private(set) var isScanning = false

    @ObservationIgnored private var libraryState: (root: String, revision: Int)?
    @ObservationIgnored private var projectScans: [UUID: Date] = [:]
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Projects are rescanned at most this often (they have no file watcher).
    static let projectInterval: TimeInterval = 60

    private struct Job: Sendable {
        var scope: QuickOpenScope
        var root: URL
        var rules: IgnoreRules?
        var showHidden: Bool
    }

    /// Schedules rescans of whatever is stale. Cheap when nothing changed.
    func refresh(_ workspace: Workspace, force: Bool = false) {
        guard task == nil else { return }
        var jobs: [Job] = []
        let lib = workspace.libraryRoot
        let rootPath = lib.rootURL.path
        if force || libraryState?.root != rootPath || libraryState?.revision != lib.version {
            libraryState = (rootPath, lib.version)
            jobs.append(Job(scope: .library, root: lib.rootURL, rules: nil, showHidden: workspace.settings.showHiddenFiles))
        }
        let s = workspace.settings
        let extra = Set(s.projectIgnoredNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
        let now = Date()
        var live: Set<QuickOpenScope> = [.library]
        for p in workspace.projects.projects {
            live.insert(.project(p.id))
            if !force, let last = projectScans[p.id], now.timeIntervalSince(last) < Self.projectInterval { continue }
            guard case .available(let root) = workspace.projects.access(p.id) else { continue }
            projectScans[p.id] = now
            let rules = IgnoreRules.forProject(root: root, respectGitignore: s.projectFollowGitignore, names: extra)
            jobs.append(Job(scope: .project(p.id), root: root, rules: rules, showHidden: false))
        }
        let index = self.index
        isScanning = !jobs.isEmpty
        task = Task { [weak self] in
            // Decode the cached index off the main thread so ⌘K has results before the rescans finish.
            await Task.detached(priority: .utility) {
                index.loadCacheIfNeeded()
                index.retain(scopes: live)
            }.value
            self?.revision &+= 1
            for job in jobs {
                await Task.detached(priority: .utility) {
                    index.rebuild(scope: job.scope, root: job.root, persist: false) { name, rel, isDir in
                        if let rules = job.rules { return rules.isIgnored(name: name, relativePath: rel, isDirectory: isDir) }
                        if name == KingLayout.privateFolder || name == ".DS_Store" { return true }
                        return name.hasPrefix(".") && !job.showHidden
                    }
                }.value
                self?.revision &+= 1
            }
            // One cache write per refresh (it holds every scope).
            if !jobs.isEmpty { await Task.detached(priority: .background) { index.saveCache() }.value }
            self?.isScanning = false
            self?.task = nil
        }
    }

    /// Settings → 清除缓存: drops the index; the next refresh rebuilds it.
    func clear() {
        index.clear()
        libraryState = nil
        projectScans.removeAll()
        revision &+= 1
    }
}
