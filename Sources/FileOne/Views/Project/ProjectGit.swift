import AppKit
import Observation
import FileOneCore
import KingServices

/// A change shown in the 变更 page, with project-relative paths.
struct ProjectChange: Identifiable, Equatable {
    let change: GitChange
    /// Project-relative path.
    let rel: String
    var id: String { rel }
    var kind: GitChangeKind { change.kind }
    var name: String { (rel as NSString).lastPathComponent }
    var dir: String { ProjectItem.parent(of: rel) }
}

/// 文件 | 变更 (spec/v7/12-git.md §2.1).
enum OutlineMode: String { case files, changes }

/// A branch switch waiting for the 「有未提交变更」 dialog.
struct PendingSwitch: Identifiable {
    let id = UUID()
    let branch: GitBranch
    /// Uncommitted paths in the whole repository (repository-relative, "M path" style).
    let dirty: [(kind: GitChangeKind, path: String)]
    let dirtyCount: Int
}

/// Git state of one project (spec/v7/12-git.md): repository detection, status refresh on file system
/// events, branches and switching. Owned by `ProjectModel`.
@MainActor @Observable
final class ProjectGit {
    enum Availability: Equatable { case unknown, none, missingTool, repo(GitRepo) }

    private(set) var availability: Availability = .unknown
    private(set) var snapshot: GitSnapshot?
    private(set) var error: String?
    /// Bumped on every successful refresh (diff views reload on it).
    private(set) var revision = 0
    private(set) var branches: [GitBranch] = []
    /// Display rows for the branch list, rebuilt only when the branches change.
    private(set) var branchRows: [BranchRowData] = []
    private(set) var lastFetch: Date?
    private(set) var switching = false
    var pendingSwitch: PendingSwitch?

    /// Derived for the 文件 page markers.
    private(set) var fileStatus: [String: GitChangeKind] = [:]
    private(set) var dirtyFolders: Set<String> = []
    private(set) var changes: [ProjectChange] = []

    @ObservationIgnored private var gitURL: URL?
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var watch: WatchService?
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var running = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var activeObserver: NSObjectProtocol?
    @ObservationIgnored weak var model: ProjectModel?

    var repo: GitRepo? { if case .repo(let r) = availability { return r }; return nil }
    var isRepo: Bool { repo != nil }
    var branch: GitBranchStatus? { snapshot?.branch }

    // MARK: Lifecycle

