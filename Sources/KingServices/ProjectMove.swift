import Foundation

/// Moves files and folders inside a project (outline drag, spec 03 §2.2). Paths are relative to the project root
/// ("" = the root). Nothing is ever overwritten or renamed: a taken name stops the whole move.
public enum ProjectMove {
    public struct Step: Equatable, Sendable {
        public var from: String
        public var to: String
        public init(from: String, to: String) { self.from = from; self.to = to }
        public var reversed: Step { Step(from: to, to: from) }
    }

    /// Steps for dropping `rels` on `folder`. Items inside another dragged folder travel with it; items already in
    /// `folder` stay. Empty when nothing would move or `folder` lies inside a dragged folder.
    public static func steps(_ rels: [String], into folder: String) -> [Step] {
        let all = Set(rels).subtracting([""])
        if all.contains(where: { contains($0, folder) }) { return [] }
        return all.sorted()
            .filter { rel in !all.contains { $0 != rel && contains($0, rel) } && parent(of: rel) != folder }
            .map { Step(from: $0, to: folder.isEmpty ? name(of: $0) : folder + "/" + name(of: $0)) }
    }

    /// Runs `steps` below `root`, all or nothing: conflicts are found before the first move, and a failure
    /// part-way puts the finished ones back.
    public static func perform(_ steps: [Step], root: URL) throws {
        let fm = FileManager.default
        var taken = Set<String>()
        for s in steps {
            guard exists(root.appendingPathComponent(s.from)) else { throw FileOperationError.notFound(name(of: s.from)) }
            let folder = parent(of: s.to)
            guard folder.isEmpty || FileIO.isDirectory(root.appendingPathComponent(folder)) else {
                throw FileOperationError.notFound(name(of: folder))
            }
            if exists(root.appendingPathComponent(s.to)) || !taken.insert(s.to.lowercased()).inserted {
                throw FileOperationError.exists(name(of: s.to))
            }
        }
        var done: [Step] = []
        do {
            for s in steps {
                try fm.moveItem(at: root.appendingPathComponent(s.from), to: root.appendingPathComponent(s.to))
                done.append(s)
            }
        } catch {
            for s in done.reversed() {
                try? fm.moveItem(at: root.appendingPathComponent(s.to), to: root.appendingPathComponent(s.from))
            }
            throw error
        }
    }

    /// `rel` after `steps`: moved items and everything inside them get their new path.
    public static func relocated(_ rel: String, by steps: [Step]) -> String {
        guard let s = steps.first(where: { contains($0.from, rel) }) else { return rel }
        return s.to + rel.dropFirst(s.from.count)
    }

    /// Whether `rel` is `folder` or lies inside it.
    public static func contains(_ folder: String, _ rel: String) -> Bool {
        folder.isEmpty || rel == folder || rel.hasPrefix(folder + "/")
    }

    private static func parent(of rel: String) -> String {
        rel.lastIndex(of: "/").map { String(rel[..<$0]) } ?? ""
    }

    private static func name(of rel: String) -> String { (rel as NSString).lastPathComponent }

    /// Unlike `fileExists`, also true for a broken symbolic link.
    private static func exists(_ url: URL) -> Bool {
        (try? FileManager.default.attributesOfItem(atPath: url.path)) != nil
    }
}
