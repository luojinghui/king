import Foundation
import FileOneCore

public enum FileOperationError: Error, LocalizedError, Equatable {
    case invalidName(FileNamingError)
    /// Target name already exists in the folder.
    case exists(String)
    /// A folder can't be moved into itself or one of its descendants.
    case moveIntoSelf
    case notFound(String)
    case outsideLibrary
    case cancelled

    public var errorDescription: String? {
        switch self {
        case .invalidName(let e): return e.errorDescription
        case .exists(let n): return L("“\(n)” already exists", zh: "「\(n)」已存在")
        case .moveIntoSelf: return L("Can’t move a folder into itself or its subdirectory", zh: "不能把文件夹移动到它自己或它的子目录中")
        case .notFound(let n): return L("Couldn’t find “\(n)”", zh: "找不到「\(n)」")
        case .outsideLibrary: return L("That location is not in the Space", zh: "该位置不在空间中")
        case .cancelled: return L("Canceled", zh: "已取消")
        }
    }
}

/// What to do when an imported/copied item's name is already taken.
public enum ConflictPolicy: String, Codable, Sendable, CaseIterable {
    /// Keep both: the new item gets a numbered name (`a 2.md`). Default.
    case keepBoth
    case replace
    case skip
}

public enum TransferMode: String, Codable, Sendable { case copy, move }

/// Progress of a multi-file import or copy.
public struct TransferProgress: Sendable, Equatable {
    public var completedFiles: Int
    public var totalFiles: Int
    public var currentName: String
    public var fraction: Double { totalFiles == 0 ? 1 : Double(completedFiles) / Double(totalFiles) }
}

/// Result of an import or copy.
public struct TransferResult: Sendable, Equatable {
    /// Top-level items created in the library (in input order).
    public var created: [URL] = []
    /// Inputs skipped because of `ConflictPolicy.skip`.
    public var skipped: [URL] = []
    /// Number of regular files written.
    public var fileCount = 0
}

/// Kinds of new items offered by the "＋ 新建" menu (02-library §5).
public enum NewItemKind: String, Sendable, CaseIterable {
    case document, folder, canvas

    public var baseName: String {
        switch self {
        case .document: return L("Untitled", zh: "未命名文档")
        case .folder: return L("Untitled Folder", zh: "未命名文件夹")
        case .canvas: return L("Untitled Canvas", zh: "未命名画板")
        }
    }

    public var fileExtension: String {
        switch self {
        case .document: return "md"
        case .folder: return ""
        case .canvas: return ItemType.canvasExtension
        }
    }
}

/// File system operations inside the library. Every operation keeps `FileIdentityService` (and therefore
/// metadata keyed by id) in sync. Sendable; long-running transfers are `async`, cancellable and report progress.
public struct FileOperations: Sendable {
    public let root: URL
    public let identity: FileIdentityService
    public let metadata: MetadataStore

    public init(root: URL, identity: FileIdentityService, metadata: MetadataStore) {
        self.root = root; self.identity = identity; self.metadata = metadata
    }

    private var fm: FileManager { .default }

    // MARK: Create

    /// Creates a new document/folder/board in `folder` with a free default name
    /// (`未命名文档.md`, `未命名文档 2.md`, …). Never overwrites.
    @discardableResult
    public func create(_ kind: NewItemKind, in folder: URL) throws -> URL {
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = FileNaming.nextDefaultName(in: folder, base: kind.baseName, ext: kind.fileExtension)
        let url = folder.appendingPathComponent(name, isDirectory: kind == .folder)
        switch kind {
        case .folder:
            try fm.createDirectory(at: url, withIntermediateDirectories: false)
        case .document:
            try Self.starterContent(for: name).write(to: url, options: .withoutOverwriting)
        case .canvas:
            try BoardCodec.encode(BoardDocument(kind: .canvas)).write(to: url, options: .withoutOverwriting)
        }
        identity.id(for: url)
        return url
    }

    /// Creates a file named `name` (user-chosen, any extension) in `folder` with starter content for its type:
    /// a heading for Markdown, an empty board for `.kcanvas`, `{}` for JSON, a page skeleton for HTML.
    /// Throws `.exists` instead of overwriting.
    @discardableResult
    public func createFile(named rawName: String, in folder: URL) throws -> URL {
        let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.validate(name: name)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent(name, isDirectory: false)
        if FileIO.exists(url) { throw FileOperationError.exists(name) }
        try Self.starterContent(for: name).write(to: url, options: .withoutOverwriting)
        identity.id(for: url)
        return url
    }

