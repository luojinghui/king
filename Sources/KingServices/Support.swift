import Foundation
import CryptoKit
import FileOneCore

// MARK: - Locations

/// Where King keeps app-private data. Inject a custom instance in tests; never touch the real folders there.
public struct KingDirectories: Sendable, Equatable {
    /// `~/Library/Application Support/King`
    public var appSupport: URL
    /// `~/Library/Caches/King`
    public var caches: URL

    public init(appSupport: URL, caches: URL) {
        self.appSupport = appSupport
        self.caches = caches
    }

    public static var standard: KingDirectories {
        let fm = FileManager.default
        return KingDirectories(
            appSupport: fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("King", isDirectory: true),
            caches: fm.urls(for: .cachesDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("King", isDirectory: true))
    }

    /// v6 data folder (`Application Support/FileOne`), read-only source for migration.
    public static var legacyV6: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("FileOne", isDirectory: true)
    }

    /// Default library root: `~/Documents/King`.
    public static var defaultLibraryRoot: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("King", isDirectory: true)
    }

    public var projectsFile: URL { appSupport.appendingPathComponent("projects.json") }
    public var sessionFile: URL { appSupport.appendingPathComponent("session.json") }
    public var recentsFile: URL { appSupport.appendingPathComponent("recents.json") }
    public var draftsDirectory: URL { appSupport.appendingPathComponent("drafts", isDirectory: true) }
    public var thumbnailsDirectory: URL { caches.appendingPathComponent("thumbs", isDirectory: true) }
}

/// Names of the library's private folder and its files.
public enum KingLayout {
    public static let privateFolder = ".king"
    public static let idsFile = "ids.json"
    public static let metaFile = "meta.json"
    public static let trashFolder = "trash"
    public static let trashFile = "trash.json"
    public static let inboxNames = ["Inbox", "收件箱"]
    public static let welcomeNames = ["Welcome to King.md", "欢迎使用 King.md"]
    public static var inboxName: String { L("Inbox", zh: "收件箱") }
    public static var welcomeName: String { L("Welcome to King.md", zh: "欢迎使用 King.md") }
    public static var welcomeContent: String {
        L("""
        # Welcome to King
        This is your personal library. Everything here is a real file or folder on disk.

        ## Get started
        - ⌘N new document, ⇧⌘N new folder
        - Double-click a card to open, Space to preview
        - Drag files from Finder to import

        """, zh: """
        # 欢迎使用 King
        这里是你的个人文库。所有内容都是磁盘上真实的文件与文件夹。

        ## 开始
        - ⌘N 新建文档，⇧⌘N 新建文件夹
        - 双击卡片打开，空格快速预览
        - 从 Finder 拖入文件即可导入

        """)
    }
    public static var inboxDescription: String {
        L("Files you drop or copy from a project land here.", zh: "拖入或从项目复制的文件默认落在这里")
    }
    public static func isInboxName(_ name: String) -> Bool { inboxNames.contains(name) }
}

// MARK: - Shared value types

/// The seven card accents (theme-independent). Matches `Accent` in web/src/bridge/schema.ts.
public enum Accent: String, Codable, Sendable, CaseIterable {
    case blue, amber, green, rose, violet, teal, slate

    /// Stable automatic accent for items without a user color (hash of the name).
    public static func automatic(for name: String) -> Accent {
        var h: UInt32 = 2_166_136_261
        for b in name.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return allCases[Int(h % UInt32(allCases.count))]
    }
}

/// Sticky note colors. Matches `StickyColor` in schema.ts.
public enum StickyColor: String, Codable, Sendable, CaseIterable {
    case yellow, green, pink, blue, violet
}

// MARK: - JSON value

/// A lossless JSON value, used for opaque snapshots, unknown board nodes and metadata fields.
public enum JSONValue: Codable, Equatable, Hashable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    public init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() { self = .null; return }
        if let b = try? c.decode(Bool.self) { self = .bool(b); return }
        if let n = try? c.decode(Double.self) { self = .number(n); return }
        if let s = try? c.decode(String.self) { self = .string(s); return }
        if let a = try? c.decode([JSONValue].self) { self = .array(a); return }
        self = .object(try c.decode([String: JSONValue].self))
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .null: try c.encodeNil()
        case .bool(let b): try c.encode(b)
        case .number(let n):
            if n.rounded() == n, abs(n) < 1e15 { try c.encode(Int64(n)) } else { try c.encode(n) }
        case .string(let s): try c.encode(s)
        case .array(let a): try c.encode(a)
        case .object(let o): try c.encode(o)
        }
    }

    public subscript(key: String) -> JSONValue? {
        if case .object(let o) = self { return o[key] }
        return nil
    }

    public var stringValue: String? { if case .string(let s) = self { return s }; return nil }
    public var doubleValue: Double? { if case .number(let n) = self { return n }; return nil }
    public var objectValue: [String: JSONValue]? { if case .object(let o) = self { return o }; return nil }

    /// Converts any Encodable into a JSONValue.
    public static func from<T: Encodable>(_ value: T) throws -> JSONValue {
        try JSONDecoder().decode(JSONValue.self, from: JSONEncoder().encode(value))
    }

    /// Decodes this value as `T`.
    public func decode<T: Decodable>(_ type: T.Type) throws -> T {
        try JSONDecoder().decode(T.self, from: JSONEncoder().encode(self))
    }
}

// MARK: - File helpers

enum FileIO {
    static let fm = FileManager.default

