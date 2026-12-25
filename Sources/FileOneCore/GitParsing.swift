import Foundation

// Pure parsers for the git plumbing King runs (spec/v7/12-git.md §6). No process code here, so it is unit-testable.

/// A file's state compared with `HEAD` (staged and unstaged changes combined).
public enum GitChangeKind: String, Sendable, Equatable {
    case modified = "M"
    case added = "A"
    case untracked = "U"
    case deleted = "D"
    case renamed = "R"
    case conflicted = "!"
}

public struct GitChange: Sendable, Equatable, Identifiable {
    /// Path relative to the repository root.
    public var path: String
    /// Previous path for renames.
    public var origPath: String?
    public var kind: GitChangeKind
    public var isSubmodule: Bool
    public var added: Int?
    public var deleted: Int?
    public var isBinary: Bool

    public var id: String { path }

    public init(path: String, origPath: String? = nil, kind: GitChangeKind, isSubmodule: Bool = false,
                added: Int? = nil, deleted: Int? = nil, isBinary: Bool = false) {
        self.path = path; self.origPath = origPath; self.kind = kind; self.isSubmodule = isSubmodule
        self.added = added; self.deleted = deleted; self.isBinary = isBinary
    }
}

/// `# branch.*` headers of `git status --porcelain=v2 --branch`.
public struct GitBranchStatus: Sendable, Equatable {
    /// Branch name; nil when HEAD is detached.
    public var head: String?
    /// Commit id; nil before the first commit.
    public var oid: String?
    public var upstream: String?
    public var ahead = 0
    public var behind = 0

    public init(head: String? = nil, oid: String? = nil, upstream: String? = nil, ahead: Int = 0, behind: Int = 0) {
        self.head = head; self.oid = oid; self.upstream = upstream; self.ahead = ahead; self.behind = behind
    }

    public var isDetached: Bool { head == nil && oid != nil }
    public var hasCommits: Bool { oid != nil }
    public var shortOID: String? { oid.map { String($0.prefix(7)) } }
}

public struct GitStatusResult: Sendable, Equatable {
    public var branch: GitBranchStatus
    public var changes: [GitChange]
}

public struct GitBranch: Sendable, Equatable, Identifiable {
    /// Short name: `main`, or `origin/main` for remotes.
    public var name: String
    public var isRemote: Bool
    public var isCurrent: Bool
    public var upstream: String?
    public var ahead: Int
    public var behind: Int
    public var date: Date?
    public var subject: String

    public var id: String { (isRemote ? "r:" : "l:") + name }

    /// Local name a remote branch would get (`origin/feature/x` → `feature/x`).
    public var localName: String {
        guard isRemote, let i = name.firstIndex(of: "/") else { return name }
        return String(name[name.index(after: i)...])
    }
}

/// One line of a whole-file diff.
public enum GitLineKind: Character, Sendable {
    case context = " "
    case added = "+"
    case deleted = "-"
}

public struct GitFileDiff: Sendable, Equatable {
    public var lines: [String]
    public var kinds: [GitLineKind]
    public var isBinary: Bool

    public init(lines: [String] = [], kinds: [GitLineKind] = [], isBinary: Bool = false) {
        self.lines = lines; self.kinds = kinds; self.isBinary = isBinary
    }

    public var addedCount: Int { kinds.filter { $0 == .added }.count }
    public var deletedCount: Int { kinds.filter { $0 == .deleted }.count }
    public var hasChanges: Bool { kinds.contains { $0 != .context } }
    /// One character per line (` `, `+`, `-`), as sent to the diff surface.
    public var kindString: String { String(kinds.map(\.rawValue)) }
}

public enum GitParsing {
    /// Splits NUL-separated output (`-z`), dropping the trailing empty field.
    public static func fields(_ data: Data) -> [String] {
        var out = data.split(separator: 0, omittingEmptySubsequences: false).map { String(decoding: $0, as: UTF8.self) }
        if out.last == "" { out.removeLast() }
        return out
    }