    /// Initial bytes of a new file by extension. A default-named Markdown document (「未命名文档」) starts with
    /// an empty heading: the editor shows the default title there as a placeholder.
    public static func starterContent(for name: String) throws -> Data {
        let ext = (name as NSString).pathExtension.lowercased()
        let base = (name as NSString).deletingPathExtension
        switch ext {
        case "md", "markdown":
            return Data((FileNaming.isDefaultDocumentBase(base) ? "# \n\n" : "# \(base)\n\n").utf8)
        case ItemType.canvasExtension:
            return try BoardCodec.encode(BoardDocument(kind: .canvas))
        case "json":
            return Data("{\n}\n".utf8)
        case "html", "htm":
            return Data("""
            <!doctype html>
            <html lang="\(L10n.isChinese ? "zh-CN" : "en")">
            <head>
              <meta charset="utf-8">
              <title>\(base)</title>
            </head>
            <body>
              <h1>\(base)</h1>
            </body>
            </html>

            """.utf8)
        default:
            return Data()
        }
    }

    // MARK: Rename / move

    /// Validates a user-entered name (non-empty, no `/` or `:`).
    public static func validate(name: String) throws {
        if let e = FileNaming.validate(name) { throw FileOperationError.invalidName(e) }
    }

    /// Renames `url` in place. Throws `.exists` when the name is taken (case-only renames are allowed).
    @discardableResult
    public func rename(_ url: URL, to newName: String) throws -> URL {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        try Self.validate(name: name)
        guard FileIO.exists(url) else { throw FileOperationError.notFound(url.lastPathComponent) }
        if name == url.lastPathComponent { return url }
        let target = url.deletingLastPathComponent().appendingPathComponent(name)
        let caseOnly = name.lowercased() == url.lastPathComponent.lowercased()
        if FileIO.exists(target) && !caseOnly { throw FileOperationError.exists(name) }
        try fm.moveItem(at: url, to: target)
        identity.didMove(from: url, to: target)
        return target
    }

    /// Moves `url` into `folder`. Same-folder moves are no-ops (returns `url`); moving a folder into itself
    /// or a descendant throws. Name conflicts get a numbered name.
    @discardableResult
    public func move(_ url: URL, into folder: URL) throws -> URL {
        guard FileIO.exists(url) else { throw FileOperationError.notFound(url.lastPathComponent) }
        if FileIO.comparablePath(url.deletingLastPathComponent()) == FileIO.comparablePath(folder) { return url }
        if FileIO.isInside(folder, url) { throw FileOperationError.moveIntoSelf }
        let target = FileIO.uniqueURL(for: url.lastPathComponent, in: folder, isFolder: FileIO.isDirectory(url))
        try fm.moveItem(at: url, to: target)
        identity.didMove(from: url, to: target)
        return target
    }

    /// Duplicates `url` next to itself (`a 2.md`), copying metadata to the new id.
    @discardableResult
    public func duplicate(_ url: URL) throws -> URL {
        let target = FileIO.uniqueURL(for: url.lastPathComponent, in: url.deletingLastPathComponent(),
                                      isFolder: FileIO.isDirectory(url))
        try fm.copyItem(at: url, to: target)
        stripIDAttributes(target)
        if let src = identity.id(for: url), let dst = identity.id(for: target) { metadata.copy(from: src, to: dst) }
        return target
    }

    // MARK: Import

