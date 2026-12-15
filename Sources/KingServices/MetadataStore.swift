import Foundation

/// Card cover: a preset artwork, another library image, or the document's first image (09-data §3).
public enum CoverRef: Codable, Hashable, Sendable {
    case art(String)
    case file(UUID)
    case firstImage

    public init?(rawValue: String) {
        if rawValue == "first-image" { self = .firstImage }
        else if rawValue.hasPrefix("art:") { self = .art(String(rawValue.dropFirst(4))) }
        else if rawValue.hasPrefix("file:"), let id = UUID(uuidString: String(rawValue.dropFirst(5))) { self = .file(id) }
        else { return nil }
    }

    public var rawValue: String {
        switch self {
        case .art(let p): return "art:\(p)"
        case .file(let id): return "file:\(id.uuidString)"
        case .firstImage: return "first-image"
        }
    }

    public init(from decoder: Decoder) throws {
        let s = try decoder.singleValueContainer().decode(String.self)
        guard let v = CoverRef(rawValue: s) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "bad cover \(s)"))
        }
        self = v
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(rawValue)
    }
}

/// Gallery sort order (02-library §2.5). Raw values are the compact codes stored in meta.json.
public enum SortMode: String, Codable, Sendable, CaseIterable {
    case modified = "m"
    case name = "n"
    case created = "c"
    case manual = "manual"
}

/// User metadata of one library item. All fields optional on disk; defaults are "unset".
public struct ItemMeta: Codable, Hashable, Sendable {
    public var pinned: Bool
    public var color: Accent?
    public var cover: CoverRef?
    public var tags: [String]
    public var emoji: String?
    public var desc: String?
    /// Folder sort mode (folders only).
    public var sort: SortMode?
    /// Folder option "pinned items first".
    public var pinnedFirst: Bool?
    /// Manual order of child ids (folders only).
    public var order: [UUID]?

    public init(pinned: Bool = false, color: Accent? = nil, cover: CoverRef? = nil, tags: [String] = [],
                emoji: String? = nil, desc: String? = nil, sort: SortMode? = nil, pinnedFirst: Bool? = nil,
                order: [UUID]? = nil) {
        self.pinned = pinned; self.color = color; self.cover = cover; self.tags = tags; self.emoji = emoji
        self.desc = desc; self.sort = sort; self.pinnedFirst = pinnedFirst; self.order = order
    }

    enum CodingKeys: String, CodingKey { case pinned, color, cover, tags, emoji, desc, sort, pinnedFirst, order }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        pinned = (try? c.decodeIfPresent(Bool.self, forKey: .pinned)) ?? false
        color = try? c.decodeIfPresent(Accent.self, forKey: .color)
        cover = try? c.decodeIfPresent(CoverRef.self, forKey: .cover)
        tags = (try? c.decodeIfPresent([String].self, forKey: .tags)) ?? []
        emoji = try? c.decodeIfPresent(String.self, forKey: .emoji)
        desc = try? c.decodeIfPresent(String.self, forKey: .desc)
        sort = try? c.decodeIfPresent(SortMode.self, forKey: .sort)
        pinnedFirst = try? c.decodeIfPresent(Bool.self, forKey: .pinnedFirst)
        order = try? c.decodeIfPresent([UUID].self, forKey: .order)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        if pinned { try c.encode(true, forKey: .pinned) }
        try c.encodeIfPresent(color, forKey: .color)
        try c.encodeIfPresent(cover, forKey: .cover)
        if !tags.isEmpty { try c.encode(tags, forKey: .tags) }
        try c.encodeIfPresent(emoji, forKey: .emoji)
        try c.encodeIfPresent(desc, forKey: .desc)
        try c.encodeIfPresent(sort, forKey: .sort)
        try c.encodeIfPresent(pinnedFirst, forKey: .pinnedFirst)
        try c.encodeIfPresent(order, forKey: .order)
    }

    public var isEmpty: Bool { self == ItemMeta() }

    /// Field values as JSON (absent fields are `.null`).
    var fields: [String: JSONValue] {
        var out: [String: JSONValue] = [:]
        let present = (try? JSONValue.from(self).objectValue) ?? [:]
        for key in CodingKeys.allNames { out[key] = present[key] ?? .null }
        return out
    }

    init(fields: [String: JSONValue]) {
        let o = fields.filter { $0.value != .null }
        self = (try? JSONValue.object(o).decode(ItemMeta.self)) ?? ItemMeta()
    }
}

extension ItemMeta.CodingKeys {
    static let allNames = ["pinned", "color", "cover", "tags", "emoji", "desc", "sort", "pinnedFirst", "order"]
}

/// Library metadata in `<library>/.king/meta.json`, keyed by file UUID (09-data §3).
///
/// Every field carries a write timestamp (stored under `"_t"`), so concurrent writers — another device via a
/// sync service, or a sync conflict copy such as `meta 2.json` — merge per field with last-writer-wins.
/// Writes go through a temp file + atomic replace.
public final class MetadataStore: @unchecked Sendable {
    public let root: URL
    private let state: Locked<[UUID: Record]>
    /// Clock used for field stamps (injectable for tests).
    var now: @Sendable () -> Date = { Date() }

    struct Record: Equatable {
        var fields: [String: JSONValue] = [:]
        var stamps: [String: Double] = [:]
    }

    public var folderURL: URL { root.appendingPathComponent(KingLayout.privateFolder, isDirectory: true) }
    public var fileURL: URL { folderURL.appendingPathComponent(KingLayout.metaFile) }

