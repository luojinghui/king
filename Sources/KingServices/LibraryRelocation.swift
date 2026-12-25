import Foundation
import FileOneCore

public enum RelocationError: Error, Equatable, LocalizedError {
    case sameLocation
    case sourceMissing
    /// Target is inside the library, or contains it.
    case nestedLocation
    case verificationFailed(String)

    public var errorDescription: String? {
        switch self {
        case .sameLocation: return L("Destination is the same as the current location", zh: "目标与当前位置相同")
        case .sourceMissing: return L("Couldn’t find the current Space", zh: "找不到当前空间")
        case .nestedLocation: return L("Can’t move a Space into its own subdirectory, or into a folder that contains it", zh: "不能把空间移动到它自己的子目录中，也不能移动到包含它的目录")
        case .verificationFailed(let p): return L("Verification failed: \(p)", zh: "校验失败：\(p)")
        }
    }
}

/// Progress of a library move: `原路径 → 新路径`.
public struct RelocationProgress: Sendable, Equatable {
    public var completed: Int
    public var total: Int
    public var currentPath: String
}

/// Moves the library to a new root (08-settings §4).
///
/// - Same volume, empty/nonexistent target: a single rename (instant).
/// - Otherwise item by item: same-volume renames, or copy + verify across volumes; the source is deleted only
///   after everything succeeded. Any failure rolls back, leaving the original library intact.
/// - Non-empty targets are merged: clashing names get numbered suffixes; `.king` data is merged (ids and trash
///   records are rewritten for renamed items; `meta.json` lands as a conflict copy that `MetadataStore` absorbs).
public struct LibraryRelocation: Sendable {
    public let source: URL
    public let target: URL

    /// Testing hooks.
    var forceCopy = false
    var failureHook: (@Sendable (String) throws -> Void)?

    public init(from source: URL, to target: URL) {
        self.source = source
        self.target = target
    }

    /// Whether the target folder exists and contains anything besides `.DS_Store`.
    public static func isNonEmptyDirectory(_ url: URL) -> Bool {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.contains { $0 != ".DS_Store" }
    }