    /// Imports external files/folders into `folder` (recursively for folders).
    ///
    /// - Parameters:
    ///   - mode: copy (default) or move.
    ///   - policy: conflict handling for top-level names; `resolve`, when given, is asked per conflict instead
    ///     (lets the UI show the "保留两者 / 替换 / 跳过 · 应用到全部" dialog).
    ///   - progress: called after each file (any thread).
    /// - Throws: `CancellationError` when the task is cancelled (already-copied items stay).
    @discardableResult
    public func importItems(_ urls: [URL], into folder: URL, mode: TransferMode = .copy,
                            policy: ConflictPolicy = .keepBoth,
                            resolve: (@Sendable (URL) async -> ConflictPolicy)? = nil,
                            progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> TransferResult {
        let plan = urls.map { (source: $0, dest: folder) }
        return try await transfer(plan, mode: mode, policy: policy, resolve: resolve, progress: progress)
    }

    /// Copies project files into the library (03-projects §5). With `keepStructure`, each item's parent folders
    /// relative to `projectRoot` are recreated (merged) under `folder`, e.g. `docs/设计规范.md`.
    @discardableResult
    public func copyFromProject(_ urls: [URL], projectRoot: URL, to folder: URL, keepStructure: Bool,
                                policy: ConflictPolicy = .keepBoth,
                                resolve: (@Sendable (URL) async -> ConflictPolicy)? = nil,
                                progress: (@Sendable (TransferProgress) -> Void)? = nil) async throws -> TransferResult {
        var plan: [(source: URL, dest: URL)] = []
        for url in urls {
            var dest = folder
            if keepStructure, let rel = FileIO.relativePath(of: url.deletingLastPathComponent(), to: projectRoot), !rel.isEmpty {
                for part in rel.split(separator: "/") {
                    dest = dest.appendingPathComponent(String(part), isDirectory: true)
                    if FileIO.exists(dest) && !FileIO.isDirectory(dest) { dest = FileIO.uniqueURL(for: String(part), in: dest.deletingLastPathComponent(), isFolder: true) }
                    if !FileIO.exists(dest) {
                        try fm.createDirectory(at: dest, withIntermediateDirectories: true)
                        identity.id(for: dest)
                    }
                }
            }
            plan.append((url, dest))
        }
        return try await transfer(plan, mode: .copy, policy: policy, resolve: resolve, progress: progress)
    }

    private func transfer(_ plan: [(source: URL, dest: URL)], mode: TransferMode, policy: ConflictPolicy,
                          resolve: (@Sendable (URL) async -> ConflictPolicy)?,
                          progress: (@Sendable (TransferProgress) -> Void)?) async throws -> TransferResult {
        let total = plan.reduce(0) { $0 + FileIO.regularFiles(under: $1.source).count }
        var result = TransferResult()
        var done = 0
        func tick(_ name: String) {
            done += 1
            progress?(TransferProgress(completedFiles: done, totalFiles: total, currentName: name))
        }
        for (source, folder) in plan {
            try Task.checkCancellation()
            guard FileIO.exists(source) else { throw FileOperationError.notFound(source.lastPathComponent) }
            let isDir = FileIO.isDirectory(source)
            if FileIO.isDirectory(source) && FileIO.isInside(folder, source) { throw FileOperationError.moveIntoSelf }
            var target = folder.appendingPathComponent(source.lastPathComponent, isDirectory: isDir)
            if FileIO.comparablePath(target) == FileIO.comparablePath(source) {
                if mode == .move { result.skipped.append(source); continue }
            }
            if FileIO.exists(target) {
                let choice = await resolve?(target) ?? policy
                switch choice {
                case .skip:
                    result.skipped.append(source)
                    continue
                case .replace where FileIO.comparablePath(target) != FileIO.comparablePath(source):
                    let removed = identity.forget(target)
                    metadata.remove(removed.values)
                    try fm.removeItem(at: target)
                case .replace, .keepBoth:
                    target = FileIO.uniqueURL(for: source.lastPathComponent, in: folder, isFolder: isDir)
                }
            }
            if mode == .move {
                let files = FileIO.regularFiles(under: source)
                try fm.moveItem(at: source, to: target)
                for f in files { tick(f.lastPathComponent) }
                result.fileCount += files.count
            } else {
                result.fileCount += try await copyRecursively(source, to: target, tick: tick)
            }
            stripIDAttributes(target)
            assignIDs(under: target)
            result.created.append(target)
        }
        return result
    }

    /// Copies file-by-file so progress and cancellation work for big folders.
    private func copyRecursively(_ source: URL, to target: URL, tick: (String) -> Void) async throws -> Int {
        try Task.checkCancellation()
        if !FileIO.isDirectory(source) {
            try fm.copyItem(at: source, to: target)
            tick(source.lastPathComponent)
            return 1
        }
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        var count = 0
        let children = try fm.contentsOfDirectory(at: source, includingPropertiesForKeys: nil, options: [])
        for child in children.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
            count += try await copyRecursively(child, to: target.appendingPathComponent(child.lastPathComponent), tick: tick)
        }
        return count
    }

    /// Copied files must not inherit another file's `com.king.id`.
    private func stripIDAttributes(_ url: URL) {
        let all = [url] + (FileIO.isDirectory(url) ? allItems(under: url) : [])
        for u in all {
            _ = u.withUnsafeFileSystemRepresentation { p in p.map { removexattr($0, FileIdentityService.xattrName, XATTR_NOFOLLOW) } }
        }
    }

    private func assignIDs(under url: URL) {
        guard FileIO.isInside(url, root) else { return }
        identity.ids(for: [url] + allItems(under: url))
    }

    private func allItems(under url: URL) -> [URL] {
        guard FileIO.isDirectory(url),
              let e = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: []) else { return [] }
        return e.compactMap { $0 as? URL }.filter { $0.lastPathComponent != ".DS_Store" }
    }
}
