import Foundation
import FileOneCore

/// A git repository a project lives in. The project root may be the repository root or a folder inside it.
public struct GitRepo: Sendable, Equatable {
    /// Working tree root (`git rev-parse --show-toplevel`).
    public var root: URL
    /// The `.git` directory (worktrees: the per-worktree git dir).
    public var gitDir: URL
    /// Project root relative to `root` ("" when they are the same).
    public var prefix: String

    /// Repository-relative path → project-relative path (nil when outside the project).
    public func projectRel(_ repoPath: String) -> String? {
        guard !prefix.isEmpty else { return repoPath }
        guard repoPath.hasPrefix(prefix + "/") else { return nil }
        return String(repoPath.dropFirst(prefix.count + 1))
    }

    public func repoPath(_ projectRel: String) -> String { prefix.isEmpty ? projectRel : prefix + "/" + projectRel }
}

/// Everything the outline needs in one refresh.
public struct GitSnapshot: Sendable, Equatable {
    public var branch: GitBranchStatus
    /// Changes under the project root, repository paths, sorted.
    public var changes: [GitChange]
    /// 合并中 / 变基中 …, nil when idle.
    public var operation: String?
    public var truncated: Int
}

public struct GitError: Error, LocalizedError, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// Runs git (spec/v7/12-git.md §1, §6). All calls are blocking-on-a-background-thread and time out after 10 s.
public enum GitService {
    public static let timeout: TimeInterval = 10
    public static let changeLimit = 2000

    // MARK: Locating git

    /// Explicit path from settings, else Homebrew, else `/usr/bin/git` only when the command line tools
    /// (or Xcode) are installed — the `/usr/bin/git` shim otherwise pops the system install dialog.
    public static func locateGit(preferred: String? = nil) -> URL? {
        let fm = FileManager.default
        if let p = preferred?.trimmingCharacters(in: .whitespaces), !p.isEmpty {
            return fm.isExecutableFile(atPath: p) ? URL(fileURLWithPath: p) : nil
        }
        for p in ["/opt/homebrew/bin/git", "/usr/local/bin/git"] where fm.isExecutableFile(atPath: p) {
            return URL(fileURLWithPath: p)
        }
        guard developerToolsInstalled() else { return nil }
        return URL(fileURLWithPath: "/usr/bin/git")
    }