    /// Writes data via a temporary file in the same folder followed by an atomic replace.
    static func atomicWrite(_ data: Data, to url: URL) throws {
        let dir = url.deletingLastPathComponent()
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        let tmp = dir.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString).tmp")
        try data.write(to: tmp)
        do {
            if fm.fileExists(atPath: url.path) {
                _ = try fm.replaceItemAt(url, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: url)
            }
        } catch {
            try? fm.removeItem(at: tmp)
            throw error
        }
    }

    static func writeJSON<T: Encodable>(_ value: T, to url: URL, pretty: Bool = true) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys]
        enc.dateEncodingStrategy = .iso8601
        try atomicWrite(try enc.encode(value), to: url)
    }

    static func readJSON<T: Decodable>(_ type: T.Type, from url: URL) -> T? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let dec = JSONDecoder()
        dec.dateDecodingStrategy = .iso8601
        return try? dec.decode(T.self, from: data)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return fm.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    static func exists(_ url: URL) -> Bool { fm.fileExists(atPath: url.path) }

    /// Canonical form used for path comparisons (standardized, symlinks such as /var → /private/var resolved).
    static func canonical(_ url: URL) -> URL {
        url.standardizedFileURL.resolvingSymlinksInPath()
    }

    /// Comparable path string: the parent's symlinks resolved (so `/var/…` and `/private/var/…` match), the leaf
    /// name kept as given (resolving it would also case-correct it, breaking case-only renames), and the
    /// `/private` firmlink prefix dropped so that paths that don't exist yet compare equal too.
    static func comparablePath(_ url: URL) -> String {
        let std = url.standardizedFileURL
        let leaf = std.lastPathComponent
        var p = std.path == "/" ? "/" : canonical(std.deletingLastPathComponent()).path
        if leaf != "/" { p = (p.hasSuffix("/") ? p : p + "/") + leaf }
        for prefix in ["/private/var/", "/private/tmp/", "/private/etc/"] where p.hasPrefix(prefix) {
            p = String(p.dropFirst("/private".count))
        }
        if p.count > 1, p.hasSuffix("/") { p.removeLast() }
        return p
    }

    /// `url`'s path relative to `root` ("" for the root itself); nil when outside.
    static func relativePath(of url: URL, to root: URL) -> String? {
        let r = comparablePath(root)
        let p = comparablePath(url)
        if p == r { return "" }
        let prefix = r == "/" ? "/" : r + "/"
        guard p.hasPrefix(prefix) else { return nil }
        return String(p.dropFirst(prefix.count))
    }

    /// Whether `url` equals `ancestor` or lies inside it.
    static func isInside(_ url: URL, _ ancestor: URL) -> Bool {
        relativePath(of: url, to: ancestor) != nil
    }

    /// Splits `name.ext` into ("name", "ext"); folders and dotfiles keep the full name as base.
    static func splitName(_ name: String, isFolder: Bool = false) -> (base: String, ext: String) {
        if isFolder { return (name, "") }
        let ns = name as NSString
        let ext = ns.pathExtension
        if ext.isEmpty || name.hasPrefix(".") && ns.deletingPathExtension.isEmpty { return (name, "") }
        return (ns.deletingPathExtension, ext)
    }

    /// First free name in `dir` for `name`: `a.md`, `a 2.md`, `a 3.md`…
    static func uniqueURL(for name: String, in dir: URL, isFolder: Bool = false,
                          exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let first = dir.appendingPathComponent(name, isDirectory: isFolder)
        if !exists(first) { return first }
        let (base, ext) = splitName(name, isFolder: isFolder)
        var n = 2
        while true {
            let candidate = ext.isEmpty ? "\(base) \(n)" : "\(base) \(n).\(ext)"
            let url = dir.appendingPathComponent(candidate, isDirectory: isFolder)
            if !exists(url) { return url }
            n += 1
        }
    }

    /// Recursively lists regular files under `url` (or `[url]` for a file).
    static func regularFiles(under url: URL) -> [URL] {
        guard isDirectory(url) else { return [url] }
        var out: [URL] = []
        if let e = fm.enumerator(at: url, includingPropertiesForKeys: [.isDirectoryKey], options: []) {
            for case let u as URL in e where !isDirectory(u) { out.append(u) }
        }
        return out
    }

    static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Extended attributes

    static func readXattr(_ name: String, at url: URL) -> String? {
        url.withUnsafeFileSystemRepresentation { path -> String? in
            guard let path else { return nil }
            let len = getxattr(path, name, nil, 0, 0, XATTR_NOFOLLOW)
            guard len > 0 else { return nil }
            var buf = [UInt8](repeating: 0, count: len)
            let read = getxattr(path, name, &buf, len, 0, XATTR_NOFOLLOW)
            guard read > 0 else { return nil }
            return String(decoding: buf.prefix(read), as: UTF8.self)
        }
    }

    @discardableResult
    static func writeXattr(_ name: String, value: String, at url: URL) -> Bool {
        let bytes = Array(value.utf8)
        return url.withUnsafeFileSystemRepresentation { path -> Bool in
            guard let path else { return false }
            return setxattr(path, name, bytes, bytes.count, 0, XATTR_NOFOLLOW) == 0
        }
    }
}

/// Thread-safe mutable box used by Sendable services.
final class Locked<Value>: @unchecked Sendable {
    private var value: Value
    private let lock = NSRecursiveLock()
    init(_ value: Value) { self.value = value }
    func withLock<R>(_ body: (inout Value) throws -> R) rethrows -> R {
        lock.lock(); defer { lock.unlock() }
        return try body(&value)
    }
    var current: Value { withLock { $0 } }
}