    /// Performs the move and returns the new root.
    @discardableResult
    public func run(progress: (@Sendable (RelocationProgress) -> Void)? = nil) async throws -> URL {
        let fm = FileManager.default
        guard FileIO.isDirectory(source) else { throw RelocationError.sourceMissing }
        let s = FileIO.comparablePath(source), t = FileIO.comparablePath(target)
        if s == t { throw RelocationError.sameLocation }
        if t.hasPrefix(s + "/") || s.hasPrefix(t + "/") { throw RelocationError.nestedLocation }

        let sameVolume = !forceCopy && Self.sameVolume(source, target)
        if sameVolume && !Self.isNonEmptyDirectory(target) {
            try failureHook?("")
            if FileIO.exists(target) { try fm.removeItem(at: target) }
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: target)
            progress?(RelocationProgress(completed: 1, total: 1, currentPath: target.path))
            return target
        }
        return try await transferItems(sameVolume: sameVolume, progress: progress)
    }

    private func transferItems(sameVolume: Bool, progress: (@Sendable (RelocationProgress) -> Void)?) async throws -> URL {
        let fm = FileManager.default
        let total = FileIO.regularFiles(under: source).filter { $0.lastPathComponent != ".DS_Store" }.count
        var done = 0
        var createdDirs: [URL] = []
        var copied: [URL] = []
        var moved: [(from: URL, to: URL)] = []
        var renames: [String: String] = [:]   // old relative path → new relative path
        let king = source.appendingPathComponent(KingLayout.privateFolder)
        let sourceHas = (ids: FileIO.exists(king.appendingPathComponent(KingLayout.idsFile)),
                         trash: FileIO.exists(king.appendingPathComponent(KingLayout.trashFile)))

        func rollback() {
            for m in moved.reversed() {
                try? fm.createDirectory(at: m.from.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? fm.moveItem(at: m.to, to: m.from)
            }
            for c in copied.reversed() { try? fm.removeItem(at: c) }
            for d in createdDirs.reversed() { try? fm.removeItem(at: d) }
        }

        func ensureDir(_ url: URL) throws {
            if !FileIO.exists(url) {
                try fm.createDirectory(at: url, withIntermediateDirectories: false)
                createdDirs.append(url)
            }
        }

        func walk(_ src: URL, _ dst: URL, rel: String) async throws {
            let names = try fm.contentsOfDirectory(atPath: src.path).sorted()
            for name in names where name != ".DS_Store" {
                try Task.checkCancellation()
                let s = src.appendingPathComponent(name)
                let childRel = rel.isEmpty ? name : rel + "/" + name
                var d = dst.appendingPathComponent(name)
                if FileIO.isDirectory(s) {
                    if FileIO.exists(d) && !FileIO.isDirectory(d) {
                        d = FileIO.uniqueURL(for: name, in: dst, isFolder: true)
                        renames[childRel] = (rel.isEmpty ? "" : rel + "/") + d.lastPathComponent
                    }
                    try ensureDir(d)
                    try await walk(s, d, rel: (rel.isEmpty ? "" : rel + "/") + d.lastPathComponent)
                } else {
                    if FileIO.exists(d) {
                        d = FileIO.uniqueURL(for: name, in: dst)
                        renames[childRel] = (rel.isEmpty ? "" : rel + "/") + d.lastPathComponent
                    }
                    try failureHook?(childRel)
                    if sameVolume {
                        try fm.moveItem(at: s, to: d)
                        moved.append((s, d))
                    } else {
                        try fm.copyItem(at: s, to: d)
                        copied.append(d)
                        guard Self.verify(s, d) else { throw RelocationError.verificationFailed(childRel) }
                    }
                    done += 1
                    progress?(RelocationProgress(completed: done, total: total, currentPath: childRel))
                }
            }
        }

        do {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try ensureDir(target)
            try await walk(source, target, rel: "")
            if !renames.isEmpty { try mergePrivateData(renames: renames, sourceHasIDs: sourceHas.ids, sourceHasTrash: sourceHas.trash) }
        } catch {
            rollback()
            throw error
        }
        try? fm.removeItem(at: source)
        return target
    }

    /// Rewrites the source's ids/trash records for renamed items and merges them into the target's files when
    /// they clashed (landing as `ids 2.json` / `trash 2.json`).
    private func mergePrivateData(renames: [String: String], sourceHasIDs: Bool, sourceHasTrash: Bool) throws {
        let king = target.appendingPathComponent(KingLayout.privateFolder)
        func renamed(_ path: String) -> String {
            var best: (String, String)?
            for (old, new) in renames where path == old || path.hasPrefix(old + "/") {
                if best == nil || old.count > best!.0.count { best = (old, new) }
            }
            guard let (old, new) = best else { return path }
            return new + path.dropFirst(old.count)
        }

        struct Ids: Codable { var version: Int; var items: [String: IdentityRecord] }
        let idsMain = king.appendingPathComponent(KingLayout.idsFile)
        if let extraName = renames[KingLayout.privateFolder + "/" + KingLayout.idsFile] {
            let extra = target.appendingPathComponent(extraName)
            var merged = FileIO.readJSON(Ids.self, from: idsMain) ?? Ids(version: 1, items: [:])
            for (id, var r) in FileIO.readJSON(Ids.self, from: extra)?.items ?? [:] {
                r.path = renamed(r.path)
                merged.items[id] = r
            }
            try FileIO.writeJSON(merged, to: idsMain, pretty: false)
            try FileManager.default.removeItem(at: extra)
        } else if sourceHasIDs, var ids = FileIO.readJSON(Ids.self, from: idsMain) {
            for (k, r) in ids.items { ids.items[k]?.path = renamed(r.path) }
            try FileIO.writeJSON(ids, to: idsMain, pretty: false)
        }

        struct Trash: Codable { var version: Int; var items: [TrashEntry] }
        let trashMain = king.appendingPathComponent(KingLayout.trashFile)
        let trashPrefix = KingLayout.privateFolder + "/" + KingLayout.trashFolder + "/"
        func rewrite(_ e: TrashEntry) -> TrashEntry {
            var e = e
            let full = renamed(trashPrefix + e.storedPath)
            if full.hasPrefix(trashPrefix) { e.storedPath = String(full.dropFirst(trashPrefix.count)) }
            return e
        }
        if let extraName = renames[KingLayout.privateFolder + "/" + KingLayout.trashFile] {
            let extra = target.appendingPathComponent(extraName)
            var merged = FileIO.readJSON(Trash.self, from: trashMain) ?? Trash(version: 1, items: [])
            merged.items += (FileIO.readJSON(Trash.self, from: extra)?.items ?? []).map(rewrite)
            try FileIO.writeJSON(merged, to: trashMain)
            try FileManager.default.removeItem(at: extra)
        } else if sourceHasTrash, var trash = FileIO.readJSON(Trash.self, from: trashMain) {
            trash.items = trash.items.map(rewrite)
            try FileIO.writeJSON(trash, to: trashMain)
        }
    }

    static func verify(_ a: URL, _ b: URL) -> Bool {
        guard let fa = FileFingerprint.read(a), let fb = FileFingerprint.read(b) else { return false }
        return fa.size == fb.size && fa.headHash == fb.headHash
    }

    static func sameVolume(_ a: URL, _ b: URL) -> Bool {
        var probe = b
        while !FileIO.exists(probe), probe.path != "/" { probe = probe.deletingLastPathComponent() }
        let va = try? a.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        let vb = try? probe.resourceValues(forKeys: [.volumeIdentifierKey]).volumeIdentifier
        guard let va, let vb else { return false }
        return va.isEqual(vb)
    }
}
