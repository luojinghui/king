import AppKit
import FileOneCore

struct FileSnapshot {
    var decoded: DecodedText?
    var kind: FileKind
    var modificationDate: Date?
    var size: Int64
}

struct DirectoryEntry: Identifiable, Hashable {
    var url: URL
    var isDirectory: Bool
    var id: String { url.path }
    var name: String { url.lastPathComponent }
}

enum FileServiceError: LocalizedError {
    case notFound(URL)
    case alreadyExists(String)
    case changedOnDisk

    var errorDescription: String? {
        switch self {
        case .notFound(let url): return "“\(url.lastPathComponent)” can't be found. It may have been moved or deleted."
        case .alreadyExists(let name): return "“\(name)” already exists in this folder. Choose a different name."
        case .changedOnDisk: return "The file was changed by another application."
        }
    }
}

/// All disk access goes through here: reading, writing, creating, renaming, trashing, listing.
enum FileService {
    static func attributes(_ url: URL) -> (date: Date?, size: Int64)? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path) else { return nil }
        return (attrs[.modificationDate] as? Date, (attrs[.size] as? NSNumber)?.int64Value ?? 0)
    }

    static func isDirectory(_ url: URL) -> Bool {
        var dir: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &dir) && dir.boolValue
    }

    static func isPackage(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isPackageKey]))?.isPackage ?? false
    }

    static func createFolder(named name: String, in directory: URL) throws -> URL {
        let url = directory.appendingPathComponent(name, isDirectory: true)
        if FileManager.default.fileExists(atPath: url.path) { throw FileServiceError.alreadyExists(name) }
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    /// `base.ext`, `base 2.ext`, … — the first name not taken in `directory`.
    static func uniqueName(_ base: String, ext: String, in directory: URL) -> String {
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var n = 1
        while true {
            let name = n == 1 ? "\(base)\(suffix)" : "\(base) \(n)\(suffix)"
            if !FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path) { return name }
            n += 1
        }
    }

    static func load(_ url: URL) throws -> FileSnapshot {
        guard let attrs = attributes(url) else { throw FileServiceError.notFound(url) }
        var kind = FileKind.forURL(url)
        guard kind.isText else {
            return FileSnapshot(decoded: nil, kind: kind, modificationDate: attrs.date, size: attrs.size)
        }
        let data = try Data(contentsOf: url)
        do {
            let decoded = try TextCodec.decode(data)
            return FileSnapshot(decoded: decoded, kind: kind, modificationDate: attrs.date, size: attrs.size)
        } catch {
            // Files with unknown extensions that turn out not to be text are shown as binary.
            if FileKind.forExtension(url.pathExtension) == .text { kind = .binary }
            else { throw error }
            return FileSnapshot(decoded: nil, kind: kind, modificationDate: attrs.date, size: attrs.size)
        }
    }

    /// Writes text back with its original encoding. Fails with `.changedOnDisk` when the file
    /// was modified since `expectedDate`, unless `force` is set.
    static func write(_ decoded: DecodedText, to url: URL, expectedDate: Date?, force: Bool) throws -> Date? {
        if !force {
            guard let attrs = attributes(url) else { throw FileServiceError.notFound(url) }
            if let expectedDate, let current = attrs.date, abs(current.timeIntervalSince(expectedDate)) > 0.0005 {
                throw FileServiceError.changedOnDisk
            }
        }
        let data = try TextCodec.encode(decoded)
        try data.write(to: url, options: .atomic)
        return attributes(url)?.date
    }

    static func createEmptyFile(named name: String, in directory: URL) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { throw FileServiceError.alreadyExists(name) }
        try Data().write(to: url, options: .withoutOverwriting)
        return url
    }

    static func rename(_ url: URL, to name: String) throws -> URL {
        let dest = url.deletingLastPathComponent().appendingPathComponent(name)
        if dest.path == url.path { return url }
        // Allow case-only renames on case-insensitive volumes.
        if FileManager.default.fileExists(atPath: dest.path), dest.path.lowercased() != url.path.lowercased() {
            throw FileServiceError.alreadyExists(name)
        }
        try FileManager.default.moveItem(at: url, to: dest)
        return dest
    }

    static func trash(_ url: URL) throws {
        try FileManager.default.trashItem(at: url, resultingItemURL: nil)
    }

    static func list(_ directory: URL) -> [DirectoryEntry] {
        let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys,
                                                                        options: [.skipsHiddenFiles]) else { return [] }
        let entries = items.map { url -> DirectoryEntry in
            let values = try? url.resourceValues(forKeys: Set(keys))
            let isDir = (values?.isDirectory ?? false) && !(values?.isPackage ?? false)
            return DirectoryEntry(url: url.standardizedFileURL, isDirectory: isDir)
        }
        return entries.sorted { a, b in
            if a.isDirectory != b.isDirectory { return a.isDirectory }
            return a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    static func revealInFinder(_ url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    static func openWithDefaultApp(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    static func copyPath(_ url: URL) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(url.path, forType: .string)
    }

    static func isAncestor(_ dir: URL, of url: URL) -> Bool {
        let d = dir.standardizedFileURL.path
        let p = url.standardizedFileURL.path
        return p == d || p.hasPrefix(d.hasSuffix("/") ? d : d + "/")
    }
}