    public init(root: URL) {
        self.root = root
        state = Locked([:])
        reload()
    }

    // MARK: Read

    public func meta(for id: UUID) -> ItemMeta {
        guard let r = state.current[id] else { return ItemMeta() }
        return ItemMeta(fields: r.fields)
    }

    /// All ids with non-empty metadata.
    public var all: [UUID: ItemMeta] {
        var out: [UUID: ItemMeta] = [:]
        for (id, r) in state.current {
            let m = ItemMeta(fields: r.fields)
            if !m.isEmpty { out[id] = m }
        }
        return out
    }

    public var pinnedIDs: [UUID] { all.filter { $0.value.pinned }.map(\.key) }

    // MARK: Write

    /// Replaces the metadata of `id`; only changed fields get a new timestamp. Persists immediately.
    public func set(_ meta: ItemMeta, for id: UUID) {
        let t = now().timeIntervalSince1970
        state.withLock { map in
            var r = map[id] ?? Record()
            for (k, v) in meta.fields where (r.fields[k] ?? .null) != v {
                r.fields[k] = v
                r.stamps[k] = t
            }
            map[id] = r
        }
        save()
    }

    /// Read-modify-write convenience.
    public func update(_ id: UUID, _ body: (inout ItemMeta) -> Void) {
        var m = meta(for: id)
        body(&m)
        set(m, for: id)
    }

    /// Clears all metadata of `id` (field-level tombstones so merges don't resurrect it).
    public func remove(_ id: UUID) { set(ItemMeta(), for: id) }

    public func remove(_ ids: some Sequence<UUID>) { for id in ids { remove(id) } }

    /// Copies metadata from one id to another (duplicate keeps style).
    public func copy(from source: UUID, to target: UUID) {
        let m = meta(for: source)
        if !m.isEmpty { set(m, for: target) }
    }

    // MARK: Disk

    /// Reloads from disk, merging meta.json and any sync conflict copies into memory.
    public func reload() {
        let disk = readDisk()
        state.withLock { map in map = Self.merge(map, disk.merged) }
        if !disk.conflictCopies.isEmpty { save() }
    }

    /// Merges disk state (and conflict copies) and writes atomically.
    public func save() {
        let disk = readDisk()
        let merged = state.withLock { map -> [UUID: Record] in
            map = Self.merge(map, disk.merged)
            return map
        }
        do {
            try FileIO.atomicWrite(Self.encode(merged), to: fileURL)
            for copy in disk.conflictCopies { try? FileManager.default.removeItem(at: copy) }
        } catch {
            // Keep in-memory state; next save retries.
        }
    }

    /// Conflict copies created by sync services: `meta 2.json`, `meta (1).json`, `meta-conflict-….json`, …
    static func isConflictCopy(_ name: String) -> Bool {
        name != KingLayout.metaFile && name.hasPrefix("meta") && name.hasSuffix(".json")
            && !name.hasPrefix(".")
    }

    private func readDisk() -> (merged: [UUID: Record], conflictCopies: [URL]) {
        var merged = Self.decode(try? Data(contentsOf: fileURL)) ?? [:]
        var copies: [URL] = []
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folderURL.path)) ?? []
        for name in names.sorted() where Self.isConflictCopy(name) {
            let url = folderURL.appendingPathComponent(name)
            if let other = Self.decode(try? Data(contentsOf: url)) {
                merged = Self.merge(merged, other)
            }
            copies.append(url)
        }
        return (merged, copies)
    }

    static func merge(_ a: [UUID: Record], _ b: [UUID: Record]) -> [UUID: Record] {
        var out = a
        for (id, rb) in b {
            guard var ra = out[id] else { out[id] = rb; continue }
            for (k, v) in rb.fields {
                let tb = rb.stamps[k] ?? 0
                let ta = ra.stamps[k] ?? (ra.fields[k] == nil ? -1 : 0)
                if tb > ta || (tb == ta && ra.fields[k] == nil) {
                    ra.fields[k] = v
                    ra.stamps[k] = tb
                }
            }
            out[id] = ra
        }
        return out
    }

    static func decode(_ data: Data?) -> [UUID: Record]? {
        guard let data, let root = try? JSONDecoder().decode(JSONValue.self, from: data),
              let items = root["items"]?.objectValue else { return nil }
        var out: [UUID: Record] = [:]
        for (key, value) in items {
            guard let id = UUID(uuidString: key), var obj = value.objectValue else { continue }
            var r = Record()
            if let t = obj.removeValue(forKey: "_t")?.objectValue {
                for (k, v) in t { if let d = v.doubleValue { r.stamps[k] = d } }
            }
            for k in ItemMeta.CodingKeys.allNames { r.fields[k] = obj[k] ?? .null }
            out[id] = r
        }
        return out
    }

    static func encode(_ map: [UUID: Record]) throws -> Data {
        var items: [String: JSONValue] = [:]
        for (id, r) in map {
            var obj: [String: JSONValue] = [:]
            for (k, v) in r.fields where v != .null && v != .bool(false) && v != .array([]) { obj[k] = v }
            let stamps = r.stamps.mapValues { JSONValue.number($0) }
            if obj.isEmpty && stamps.isEmpty { continue }
            if !stamps.isEmpty { obj["_t"] = .object(stamps) }
            items[id.uuidString] = .object(obj)
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(JSONValue.object(["version": .number(1), "items": .object(items)]))
    }
}
