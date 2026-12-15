import Foundation

/// Fingerprint used to find a library file again after it was renamed or moved outside King (09-data §2).
public struct FileFingerprint: Codable, Hashable, Sendable {
    /// Volume-local file identifier (stable across renames/moves on the same volume).
    public var resourceID: String?
    public var size: Int64
    /// Modification time, seconds since 1970.
    public var mtime: Double
    /// SHA-256 (hex) of the first 4 KB of content; nil for folders.
    public var headHash: String?

    public init(resourceID: String?, size: Int64, mtime: Double, headHash: String?) {
        self.resourceID = resourceID; self.size = size; self.mtime = mtime; self.headHash = headHash
    }

    /// Reads the fingerprint of an existing file or folder.
    public static func read(_ url: URL) -> FileFingerprint? {
        let keys: Set<URLResourceKey> = [.fileIdentifierKey, .fileSizeKey, .contentModificationDateKey, .isDirectoryKey]
        guard let v = try? url.resourceValues(forKeys: keys) else { return nil }
        let isDir = v.isDirectory ?? false
        var head: String?
        if !isDir, let h = try? FileHandle(forReadingFrom: url) {
            defer { try? h.close() }
            if let data = try? h.read(upToCount: 4096) { head = FileIO.sha256Hex(data) }
        }
        return FileFingerprint(resourceID: v.fileIdentifier.map { String($0) },
                               size: isDir ? 0 : Int64(v.fileSize ?? 0),
                               mtime: v.contentModificationDate?.timeIntervalSince1970 ?? 0,
                               headHash: head)
    }
}

/// One record of `ids.json`.
public struct IdentityRecord: Codable, Hashable, Sendable {
    /// Path relative to the library root.
    public var path: String
    public var fingerprint: FileFingerprint?
    /// Set when the file could not be found during the last reconcile.
    public var missing: Bool?
}

/// Result of `FileIdentityService.reconcile()`.
public struct ReconcileReport: Equatable, Sendable {
    /// Files found at a new path: id → (old relative path, new relative path).
    public var relocated: [UUID: Relocation] = [:]
    /// Ids whose files could not be found.
    public var missing: Set<UUID> = []

    public struct Relocation: Equatable, Sendable {
        public var from: String
        public var to: String
    }
}

/// Assigns a stable UUID to every library file and keeps `<library>/.king/ids.json` (09-data §2).
///
/// Thread-safe; mutations persist immediately (atomic write). The UUID is also written best-effort to the
/// `com.king.id` extended attribute as a hint for recovery.
public final class FileIdentityService: @unchecked Sendable {
    public static let xattrName = "com.king.id"

    public let root: URL
    private let state: Locked<[UUID: IdentityRecord]>
    private var fileURL: URL { root.appendingPathComponent(KingLayout.privateFolder).appendingPathComponent(KingLayout.idsFile) }

    private struct FileModel: Codable {
        var version: Int
        var items: [String: IdentityRecord]
    }

    public init(root: URL) {
        self.root = root
        let url = root.appendingPathComponent(KingLayout.privateFolder).appendingPathComponent(KingLayout.idsFile)
        var map: [UUID: IdentityRecord] = [:]
        if let model = FileIO.readJSON(FileModel.self, from: url) {
            for (k, v) in model.items { if let id = UUID(uuidString: k) { map[id] = v } }
        }
        state = Locked(map)
    }

    /// Snapshot of all records.
    public var records: [UUID: IdentityRecord] { state.current }

    // MARK: Lookup

    /// The id of the file at `url`, assigning (and persisting) a new one when needed. Nil for URLs outside the library.
    @discardableResult
    public func id(for url: URL) -> UUID? {
        ids(for: [url])[url]
    }