    private static func developerToolsInstalled() -> Bool {
        guard let r = try? runSync(URL(fileURLWithPath: "/usr/bin/xcode-select"), ["-p"], cwd: nil, timeout: 3) else { return false }
        let path = String(decoding: r.stdout, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return r.status == 0 && !path.isEmpty && FileManager.default.fileExists(atPath: path)
    }

    // MARK: Process

    public struct Output: Sendable {
        public var status: Int32
        public var stdout: Data
        public var stderr: String
    }

    static func runSync(_ exe: URL, _ args: [String], cwd: URL?, timeout: TimeInterval = GitService.timeout) throws -> Output {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        if let cwd { p.currentDirectoryURL = cwd }
        var env = ProcessInfo.processInfo.environment
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["LC_ALL"] = "C"
        env["GIT_PAGER"] = "cat"
        p.environment = env
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        p.standardInput = FileHandle.nullDevice
        let started = Date()
        let command = (exe.lastPathComponent + " " + args.filter { $0 != "-c" && !$0.hasPrefix("core.quotepath") && !$0.hasPrefix("color.ui") }.prefix(6).joined(separator: " "))
        do { try p.run() } catch {
            KingLog.error("process", "\(command): failed to launch: \(error.localizedDescription)")
            throw error
        }
        // Drain both pipes concurrently so a full buffer never blocks the child.
        var stdoutData = Data(), stderrData = Data()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async { stdoutData = out.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        group.enter()
        DispatchQueue.global().async { stderrData = err.fileHandleForReading.readDataToEndOfFile(); group.leave() }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        p.waitUntilExit()
        timer.cancel()
        group.wait()
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        if p.terminationReason == .uncaughtSignal {
            KingLog.warn("process", "\(command) timed out after \(ms)ms in \(cwd?.path ?? "-")")
            throw GitError(L("Timed out reading Git status", zh: "Git 状态读取超时"))
        }
        KingLog.info("process", "\(command) → \(p.terminationStatus) (\(ms)ms, \(stdoutData.count)B)")
        return Output(status: p.terminationStatus, stdout: stdoutData, stderr: String(decoding: stderrData, as: UTF8.self))
    }

    /// Runs `git <args>` off the caller's thread.
    public static func run(_ git: URL, _ args: [String], cwd: URL, timeout: TimeInterval = GitService.timeout) async throws -> Output {
        let base = ["-c", "core.quotepath=off", "-c", "color.ui=false"]
        return try await Task.detached(priority: .userInitiated) {
            try runSync(git, base + args, cwd: cwd, timeout: timeout)
        }.value
    }

    /// Like `run` but throws git's message on a non-zero exit.
    @discardableResult
    static func check(_ git: URL, _ args: [String], cwd: URL) async throws -> Data {
        let r = try await run(git, args, cwd: cwd)
        guard r.status == 0 else {
            let msg = r.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            throw GitError(msg.isEmpty ? L("git \(args.first ?? "") failed (exit code \(r.status))", zh: "git \(args.first ?? "") 失败（退出码 \(r.status)）") : msg)
        }
        return r.stdout
    }

    // MARK: Queries

    /// The repository containing `projectRoot`, or nil when it isn't inside a work tree.
    public static func repo(git: URL, projectRoot: URL) async -> GitRepo? {
        guard let r = try? await run(git, ["rev-parse", "--show-toplevel", "--absolute-git-dir"], cwd: projectRoot),
              r.status == 0 else { return nil }
        let lines = String(decoding: r.stdout, as: UTF8.self).split(separator: "\n").map(String.init)
        guard lines.count >= 2 else { return nil }
        let top = URL(fileURLWithPath: lines[0], isDirectory: true).resolvingSymlinksInPath().standardizedFileURL
        let proj = projectRoot.resolvingSymlinksInPath().standardizedFileURL
        var prefix = ""
        if proj.path != top.path {
            guard proj.path.hasPrefix(top.path + "/") else { return nil }
            prefix = String(proj.path.dropFirst(top.path.count + 1))
        }
        return GitRepo(root: top, gitDir: URL(fileURLWithPath: lines[1], isDirectory: true), prefix: prefix)
    }

    public static func snapshot(git: URL, repo: GitRepo) async throws -> GitSnapshot {
        let spec = repo.prefix.isEmpty ? [] : ["--", repo.prefix]
        let statusData = try await check(git, ["-c", "status.relativePaths=false", "status", "--porcelain=v2", "-z",
                                               "--branch", "-uall", "--find-renames"] + spec, cwd: repo.root)
        var result = GitParsing.status(statusData)
        if result.branch.hasCommits {
            let numstat = try await check(git, ["diff", "HEAD", "--numstat", "-z", "-M", "--no-ext-diff"] + spec, cwd: repo.root)
            let counts = GitParsing.numstat(numstat)
            for i in result.changes.indices {
                guard let c = counts[result.changes[i].path] else { continue }
                result.changes[i].added = c.added
                result.changes[i].deleted = c.deleted
                result.changes[i].isBinary = c.added == nil && c.deleted == nil
            }
        }
        var changes = result.changes.filter { repo.projectRel($0.path) != nil }
        changes.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        let truncated = max(0, changes.count - changeLimit)
        if truncated > 0 { changes = Array(changes.prefix(changeLimit)) }
        // Untracked files aren't in `git diff HEAD`: count their lines here (only for the listed ones).
        for i in changes.indices where changes[i].kind == .untracked && changes[i].added == nil {
            let url = repo.root.appendingPathComponent(changes[i].path)
            if let n = lineCount(url) { changes[i].added = n; changes[i].deleted = 0 } else { changes[i].isBinary = true }
        }
        let markers = ["rebase-merge", "rebase-apply", "MERGE_HEAD", "CHERRY_PICK_HEAD", "REVERT_HEAD", "BISECT_LOG"]
        let present = Set(markers.filter { FileManager.default.fileExists(atPath: repo.gitDir.appendingPathComponent($0).path) })
        return GitSnapshot(branch: result.branch, changes: changes, operation: GitParsing.operation(existing: present),
                           truncated: truncated)
    }

    /// Line count of a small text file (nil for binary or > 2 MB).
    static func lineCount(_ url: URL) -> Int? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count <= 2 * 1024 * 1024,
              !data.prefix(8192).contains(0) else { return nil }
        if data.isEmpty { return 0 }
        var n = data.reduce(0) { $1 == 10 ? $0 + 1 : $0 }
        if data.last != 10 { n += 1 }
        return n
    }

    public static func branches(git: URL, repo: GitRepo) async throws -> [GitBranch] {
        let data = try await check(git, ["for-each-ref", "--format=" + GitParsing.refFormat, "refs/heads", "refs/remotes"],
                                   cwd: repo.root)
        return GitParsing.branches(data)
    }

    /// Time of the last `git fetch` (FETCH_HEAD), if any.
    public static func lastFetch(repo: GitRepo) -> Date? {
        let common = repo.gitDir.path.contains("/worktrees/") ? repo.gitDir.deletingLastPathComponent().deletingLastPathComponent() : repo.gitDir
        let attrs = try? FileManager.default.attributesOfItem(atPath: common.appendingPathComponent("FETCH_HEAD").path)
        return attrs?[.modificationDate] as? Date
    }

    /// Uncommitted changes in the whole repository (not just the project folder), for the switch dialog.
    public static func dirtyPaths(git: URL, repo: GitRepo) async throws -> [(kind: GitChangeKind, path: String)] {
        let data = try await check(git, ["-c", "status.relativePaths=false", "status", "--porcelain=v2", "-z", "-uall"],
                                   cwd: repo.root)
        return GitParsing.status(data).changes.map { ($0.kind, $0.path) }
    }

    // MARK: Commands

    /// `git switch <name>`; a remote branch gets a local tracking branch (`git switch --track origin/x`).
    public static func switchBranch(git: URL, repo: GitRepo, to branch: GitBranch) async throws {
        let args = branch.isRemote ? ["switch", "--track", branch.name] : ["switch", branch.name]
        try await check(git, args, cwd: repo.root)
    }

    /// `git stash push -u -m <message>` (whole repository, untracked included).
    public static func stash(git: URL, repo: GitRepo, message: String) async throws {
        try await check(git, ["stash", "push", "-u", "-m", message], cwd: repo.root)
    }

    // MARK: File diff

    /// Bytes of `path` at HEAD (nil when it doesn't exist there).
    public static func headContent(git: URL, repo: GitRepo, path: String) async throws -> Data? {
        let r = try await run(git, ["show", "--no-textconv", "HEAD:" + path], cwd: repo.root)
        return r.status == 0 ? r.stdout : nil
    }

    /// Whole-file diff of two texts (`git diff --no-index -U<all>`). Line endings are normalized first.
    public static func diff(git: URL, old: String, new: String) async throws -> GitFileDiff {
        let a = normalize(old), b = normalize(new)
        if a == b { return GitFileDiff(lines: lines(b), kinds: Array(repeating: .context, count: lines(b).count)) }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("king-diff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let fa = dir.appendingPathComponent("a"), fb = dir.appendingPathComponent("b")
        try Data(a.utf8).write(to: fa)
        try Data(b.utf8).write(to: fb)
        let context = max(lines(a).count, lines(b).count) + 1
        let r = try await run(git, ["diff", "--no-index", "--no-ext-diff", "--no-textconv", "--text", "-U\(context)", "a", "b"],
                              cwd: dir)
        guard r.status == 0 || r.status == 1 else { throw GitError(r.stderr.isEmpty ? L("git diff failed", zh: "git diff 失败") : r.stderr) }
        return GitParsing.unifiedDiff(String(decoding: r.stdout, as: UTF8.self))
    }

    static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    static func lines(_ s: String) -> [String] {
        guard !s.isEmpty else { return [] }
        var l = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if l.last == "" { l.removeLast() }
        return l
    }
}
