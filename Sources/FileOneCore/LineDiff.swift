import Foundation

/// Whole-file line diff without git (spec/v7/13-ai.md §4.2): Myers' O((N+M)·D) algorithm on the part that
/// differs after trimming the common prefix and suffix. Output matches `GitService.diff`: every line of
/// both texts, deletions before additions inside a changed block.
public enum LineDiff {
    /// Above this many differing lines the middle is shown as one replaced block (keeps memory bounded).
    public static let maxEditDistance = 4000

    public static func diff(old: String, new: String) -> GitFileDiff {
        let a = lines(normalize(old)), b = lines(normalize(new))
        var prefix = 0
        while prefix < a.count, prefix < b.count, a[prefix] == b[prefix] { prefix += 1 }
        var suffix = 0
        while suffix < a.count - prefix, suffix < b.count - prefix,
              a[a.count - 1 - suffix] == b[b.count - 1 - suffix] { suffix += 1 }

        var out = GitFileDiff()
        func emit(_ line: String, _ kind: GitLineKind) { out.lines.append(line); out.kinds.append(kind) }

        a[0..<prefix].forEach { emit($0, .context) }
        let midA = Array(a[prefix..<(a.count - suffix)]), midB = Array(b[prefix..<(b.count - suffix)])
        for op in middle(midA, midB) {
            switch op {
            case .keep(let l): emit(l, .context)
            case .delete(let l): emit(l, .deleted)
            case .insert(let l): emit(l, .added)
            }
        }
        a[(a.count - suffix)...].forEach { emit($0, .context) }
        return out
    }

    enum Op: Equatable { case keep(String), delete(String), insert(String) }

    static func middle(_ a: [String], _ b: [String]) -> [Op] {
        if a.isEmpty { return b.map(Op.insert) }
        if b.isEmpty { return a.map(Op.delete) }
        guard let ops = myers(a, b) else { return a.map(Op.delete) + b.map(Op.insert) }
        return groupChanges(ops)
    }

    /// Myers forward search with a stored trace; nil when the edit distance exceeds `maxEditDistance`.
    static func myers(_ a: [String], _ b: [String]) -> [Op]? {
        // Compare integer ids instead of strings in the hot loop.
        var ids: [String: Int] = [:]
        let x = a.map { s -> Int in if let i = ids[s] { return i }; let i = ids.count; ids[s] = i; return i }
        let y = b.map { s -> Int in if let i = ids[s] { return i }; let i = ids.count; ids[s] = i; return i }
        let n = x.count, m = y.count, maxD = min(n + m, maxEditDistance)
        let offset = maxD + 1
        var v = [Int](repeating: 0, count: 2 * maxD + 3)
        var trace: [[Int]] = []
        var found = false
        outer: for d in 0...maxD {
            trace.append(v)
            var k = -d
            while k <= d {
                var px: Int
                if k == -d || (k != d && v[offset + k - 1] < v[offset + k + 1]) {
                    px = v[offset + k + 1]          // down: insertion
                } else {
                    px = v[offset + k - 1] + 1      // right: deletion
                }
                var py = px - k
                while px < n, py < m, x[px] == y[py] { px += 1; py += 1 }
                v[offset + k] = px
                if px >= n && py >= m { found = true; break outer }
                k += 2
            }
        }
        guard found else { return nil }
        // Backtrack.
        var ops: [Op] = []
        var px = n, py = m
        for d in stride(from: trace.count - 1, through: 0, by: -1) {
            let vd = trace[d]
            let k = px - py
            let prevK: Int
            if k == -d || (k != d && vd[offset + k - 1] < vd[offset + k + 1]) { prevK = k + 1 } else { prevK = k - 1 }
            let prevX = d == 0 ? 0 : vd[offset + prevK]
            let prevY = prevX - prevK
            while px > prevX, py > prevY { px -= 1; py -= 1; ops.append(.keep(a[px])) }
            if d > 0 {
                if px == prevX { py -= 1; ops.append(.insert(b[py])) } else { px -= 1; ops.append(.delete(a[px])) }
            }
        }
        while px > 0, py > 0 { px -= 1; py -= 1; ops.append(.keep(a[px])) }
        return ops.reversed()
    }

    /// Inside each run of changes, deletions first, then additions (like `git diff`).
    static func groupChanges(_ ops: [Op]) -> [Op] {
        var out: [Op] = [], dels: [Op] = [], ins: [Op] = []
        func flush() { out += dels; out += ins; dels = []; ins = [] }
        for op in ops {
            switch op {
            case .keep: flush(); out.append(op)
            case .delete: dels.append(op)
            case .insert: ins.append(op)
            }
        }
        flush()
        return out
    }

    static func normalize(_ s: String) -> String {
        s.replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n")
    }

    public static func lines(_ s: String) -> [String] {
        guard !s.isEmpty else { return [] }
        var l = s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        if l.last == "" { l.removeLast() }
        return l
    }
}