    /// Batch variant of `id(for:)`; writes ids.json at most once.
    @discardableResult
    public func ids(for urls: [URL]) -> [URL: UUID] {
        state.withLock { map in
            var byPath: [String: UUID] = [:]
            for (id, r) in map where r.missing != true { byPath[r.path] = id }
            var out: [URL: UUID] = [:]
            var changed = false
            for url in urls {
                guard let rel = FileIO.relativePath(of: url, to: root), !rel.isEmpty else { continue }
                if let id = byPath[rel] { out[url] = id; continue }
                // xattr hint: accept when the record is missing or unknown (e.g. ids.json lost), not when it is a copy.
                var id = UUID()
                if let hint = FileIO.readXattr(Self.xattrName, at: url).flatMap(UUID.init(uuidString:)) {
                    if let existing = map[hint] {
                        let stillThere = existing.missing != true
                            && FileIO.exists(root.appendingPathComponent(existing.path))
                        if !stillThere { id = hint }
                    } else {
                        id = hint
                    }
                }
                map[id] = IdentityRecord(path: rel, fingerprint: FileFingerprint.read(url), missing: nil)
                byPath[rel] = id
                FileIO.writeXattr(Self.xattrName, value: id.uuidString, at: url)
                out[url] = id
                changed = true
            }
            if changed { persist(map) }
            return out
        }
    }

    /// Existing id for `url` without assigning one.
    public func existingID(for url: URL) -> UUID? {
        guard let rel = FileIO.relativePath(of: url, to: root) else { return nil }
        return state.withLock { map in map.first { $0.value.path == rel && $0.value.missing != true }?.key }
    }

    /// Current URL of `id`, or nil when unknown or missing.
    public func resolve(_ id: UUID) -> URL? {
        guard let r = state.current[id], r.missing != true else { return nil }
        let url = root.appendingPathComponent(r.path)
        return FileIO.exists(url) ? url : nil
    }

    /// Relative path recorded for `id` (also for missing records).
    public func relativePath(for id: UUID) -> String? { state.current[id]?.path }

    public func isMissing(_ id: UUID) -> Bool { state.current[id]?.missing == true }

    // MARK: App-internal changes

    /// Registers `url` under a known id (restore from trash, copy that keeps identity, relocation).
    public func register(_ url: URL, as id: UUID) {
        guard let rel = FileIO.relativePath(of: url, to: root) else { return }
        state.withLock { map in
            for (other, r) in map where r.path == rel && other != id { map[other] = nil }
            map[id] = IdentityRecord(path: rel, fingerprint: FileFingerprint.read(url), missing: nil)
            FileIO.writeXattr(Self.xattrName, value: id.uuidString, at: url)
            persist(map)
        }
    }

    /// Updates the map after an in-app rename or move (descendants of folders included).
    public func didMove(from old: URL, to new: URL) {
        guard let oldRel = FileIO.relativePath(of: old, to: root),
              let newRel = FileIO.relativePath(of: new, to: root) else { return }
        state.withLock { map in
            var changed = false
            for (id, r) in map {
                if r.path == oldRel {
                    map[id]?.path = newRel
                    map[id]?.fingerprint = FileFingerprint.read(new)
                    changed = true
                } else if r.path.hasPrefix(oldRel + "/") {
                    map[id]?.path = newRel + r.path.dropFirst(oldRel.count)
                    changed = true
                }
            }
            if changed { persist(map) }
        }
    }

    /// Removes records for `url` and its descendants. Returns the removed ids keyed by path relative to `url`
    /// ("" for `url` itself) so they can be re-registered later (trash restore).
    @discardableResult
    public func forget(_ url: URL) -> [String: UUID] {
        guard let rel = FileIO.relativePath(of: url, to: root) else { return [:] }
        return state.withLock { map in
            var removed: [String: UUID] = [:]
            for (id, r) in map {
                if r.path == rel { removed[""] = id; map[id] = nil }
                else if rel.isEmpty || r.path.hasPrefix(rel + "/") {
                    removed[rel.isEmpty ? r.path : String(r.path.dropFirst(rel.count + 1))] = id
                    map[id] = nil
                }
            }
            if !removed.isEmpty { persist(map) }
            return removed
        }
    }

    /// Re-registers ids previously returned by `forget` at a new location.
    public func restore(_ ids: [String: UUID], at url: URL) {
        for (sub, id) in ids.sorted(by: { $0.key.count < $1.key.count }) {
            let target = sub.isEmpty ? url : url.appendingPathComponent(sub)
            if FileIO.exists(target) { register(target, as: id) }
        }
    }

    /// Updates the stored fingerprint after an in-app save.
    public func refreshFingerprint(_ url: URL) {
        guard let rel = FileIO.relativePath(of: url, to: root) else { return }
        state.withLock { map in
            guard let id = map.first(where: { $0.value.path == rel })?.key else { return }
            map[id]?.fingerprint = FileFingerprint.read(url)
            persist(map)
        }
    }