    /// Detects the repository and starts watching. Called when the project view appears.
    func activate(root: URL) {
        if self.root?.path != root.path {
            self.root = root
            availability = .unknown
            snapshot = nil
            apply([])
        }
        if activeObserver == nil {
            activeObserver = NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.scheduleRefresh(delay: 0) }
            }
        }
        Task { await detect() }
    }

    /// Stops watching when the project view goes away.
    func deactivate() {
        watch?.stop()
        watch = nil
        if let o = activeObserver { NotificationCenter.default.removeObserver(o); activeObserver = nil }
    }

    private func detect() async {
        guard let root else { return }
        if gitURL == nil { gitURL = await Task.detached { GitService.locateGit() }.value }
        guard let git = gitURL else { availability = .missingTool; KingLog.warn("git", "git not found"); return }
        guard let repo = await GitService.repo(git: git, projectRoot: root) else {
            KingLog.info("git", "no repository at \(root.path)")
            availability = .none
            watch?.stop(); watch = nil
            return
        }
        if availability != .repo(repo) { availability = .repo(repo) }
        startWatching(repo)
        await refreshNow()
        await loadBranches()   // ready before the branch list is first opened
    }

    private func startWatching(_ repo: GitRepo) {
        guard watch == nil, let root else { return }
        var roots = [root]
        // The git dir lives outside the project when the project is a subfolder or a worktree.
        if !repo.gitDir.path.hasPrefix(root.path + "/") { roots.append(repo.gitDir) }
        let w = WatchService(roots: roots, debounce: 0.8, ignorePath: Self.watchFilter(gitDir: repo.gitDir.standardizedFileURL.path))
        w.start { [weak self] _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.scheduleRefresh() } }
        }
        watch = w
    }

    /// Events that can't change `git status`: git internals other than HEAD / index / refs / operation
    /// markers (objects, logs, lock files written by git itself), dependency folders and Finder metadata.
    /// Without this, builds, `git fetch` or git's own writes keep re-running status (CPU spikes on big repos).
    nonisolated static func watchFilter(gitDir: String) -> @Sendable (String) -> Bool {
        let prefix = gitDir.hasSuffix("/") ? gitDir : gitDir + "/"
        let relevant: Set<String> = ["HEAD", "index", "packed-refs", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD",
                                     "BISECT_LOG", "rebase-merge", "rebase-apply", "refs"]
        return { path in
            if path.hasSuffix("/.DS_Store") || path.contains("/node_modules/") || path.hasSuffix("/node_modules") { return true }
            if path.hasPrefix(prefix) {
                if path.hasSuffix(".lock") { return true }
                let first = path.dropFirst(prefix.count).split(separator: "/", maxSplits: 1).first.map(String.init) ?? ""
                return !relevant.contains(first)
            }
            return false
        }
    }

    // MARK: Refresh

    /// Debounced refresh (500 ms); at most one git process at a time, later requests fold into one more run.
    func scheduleRefresh(delay: Double = 0.5) {
        guard isRepo else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(for: .seconds(delay)) }
            guard !Task.isCancelled else { return }
            await self?.refreshNow()
        }
    }

    func refreshNow() async {
        guard let git = gitURL, let repo else { return }
        if running { again = true; return }
        running = true
        defer { running = false }
        repeat {
            again = false
            do {
                let snap = try await GitService.snapshot(git: git, repo: repo)
                if snap != snapshot { snapshot = snap; apply(snap.changes) }
                error = nil
                revision += 1
            } catch {
                self.error = error.localizedDescription
            }
        } while again
    }

    private func apply(_ list: [GitChange]) {
        guard let repo else { changes = []; fileStatus = [:]; dirtyFolders = []; return }
        var out: [ProjectChange] = []
        var status: [String: GitChangeKind] = [:]
        var folders = Set<String>()
        for c in list {
            guard let rel = repo.projectRel(c.path) else { continue }
            out.append(ProjectChange(change: c, rel: rel))
            if c.kind != .deleted { status[rel] = c.kind }
            for a in ProjectItem.ancestors(of: rel) { folders.insert(a) }
        }
        changes = out
        fileStatus = status
        dirtyFolders = folders
    }

    func change(_ rel: String?) -> ProjectChange? {
        guard let rel else { return nil }
        return changes.first { $0.rel == rel }
    }

    // MARK: Diff input

    /// HEAD text and working-tree text of a change (nil text = absent on that side). Binary → `.binary`.
    enum DiffInput { case text(old: String, new: String), binary(old: Data?, new: Data?), submodule }

    func diffInput(for c: ProjectChange) async throws -> DiffInput {
        guard let git = gitURL, let repo else { throw GitError(L("Repository unavailable", zh: "仓库不可用")) }
        if c.change.isSubmodule { return .submodule }
        let headPath = c.change.origPath ?? c.change.path
        let old: Data? = (c.kind == .added || c.kind == .untracked) ? nil
            : try await GitService.headContent(git: git, repo: repo, path: headPath)
        let url = repo.root.appendingPathComponent(c.change.path)
        let new: Data? = c.kind == .deleted ? nil : await Task.detached { try? Data(contentsOf: url) }.value
        func decode(_ d: Data?) -> String?? {
            guard let d else { return .some(nil) }
            guard let t = try? TextCodec.decode(d) else { return nil }
            return .some(t.text)
        }
        guard let o = decode(old), let n = decode(new) else { return .binary(old: old, new: new) }
        return .text(old: o ?? "", new: n ?? "")
    }

    func diff(old: String, new: String) async throws -> GitFileDiff {
        guard let git = gitURL else { throw GitError(L("Git not found", zh: "未找到 git")) }
        return try await GitService.diff(git: git, old: old, new: new)
    }

    // MARK: Branches

    func loadBranches() async {
        guard let git = gitURL, let repo else { return }
        let list = (try? await GitService.branches(git: git, repo: repo)) ?? branches
        if list != branches {
            branches = list
            branchRows = await Task.detached(priority: .userInitiated) { list.map(BranchRowData.init) }.value
        }
        let fetched = GitService.lastFetch(repo: repo)
        if fetched != lastFetch { lastFetch = fetched }
    }

    /// Entry point from the branch list (spec §4.2).
    func requestSwitch(to branch: GitBranch, workspace: Workspace) {
        guard let git = gitURL, let repo, !switching, !branch.isCurrent else { return }
        if let op = snapshot?.operation {
            Dialogs.inform(L("Can’t Switch Branch", zh: "无法切换分支"), info: L("The repository is \(op.replacingOccurrences(of: "中", with: "")). Finish or abort the current operation in Terminal first.", zh: "仓库正在\(op)。请先在终端完成或中止当前操作。"))
            return
        }
        // Unfinished King edits in this repository come first.
        if let s = workspace.active, s.isManualEditing, s.url.path.hasPrefix(repo.root.path + "/") {
            Dialogs.inform(L("Finish Editing First", zh: "请先完成编辑"), info: L("“\(s.displayName)” is being edited. Finish or cancel editing before switching Branch.", zh: "“\(s.displayName)”正在编辑中。完成或取消编辑后再切换分支。"))
            return
        }
        Task {
            let dirty = (try? await GitService.dirtyPaths(git: git, repo: repo)) ?? []
            if dirty.isEmpty {
                await performSwitch(to: branch, stash: false, carried: 0, workspace: workspace)
            } else {
                pendingSwitch = PendingSwitch(branch: branch, dirty: Array(dirty.prefix(3)), dirtyCount: dirty.count)
            }
        }
    }

    func performSwitch(to branch: GitBranch, stash: Bool, carried: Int, workspace: Workspace) async {
        guard let git = gitURL, let repo else { return }
        pendingSwitch = nil
        switching = true
        defer { switching = false }
        let target = branch.isRemote ? branch.localName : branch.name
        KingLog.info("git", "switch branch → \(target) stash=\(stash) carried=\(carried)")
        do {
            if stash {
                try await GitService.stash(git: git, repo: repo, message: L("King: Auto-stash before switching to \(target)", zh: "King: 切换到 \(target) 前自动储藏"))
            }
            try await GitService.switchBranch(git: git, repo: repo, to: branch)
        } catch {
            KingLog.warn("git", "switch to \(target) failed: \(error.localizedDescription)")
            Dialogs.inform(L("Couldn’t switch to \(target)", zh: "无法切换到 \(target)"), info: error.localizedDescription)
            await refreshNow()
            return
        }
        await refreshNow()
        await loadBranches()
        guard let model else { return }
        model.load(force: true)
        workspace.checkDiskChanges()
        var text = L("Switched to \(target)", zh: "已切换到 \(target)")
        if stash { text += L(" · Changes stashed", zh: " · 变更已储藏") } else if carried > 0 { text += L(" · Carrying \(carried) changes", zh: " · 带着 \(carried) 个变更") }
        // The selected file may not exist on the new branch: fall back to the nearest folder that does.
        if case .project(_, let sel?) = workspace.location, !FileManager.default.fileExists(atPath: sel.path) {
            var up = sel.deletingLastPathComponent()
            while let root = model.root, up.path.count > root.path.count, !FileManager.default.fileExists(atPath: up.path) {
                up = up.deletingLastPathComponent()
            }
            workspace.selectInProject(model.rel(for: up) == "" ? nil : up)
            text += L(" · \(sel.lastPathComponent) does not exist on \(target)", zh: " · \(sel.lastPathComponent) 在 \(target) 中不存在")
        }
        model.showToast(text)
    }
}

extension Dialogs {
    static func inform(_ message: String, info: String) {
        let a = NSAlert()
        a.messageText = message
        a.informativeText = info
        a.addButton(withTitle: L("OK", zh: "好"))
        a.runModal()
    }
}
