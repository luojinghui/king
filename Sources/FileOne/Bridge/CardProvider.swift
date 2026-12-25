import Foundation
import KingServices
import FileOneCore

/// Builds `CardData` / `FileListItem` for boards from the library, projects and ThumbnailService
/// (spec 10 §5: one summary, two renderers).
@MainActor
enum CardProvider {
    private static var workspace: Workspace { .shared }
    private static var library: KingLibrary { workspace.libraryRoot }

    // MARK: Refs

    static func url(for ref: FileRef) -> URL? {
        switch ref {
        case .library(let id, let path):
            if let uuid = UUID(uuidString: id), let url = library.store.identity.resolve(uuid) { return url }
            let url = library.rootURL.appendingPathComponent(path)
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        case .project(let project, let path):
            guard let root = projectRoot(project) else { return nil }
            let url = root.appendingPathComponent(path).standardizedFileURL
            guard url.path.hasPrefix(root.standardizedFileURL.path + "/"),
                  FileManager.default.fileExists(atPath: url.path) else { return nil }
            return url
        }
    }

    /// Library ref (stable id) for library files; project ref for files inside a project; nil otherwise.
    static func ref(for url: URL) -> FileRef? {
        let url = url.standardizedFileURL
        if library.contains(url), let id = library.store.identity.id(for: url) {
            return .library(id: id.uuidString, path: library.store.relativePath(of: url) ?? url.lastPathComponent)
        }
        for p in workspace.projects.projects {
            let root = p.rootURL.standardizedFileURL.path
            if url.path.hasPrefix(root + "/") { return .project(project: p.id.uuidString, path: String(url.path.dropFirst(root.count + 1))) }
        }
        return nil
    }

    /// Where `ref` points now, when that differs from what it says: a library file renamed or moved
    /// (resolved by id, so only the path hint changes) or a project file renamed in the app (`moves`).
    static func updatedRef(_ ref: FileRef, moves: [(from: URL, to: URL)]) -> FileRef? {
        switch ref {
        case .library(let id, let path):
            guard let url = url(for: ref), let rel = library.store.relativePath(of: url), rel != path,
                  !rel.hasPrefix(KingLayout.privateFolder + "/") else { return nil }
            return .library(id: id, path: rel)
        case .project(let project, let path):
            guard let root = projectRoot(project) else { return nil }
            let old = root.appendingPathComponent(path).standardizedFileURL.path
            for m in moves.reversed() {
                let from = m.from.standardizedFileURL.path
                guard old == from || old.hasPrefix(from + "/") else { continue }
                let moved = URL(fileURLWithPath: m.to.standardizedFileURL.path + old.dropFirst(from.count))
                guard let next = self.ref(for: moved), next != ref else { return nil }
                return next
            }
            return nil
        }
    }

    private static func projectRoot(_ id: String) -> URL? {
        guard let uuid = UUID(uuidString: id), let p = workspace.projects.project(uuid) else { return nil }
        return p.rootURL
    }

    // MARK: Cards

    static func cards(for refs: [FileRef]) async -> [String: CardData] {
        var out: [String: CardData] = [:]
        for ref in refs where out[ref.key] == nil { out[ref.key] = await card(for: ref) }
        return out
    }

    static func card(for ref: FileRef) async -> CardData {
        let name = (ref.path as NSString).lastPathComponent
        guard let url = url(for: ref) else {
            let trashed = ref.libraryID.map { id in library.trashEntries.contains { $0.id == id || $0.childIDs?.values.contains(id) == true } } ?? false
            return CardData(ref: ref, name: name, title: name, type: ItemType.forFileName(name).rawValue,
                            accent: Accent.automatic(for: name).rawValue, pinned: false, modified: iso(Date()),
                            relTime: "", missing: trashed ? "trashed" : "missing")
        }
        let isDir = FileService.isDirectory(url) && !FileService.isPackage(url)
        let type = ItemType.forURL(url, isDirectory: isDir)
        let id = AssetRegistry.shared.id(for: url)
        let item = library.contains(url) ? library.item(at: url) : nil
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        let modified = item?.modified ?? mtime ?? Date()
        // Asset URLs are stable per file; the version query makes the web view reload after edits (spec 06 §3.3).
        let version = "?v=\(Int((mtime ?? modified).timeIntervalSince1970))"
        var card = CardData(ref: ref, name: url.lastPathComponent, title: url.lastPathComponent, type: type.rawValue,
                            accent: (item?.accent ?? Accent.automatic(for: url.lastPathComponent)).rawValue,
                            pinned: item?.isPinned ?? false, modified: iso(modified), relTime: relTime(modified))
        card.emoji = item?.meta.emoji
        if case .project(let pid, _) = ref, let uuid = UUID(uuidString: pid) {
            card.projectName = workspace.projects.project(uuid)?.name
        }
        if let s = await library.thumbnails.summary(for: url, id: id, type: type) {
            card.title = s.title
            card.excerpt = s.excerpt
            card.codeSnippet = s.codeSnippet
            card.childCount = s.childCount
            if let t = s.thumbnailURL { card.thumbURL = AssetRegistry.shared.thumbURL(id: id, file: t) + version }
            card.childThumbs = s.children?.compactMap { c in
                c.thumbnailURL.map { AssetRegistry.shared.thumbURL(id: "\(id)-\(c.name)", file: $0) }
            }
        }
        if type == .html { card.htmlURL = AssetRegistry.shared.fileURL(for: url) + version }
        return card
    }