    /// Replaces the whole map (used by relocation merges). Internal.
    func replaceAll(_ records: [UUID: IdentityRecord]) {
        state.withLock { map in map = records; persist(map) }
    }

    // MARK: Reconcile

    /// Re-links records after external changes: paths that no longer exist are matched against unclaimed files,
    /// first by resource identifier, then by the `com.king.id` xattr, then by fingerprint (size + head hash).
    /// Unmatched records are marked missing (kept, so a later reconcile can still find them).
    @discardableResult
    public func reconcile() -> ReconcileReport {
        let scanned = scanLibrary()
        return state.withLock { map in
            let before = map
            var report = ReconcileReport()
            var claimed = Set<String>()
            var lost: [UUID] = []
            for (id, r) in map {
                if let fp = scanned[r.path] {
                    // Still in place; verify it is the same file when we can.
                    if let a = r.fingerprint?.resourceID, let b = fp.resourceID, a != b,
                       scanned.values.contains(where: { $0.resourceID == a }) {
                        lost.append(id)
                    } else {
                        claimed.insert(r.path)
                        if map[id]?.missing == true { map[id]?.missing = nil }
                        if r.fingerprint != fp { map[id]?.fingerprint = fp }   // edited externally
                    }
                } else {
                    lost.append(id)
                }
            }
            if lost.isEmpty {
                if map != before { persist(map) }
                return report
            }
            var byResource: [String: String] = [:]
            for (path, fp) in scanned where !claimed.contains(path) {
                if let rid = fp.resourceID { byResource[rid] = path }
            }
            func relink(_ id: UUID, to path: String) {
                let old = map[id]!.path
                map[id] = IdentityRecord(path: path, fingerprint: scanned[path], missing: nil)
                claimed.insert(path)
                if old != path { report.relocated[id] = .init(from: old, to: path) }
            }
            var remaining: [UUID] = []
            for id in lost {
                if let rid = map[id]?.fingerprint?.resourceID, let path = byResource[rid], !claimed.contains(path) {
                    relink(id, to: path)
                } else {
                    remaining.append(id)
                }
            }
            if !remaining.isEmpty {
                // xattr hints on unclaimed paths.
                var hints: [UUID: String] = [:]
                for path in scanned.keys where !claimed.contains(path) {
                    if let s = FileIO.readXattr(Self.xattrName, at: root.appendingPathComponent(path)),
                       let hid = UUID(uuidString: s) { hints[hid] = path }
                }
                var next: [UUID] = []
                for id in remaining {
                    if let path = hints[id], !claimed.contains(path) { relink(id, to: path) } else { next.append(id) }
                }
                remaining = next
            }
            for id in remaining {
                guard let fp = map[id]?.fingerprint, let head = fp.headHash else {
                    map[id]?.missing = true; report.missing.insert(id); continue
                }
                let candidates = scanned.filter { !claimed.contains($0.key) && $0.value.headHash == head && $0.value.size == fp.size }
                let best = candidates.min { a, b in abs(a.value.mtime - fp.mtime) < abs(b.value.mtime - fp.mtime) }
                if let best { relink(id, to: best.key) } else { map[id]?.missing = true; report.missing.insert(id) }
            }
            // Only write on change: ids.json lives inside the watched library, so unconditional writes would loop.
            if map != before { persist(map) }
            return report
        }
    }

    /// Fingerprints of every item in the library (excluding `.king`), keyed by relative path.
    private func scanLibrary() -> [String: FileFingerprint] {
        var out: [String: FileFingerprint] = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.fileIdentifierKey], options: []) else { return out }
        for case let url as URL in e {
            if url.lastPathComponent == KingLayout.privateFolder { e.skipDescendants(); continue }
            if url.lastPathComponent == ".DS_Store" { continue }
            guard let rel = FileIO.relativePath(of: url, to: root), let fp = FileFingerprint.read(url) else { continue }
            out[rel] = fp
        }
        return out
    }

    // MARK: Persistence

    private func persist(_ map: [UUID: IdentityRecord]) {
        var items: [String: IdentityRecord] = [:]
        for (k, v) in map { items[k.uuidString] = v }
        try? FileIO.writeJSON(FileModel(version: 1, items: items), to: fileURL, pretty: false)
    }
}