    /// `git status --porcelain=v2 -z --branch -uall`, with changes folded to "compared with HEAD".
    public static func status(_ data: Data) -> GitStatusResult {
        var branch = GitBranchStatus()
        var changes: [GitChange] = []
        let f = fields(data)
        var i = 0
        while i < f.count {
            let entry = f[i]
            i += 1
            if entry.hasPrefix("# ") {
                let parts = entry.dropFirst(2).split(separator: " ", maxSplits: 1).map(String.init)
                guard parts.count == 2 else { continue }
                switch parts[0] {
                case "branch.oid": branch.oid = parts[1] == "(initial)" ? nil : parts[1]
                case "branch.head": branch.head = parts[1] == "(detached)" ? nil : parts[1]
                case "branch.upstream": branch.upstream = parts[1]
                case "branch.ab":
                    for t in parts[1].split(separator: " ") {
                        if t.hasPrefix("+") { branch.ahead = Int(t.dropFirst()) ?? 0 }
                        if t.hasPrefix("-") { branch.behind = Int(t.dropFirst()) ?? 0 }
                    }
                default: break
                }
                continue
            }
            guard let type = entry.first else { continue }
            switch type {
            case "1", "2":
                // 1 XY sub mH mI mW hH hI path  |  2 XY sub mH mI mW hH hI Xscore path \0 origPath
                let n = type == "1" ? 8 : 9
                let parts = entry.split(separator: " ", maxSplits: n, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == n + 1 else { continue }
                let xy = Array(parts[1])
                let sub = parts[2].hasPrefix("S")
                var orig: String?
                if type == "2", i < f.count { orig = f[i]; i += 1 }
                guard xy.count == 2, let kind = headKind(x: xy[0], y: xy[1], renamed: type == "2") else { continue }
                changes.append(GitChange(path: parts[n], origPath: kind == .renamed ? orig : nil, kind: kind, isSubmodule: sub))
            case "u":
                let parts = entry.split(separator: " ", maxSplits: 10, omittingEmptySubsequences: false).map(String.init)
                guard parts.count == 11 else { continue }
                changes.append(GitChange(path: parts[10], kind: .conflicted))
            case "?":
                changes.append(GitChange(path: String(entry.dropFirst(2)), kind: .untracked))
            default:
                break
            }
        }
        return GitStatusResult(branch: branch, changes: changes)
    }

    /// XY (index vs HEAD, worktree vs index) → one state against HEAD; nil when the net effect is no change.
    static func headKind(x: Character, y: Character, renamed: Bool) -> GitChangeKind? {
        if x == "A" { return y == "D" ? nil : .added }
        if x == "D" || y == "D" { return .deleted }
        if renamed { return .renamed }
        return .modified
    }

    /// `git diff --numstat -z` → added / deleted per path (nil counts for binary files).
    public static func numstat(_ data: Data) -> [String: (added: Int?, deleted: Int?)] {
        var out: [String: (Int?, Int?)] = [:]
        let f = fields(data)
        var i = 0
        while i < f.count {
            let parts = f[i].split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            i += 1
            guard parts.count == 3 else { continue }
            var path = parts[2]
            if path.isEmpty, i + 1 < f.count {   // rename: "a\td\t\0old\0new"
                path = f[i + 1]
                i += 2
            }
            out[path] = (Int(parts[0]), Int(parts[1]))
        }
        return out
    }

    /// Fields joined by NUL, one ref per line:
    /// `%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)%00%(HEAD)%00%(contents:subject)`
    public static let refFormat = "%(refname)%00%(upstream:short)%00%(upstream:track,nobracket)%00%(committerdate:unix)%00%(HEAD)%00%(contents:subject)"

    /// `git for-each-ref --format=<refFormat> refs/heads refs/remotes`. Remote branches that already have a
    /// local branch of the same name, and `origin/HEAD`, are dropped. Order: current, then most recent first.
    public static func branches(_ data: Data) -> [GitBranch] {
        var local: [GitBranch] = []
        var remote: [GitBranch] = []
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let p = line.split(separator: "\0", omittingEmptySubsequences: false).map(String.init)
            guard p.count >= 6 else { continue }
            let ref = p[0]
            let (ahead, behind) = track(p[2])
            let date = Double(p[3]).map { Date(timeIntervalSince1970: $0) }
            if ref.hasPrefix("refs/heads/") {
                local.append(GitBranch(name: String(ref.dropFirst(11)), isRemote: false, isCurrent: p[4] == "*",
                                       upstream: p[1].isEmpty ? nil : p[1], ahead: ahead, behind: behind,
                                       date: date, subject: p[5]))
            } else if ref.hasPrefix("refs/remotes/") {
                let name = String(ref.dropFirst(13))
                if name.hasSuffix("/HEAD") { continue }
                remote.append(GitBranch(name: name, isRemote: true, isCurrent: false, upstream: nil, ahead: 0, behind: 0,
                                        date: date, subject: p[5]))
            }
        }
        let localNames = Set(local.map(\.name))
        remote.removeAll { localNames.contains($0.localName) }
        let byDate: (GitBranch, GitBranch) -> Bool = {
            if $0.isCurrent != $1.isCurrent { return $0.isCurrent }
            return ($0.date ?? .distantPast) > ($1.date ?? .distantPast)
        }
        return local.sorted(by: byDate) + remote.sorted(by: byDate)
    }

    /// "ahead 2, behind 1" → (2, 1).
    static func track(_ s: String) -> (Int, Int) {
        var a = 0, b = 0
        for part in s.split(separator: ",") {
            let t = part.trimmingCharacters(in: .whitespaces).split(separator: " ")
            guard t.count == 2, let n = Int(t[1]) else { continue }
            if t[0] == "ahead" { a = n } else if t[0] == "behind" { b = n }
        }
        return (a, b)
    }

    /// Whole-file unified diff (`-U<huge>`): every line of both versions in order. Empty output = identical.
    public static func unifiedDiff(_ text: String) -> GitFileDiff {
        var out = GitFileDiff()
        var inHunk = false
        for raw in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let line = raw.hasSuffix("\r") ? raw.dropLast() : raw
            if !inHunk {
                if line.hasPrefix("Binary files ") || line.hasPrefix("GIT binary patch") { out.isBinary = true; return out }
                if line.hasPrefix("@@") { inHunk = true }
                continue
            }
            if line.hasPrefix("@@") { continue }
            guard let c = line.first else { continue }   // trailing empty line
            switch c {
            case " ": out.kinds.append(.context)
            case "+": out.kinds.append(.added)
            case "-": out.kinds.append(.deleted)
            default: continue                           // "\ No newline at end of file"
            }
            out.lines.append(String(line.dropFirst()))
        }
        return out
    }

    /// In-progress operation from marker files in the git directory.
    public static func operation(existing names: Set<String>) -> String? {
        if names.contains("rebase-merge") || names.contains("rebase-apply") { return L("Rebasing", zh: "变基中") }
        if names.contains("MERGE_HEAD") { return L("Merging", zh: "合并中") }
        if names.contains("CHERRY_PICK_HEAD") { return L("Cherry-picking", zh: "拣选中") }
        if names.contains("REVERT_HEAD") { return L("Reverting", zh: "还原中") }
        if names.contains("BISECT_LOG") { return L("Bisecting", zh: "二分查找中") }
        return nil
    }
}