    private static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }

    static func relTime(_ d: Date) -> String {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.locale
        f.unitsStyle = .full
        return Date().timeIntervalSince(d) < 60 ? L("Just Now", zh: "刚刚") : f.localizedString(for: d, relativeTo: Date())
    }

    // MARK: files.list

    static func fileList(scope: String, query: String) -> [FileListItem] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        var out: [FileListItem] = []
        let limit = 300
        func add(_ url: URL, ref: FileRef, group: String) {
            let type = ItemType.forURL(url, isDirectory: false)
            guard !type.isBoard, q.isEmpty || url.lastPathComponent.lowercased().contains(q) else { return }
            out.append(FileListItem(ref: ref, name: url.lastPathComponent, type: type.rawValue,
                                    accent: Accent.automatic(for: url.lastPathComponent).rawValue, group: group))
        }
        if scope == "project" {
            for p in workspace.projects.projects {
                let root = p.rootURL
                let rules = workspace.projects.ignoreRules(for: p.id)
                for (url, rel) in walk(root, limit: 4000, skip: { name, rel, isDir in rules.isIgnored(name: name, relativePath: rel, isDirectory: isDir) }) {
                    let dir = (rel as NSString).deletingLastPathComponent
                    add(url, ref: .project(project: p.id.uuidString, path: rel),
                        group: dir.isEmpty ? p.name : "\(p.name) / " + dir.replacingOccurrences(of: "/", with: " / "))
                    if out.count >= limit { return out }
                }
            }
        } else {
            let store = library.store
            for (url, rel) in walk(library.rootURL, limit: 4000, skip: { name, _, _ in !store.isVisible(name: name) }) {
                guard let id = store.identity.id(for: url) else { continue }
                let dir = (rel as NSString).deletingLastPathComponent
                add(url, ref: .library(id: id.uuidString, path: rel),
                    group: dir.isEmpty ? L("Space", zh: "空间") : dir.replacingOccurrences(of: "/", with: " / "))
                if out.count >= limit { break }
            }
        }
        return out
    }

    /// Files under `root` (depth-first, folders skipped as items) with their relative paths.
    private static func walk(_ root: URL, limit: Int, skip: (String, String, Bool) -> Bool) -> [(URL, String)] {
        var out: [(URL, String)] = []
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey, .isPackageKey],
                                                     options: [.skipsHiddenFiles]) else { return out }
        let base = root.standardizedFileURL.path
        while let url = e.nextObject() as? URL, out.count < limit {
            let path = url.standardizedFileURL.path
            guard path.hasPrefix(base + "/") else { continue }
            let rel = String(path.dropFirst(base.count + 1))
            let v = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
            let isDir = (v?.isDirectory ?? false) && !(v?.isPackage ?? false)
            if skip(url.lastPathComponent, rel, isDir) { if isDir { e.skipDescendants() }; continue }
            if !isDir { out.append((url, rel)) }
        }
        return out
    }

    // MARK: New files from the board

    /// Creates `name` (starter content by extension) in the board's folder — or the library inbox when the
    /// board lives in a read-only project — with a free name (`x.md`, `x 2.md`, …), and returns its card.
    static func createFile(named rawName: String, besides board: URL) async -> CardData? {
        var folder = board.deletingLastPathComponent().standardizedFileURL
        if !library.contains(folder) { folder = library.store.inbox }
        let clean = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        guard !clean.isEmpty else { return nil }
        let ns = clean as NSString
        let name = FileNaming.nextDefaultName(in: folder, base: ns.deletingPathExtension, ext: ns.pathExtension)
        guard let url = try? library.store.createFile(named: name, in: folder), let ref = ref(for: url) else { return nil }
        library.markFresh([url])
        return await card(for: ref)
    }

    // MARK: Finder drops

    /// Copies dropped files into `folder` (board「附件」 or the library inbox, created on demand) and returns their cards.
    static func importDropped(_ urls: [URL], into folder: URL) async -> (cards: [CardData], folder: URL)? {
        let fm = FileManager.default
        do { try fm.createDirectory(at: folder, withIntermediateDirectories: true) } catch { return nil }
        var cards: [CardData] = []
        for src in urls {
            var dest = folder.appendingPathComponent(src.lastPathComponent)
            if src.standardizedFileURL.deletingLastPathComponent().path != folder.standardizedFileURL.path {
                let stem = dest.deletingPathExtension().lastPathComponent, ext = dest.pathExtension
                var n = 2
                while fm.fileExists(atPath: dest.path) {
                    dest = folder.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
                    n += 1
                }
                do { try fm.copyItem(at: src, to: dest) } catch { continue }
            }
            guard let ref = ref(for: dest) else { continue }
            cards.append(await card(for: ref))
        }
        library.refresh()
        return (cards, folder)
    }
}
