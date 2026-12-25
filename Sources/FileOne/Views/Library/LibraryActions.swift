import AppKit
import SwiftUI
import FileOneCore
import UniformTypeIdentifiers
import KingServices

/// Library actions behind the gallery, card menus, sidebar drops and the inspector (spec 02 §4–7).
extension Workspace {
    /// Display name of a folder (the root is 「文库」).
    func folderTitle(_ folder: URL) -> String {
        folder.standardizedFileURL.path == libraryRoot.rootURL.path ? L("Space", zh: "空间") : folder.lastPathComponent
    }

    /// Target of 「新建」 for the current location: smart views create in the inbox.
    var newItemFolder: URL {
        if case .smart = location { return libraryRoot.store.inbox }
        return currentFolder
    }

    // MARK: Create

    /// 「新建」: folders are created and renamed inline; files go through the naming sheet
    /// (or straight to a default name when 「新建时先命名」 is off).
    func newItem(_ kind: NewItemKind, in folder: URL) {
        switch kind {
        case .folder: newFolder(in: folder)
        case .document: newFile(AppSettings.shared.defaultNewType, in: folder)
        case .canvas: newFile(.canvas, in: folder)
        }
    }

    /// Projects keep their structure read-only, so new items there land in the library root.
    func creatableFolder(_ folder: URL) -> URL {
        let dir = folder.standardizedFileURL
        if !libraryRoot.contains(dir) && projectContaining(dir) != nil { return libraryRoot.rootURL }
        return dir
    }

    /// Opens the naming sheet preset to `type` (nil: the default type).
    func newFile(_ type: NewItemType? = nil, in folder: URL) {
        let dir = creatableFolder(folder)
        let type = type ?? AppSettings.shared.defaultNewType
        if AppSettings.shared.askNameOnCreate {
            newFileRequest = NewFileRequest(folder: dir, type: type)
        } else {
            let name = FileNaming.nextDefaultName(in: dir, base: type.baseName, ext: type.fileExtension)
            do { try createFile(named: name, in: dir) } catch { errorMessage = L("Couldn’t create: \(error.localizedDescription)", zh: "无法新建：\(error.localizedDescription)") }
        }
    }

    /// 「Markdown 文档」 / 「文本文档」: creates 「未命名文档」 right away (no naming sheet) and enters editing.
    func newDocumentNow(_ type: NewItemType, in folder: URL) {
        let dir = creatableFolder(folder)
        let name = FileNaming.nextDefaultName(in: dir, base: type.baseName, ext: type.fileExtension)
        do { try createFile(named: name, in: dir) } catch { errorMessage = L("Couldn’t create: \(error.localizedDescription)", zh: "无法新建：\(error.localizedDescription)") }
    }

    /// Creates `name` in `folder` with starter content, then opens it (text files enter editing).
    func createFile(named name: String, in folder: URL) throws {
        let lib = libraryRoot
        let dir = creatableFolder(folder)
        let url: URL
        if lib.contains(dir) {
            url = try lib.store.createFile(named: name, in: dir)
        } else {
            url = try lib.store.operations.createFile(named: name, in: dir)
            lib.refresh()
        }
        lib.markFresh([url])
        noteCreatedForAutoName(url)
        go(.document(url))
        let type = ItemType.forURL(url, isDirectory: false)
        if !type.isBoard, let s = session(for: url), s.canEdit {
            noteCreatedDocument(s)
            beginEditing(s)
        }
    }

    private func newFolder(in folder: URL) {
        let lib = libraryRoot
        let dir = creatableFolder(folder)
        do {
            let url: URL
            if lib.contains(dir) {
                url = try lib.store.create(.folder, in: dir)
            } else {
                url = try lib.store.operations.create(.folder, in: dir)
                lib.refresh()
            }
            lib.markFresh([url])
            treeExpanded.insert(dir.path)
            if location != .folder(dir).standardized { go(.folder(dir)) }
            selection = url
            lib.renameError = nil
            lib.renamingURL = url
        } catch {
            errorMessage = L("Couldn’t create: \(error.localizedDescription)", zh: "无法新建：\(error.localizedDescription)")
        }
    }

    // MARK: Create in a project (outline folder menu)

    /// Project outline 「新建文件…」: the naming sheet, creating right inside the project folder.
    func newProjectFile(in folder: URL, project id: UUID) {
        let type = AppSettings.shared.defaultNewType
        newFileRequest = NewFileRequest(folder: folder.standardizedFileURL, type: type, projectID: id)
    }

    /// Project outline 「Markdown 文档」: creates 「未命名文档.md」 in place and enters editing.
    func newProjectMarkdownNow(in folder: URL, project id: UUID) {
        let dir = folder.standardizedFileURL
        let name = FileNaming.nextDefaultName(in: dir, base: NewItemType.markdown.baseName,
                                              ext: NewItemType.markdown.fileExtension)
        do { try createProjectFile(named: name, in: dir, project: id) } catch {
            errorMessage = L("Couldn’t create: \(error.localizedDescription)", zh: "无法新建：\(error.localizedDescription)")
        }
    }

    /// Creates `name` in a project folder with starter content, selects it in the project and opens editing.
    func createProjectFile(named name: String, in folder: URL, project id: UUID) throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = FileNaming.validate(trimmed) { throw issue }
        let url = folder.appendingPathComponent(trimmed, isDirectory: false).standardizedFileURL
        if FileManager.default.fileExists(atPath: url.path) { throw FileServiceError.alreadyExists(trimmed) }
        try FileOperations.starterContent(for: trimmed).write(to: url, options: .withoutOverwriting)
        noteCreatedForAutoName(url)
        revealNewProjectItem(url, project: id)
        let type = ItemType.forURL(url, isDirectory: false)
        if !type.isBoard, let s = session(for: url), s.canEdit {
            noteCreatedDocument(s)
            beginEditing(s)
        }
    }

    /// Project outline 「新建文件夹」: creates 「未命名文件夹」 in place, selects it and asks for a name.
    func newProjectFolder(in folder: URL, project id: UUID) {
        let dir = folder.standardizedFileURL
        do {
            let name = FileNaming.nextDefaultName(in: dir, base: NewItemKind.folder.baseName, ext: "")
            let url = try FileService.createFolder(named: name, in: dir).standardizedFileURL
            revealNewProjectItem(url, project: id)
            renameTarget = url
        } catch {
            errorMessage = L("Couldn’t create: \(error.localizedDescription)", zh: "无法新建：\(error.localizedDescription)")
        }
    }

    /// Rescans the project, expands the new item's ancestors and selects it.
    private func revealNewProjectItem(_ url: URL, project id: UUID) {
        let m = ProjectModels.shared.model(id, workspace: self)
        m.refresh()
        if case .project(id, _) = location {
            selectInProject(url)
        } else {
            go(.project(id: id, selection: url))
        }
        m.focus(on: url)
    }

    /// 「从项目复制…」: takes the user to a project (or asks to add one).
    func copyFromProjectGuide() {
        if let first = projects.projects.first {
            go(.project(id: first.id, selection: nil))
        } else {
            addProjectWithPanel()
        }
    }

    // MARK: Open / preview

    func openLibraryItem(_ url: URL) {
        if isTrashURL(url) { libraryRoot.quickLookURL = url; return }
        open(url)
    }

    func isTrashURL(_ url: URL) -> Bool { FileService.isAncestor(libraryRoot.store.trash.trashFolder, of: url) }

    func trashEntry(for url: URL) -> TrashEntry? {
        let path = url.standardizedFileURL.path
        return libraryRoot.trashEntries.first {
            libraryRoot.store.trash.storedURL($0).standardizedFileURL.path == path
        }
    }

    // MARK: Metadata

    func togglePin(_ url: URL) {
        guard libraryRoot.contains(url), let item = libraryRoot.item(at: url) else { return }
        libraryRoot.store.updateMeta(item.id) { $0.pinned.toggle() }
    }

    func setAccent(_ accent: Accent?, for url: URL) {
        guard libraryRoot.contains(url), let item = libraryRoot.item(at: url) else { return }
        libraryRoot.store.updateMeta(item.id) { $0.color = accent }
    }

    /// Replaces the tags of a library item (trimmed, de-duplicated, order kept). Tags live in meta.json only.
    func setTags(_ tags: [String], for url: URL) {
        guard libraryRoot.contains(url), let item = libraryRoot.item(at: url) else { return }
        var seen = Set<String>()
        let clean = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "#")) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
        libraryRoot.store.updateMeta(item.id) { $0.tags = clean }
    }

    /// Every tag used in the library, most used first (suggestions in the tag editor).
    var allTags: [String] {
        let _ = libraryRoot.version
        var counts: [String: Int] = [:]
        for meta in libraryRoot.store.metadata.all.values { for t in meta.tags { counts[t, default: 0] += 1 } }
        return counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key.localizedStandardCompare($1.key) == .orderedAscending }
            .map(\.key)
    }

    func setDescription(_ text: String, for folder: URL) {
        let lib = libraryRoot
        let id = folder.standardizedFileURL.path == lib.rootURL.path ? LibraryStore.rootMetaID : lib.item(at: folder)?.id
        guard let id else { return }
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        lib.store.updateMeta(id) { $0.desc = t.isEmpty ? nil : t }
    }

    func folderMeta(_ folder: URL) -> ItemMeta {
        let lib = libraryRoot
        let _ = lib.version
        if folder.standardizedFileURL.path == lib.rootURL.path { return lib.store.metadata.meta(for: LibraryStore.rootMetaID) }
        return lib.item(at: folder)?.meta ?? ItemMeta()
    }

    // MARK: Duplicate

    /// 「复制」: makes a copy next to the item (`a 2.md`), keeping its metadata.
    func duplicateLibraryItem(_ url: URL) {
        let lib = libraryRoot
        guard lib.contains(url), url.standardizedFileURL.path != lib.rootURL.path else { return }
        do {
            let copy = try lib.store.operations.duplicate(url)
            lib.refresh()
            lib.markFresh([copy])
            lib.showToast(L("Created copy “\(copy.lastPathComponent)”", zh: "已创建副本「\(copy.lastPathComponent)」"), action: L("Open", zh: "打开")) { [weak self] in
                self?.open(copy)
            }
        } catch {
            errorMessage = L("Couldn’t copy “\(url.lastPathComponent)”: \(error.localizedDescription)", zh: "无法复制“\(url.lastPathComponent)”：\(error.localizedDescription)")
        }
    }

    // MARK: Rename (inline)

    func beginInlineRename(_ url: URL) {
        libraryRoot.renameError = nil
        libraryRoot.renamingURL = url.standardizedFileURL
    }

    /// Returns false (and sets `renameError`) when the field should stay open.
    @discardableResult
    func commitInlineRename(_ url: URL, to raw: String) -> Bool {
        let lib = libraryRoot
        let name = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if name == url.lastPathComponent { lib.renamingURL = nil; return true }
        if name.isEmpty { lib.renameError = L("Name cannot be empty", zh: "名称不能为空"); return false }
        if name.contains("/") || name.contains(":") { lib.renameError = L("Name cannot contain / or :", zh: "名称不能包含 / 或 :"); return false }
        let dest = url.deletingLastPathComponent().appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: dest.path), dest.path.lowercased() != url.path.lowercased() {
            lib.renameError = L("“\(name)” already exists", zh: "「\(name)」已存在")
            return false
        }
        rename(url, to: name)
        if FileManager.default.fileExists(atPath: dest.path) {
            lib.store.identity.didMove(from: url, to: dest)
            lib.refresh()
        }
        lib.renamingURL = nil
        lib.renameError = nil
        return true
    }

    // MARK: Trash

    /// ⌘⌫ for library items: King trash with undo.
    func trashLibraryItem(_ url: URL) {
        let url = url.standardizedFileURL
        let lib = libraryRoot
        guard url.path != lib.rootURL.path, !isTrashURL(url) else { return }
        for s in sessions where FileService.isAncestor(url, of: s.url) && s.isDirty {
            switch Dialogs.askSaveChanges(fileName: s.displayName, action: "moving it to the Trash") {
            case .save: guard save(s) else { return }
            case .discard: break
            case .cancel: return
            }
        }
        for s in sessions where FileService.isAncestor(url, of: s.url) && s.mediaEditor?.hasChanges == true {
            guard confirmDiscardMedia(s) else { return }
        }
        do {
            let entry = try lib.store.moveToTrash(url)
            for s in sessions where FileService.isAncestor(url, of: s.url) { leaveDocument(s) }
            if case .folder(let current) = location, FileService.isAncestor(url, of: current) {
                navigator.replaceCurrent(.folder(url.deletingLastPathComponent()))
            }
            if let sel = selection, FileService.isAncestor(url, of: sel) { selection = nil }
            library.removeRecent(url)
            saveSession()
            if let entry {
                lib.showToast(L("Moved “\(url.lastPathComponent)” to Trash", zh: "已将「\(url.lastPathComponent)」移到回收站"), action: L("Undo", zh: "撤销")) { [weak self] in
                    self?.restoreFromTrash(entry, quiet: true)
                }
            }
        } catch {
            errorMessage = L("Couldn’t move “\(url.lastPathComponent)” to Trash: \(error.localizedDescription)", zh: "无法将“\(url.lastPathComponent)”移到回收站：\(error.localizedDescription)")
        }
    }

    func restoreFromTrash(_ entry: TrashEntry, quiet: Bool = false) {
        let lib = libraryRoot
        do {
            let url = try lib.store.restore(entry)
            if case .smart(.trash) = location, let sel = selection, isTrashURL(sel) { selection = nil }
            lib.markFresh([url])
            if quiet {
                lib.toast = nil
            } else {
                lib.showToast(L("Restored “\(url.lastPathComponent)”", zh: "已恢复「\(url.lastPathComponent)」"), action: L("View", zh: "查看")) { [weak self] in
                    self?.go(.folder(url.deletingLastPathComponent()))
                    self?.selection = url
                }
            }
        } catch {
            errorMessage = L("Couldn’t restore “\(entry.name)”: \(error.localizedDescription)", zh: "无法恢复“\(entry.name)”：\(error.localizedDescription)")
        }
    }

    func purgeFromTrash(_ entry: TrashEntry) {
        guard Dialogs.confirm(L("Permanently delete “\(entry.name)”?", zh: "永久删除“\(entry.name)”？"), info: L("This cannot be undone.", zh: "此操作无法撤销。"), ok: L("Delete Permanently", zh: "永久删除")) else { return }
        do {
            try libraryRoot.store.trash.purge(entry)
            if let sel = selection, isTrashURL(sel) { selection = nil }
            libraryRoot.refresh()
        } catch {
            errorMessage = L("Couldn’t delete “\(entry.name)”: \(error.localizedDescription)", zh: "无法删除“\(entry.name)”：\(error.localizedDescription)")
        }
    }

    func emptyLibraryTrash() {
        let n = libraryRoot.trashCount
        guard n > 0, Dialogs.confirm(L("Empty Trash?", zh: "清空回收站？"), info: L("This will permanently delete \(n) items. This cannot be undone.", zh: "将永久删除 \(n) 项，此操作无法撤销。"), ok: L("Empty", zh: "清空")) else { return }
        do {
            try libraryRoot.store.trash.emptyAll()
            if let sel = selection, isTrashURL(sel) { selection = nil }
            libraryRoot.refresh()
            libraryRoot.showToast(L("Trash emptied", zh: "回收站已清空"))
        } catch {
            errorMessage = L("Couldn’t empty Trash: \(error.localizedDescription)", zh: "无法清空回收站：\(error.localizedDescription)")
        }
    }

    // MARK: Move / import

    /// Drop handler: library items move, anything from outside (Finder, projects) is copied in.
    func handleDrop(_ urls: [URL], into folder: URL) {
        let folder = folder.standardizedFileURL
        let lib = libraryRoot
        let urls = urls.map(\.standardizedFileURL).filter { $0.path != folder.path && !isTrashURL($0) }
        let inside = urls.filter { lib.contains($0) }
        let outside = urls.filter { !lib.contains($0) }
        if !inside.isEmpty { moveItems(inside, into: folder) }
        if !outside.isEmpty { importItems(outside, into: folder) }
    }

    /// Puts a library folder right before `sibling` (nil = last) in `parent`, moving it there first when it lives elsewhere.
    func placeFolder(_ source: URL, before sibling: URL?, in parent: URL) {
        var url = source.standardizedFileURL
        let parent = parent.standardizedFileURL
        if url.deletingLastPathComponent().standardizedFileURL.path != parent.path {
            guard let moved = moveItems([url], into: parent).first else { return }
            url = moved
        }
        libraryRoot.store.placeFolder(url, before: sibling, in: parent)
    }

    /// Moves library items into `folder` (toast with 撤销). Returns the new URLs of the items that moved.
    @discardableResult
    func moveItems(_ urls: [URL], into folder: URL) -> [URL] {
        let lib = libraryRoot
        var moved: [(from: URL, to: URL)] = []
        for src in urls {
            if src.deletingLastPathComponent().standardizedFileURL.path == folder.path { continue }
            do {
                let dest = try lib.store.move(src, into: folder).standardizedFileURL
                applyRelocation(src, dest)
                moved.append((src, dest))
            } catch {
                lib.showToast(error.localizedDescription)
                return moved.map(\.to)
            }
        }
        guard !moved.isEmpty else { return [] }
        lib.markFresh(moved.map(\.to))
        let what = moved.count == 1 ? "「\(moved[0].to.lastPathComponent)」" : L("\(moved.count) items", zh: "\(moved.count) 项")
        lib.showToast(L("Moved \(what) to “\(folderTitle(folder))”", zh: "已将\(what)移动到「\(folderTitle(folder))」"), action: L("Undo", zh: "撤销")) { [weak self] in
            guard let self else { return }
            for m in moved.reversed() {
                if let back = try? lib.store.move(m.to, into: m.from.deletingLastPathComponent()) {
                    self.applyRelocation(m.to, back.standardizedFileURL)
                }
            }
            lib.toast = nil
        }
        return moved.map(\.to)
    }

    /// Points open documents, history, recents and the selection at a moved item (for a folder, everything in it).
    /// Returns the sessions that moved.
    @discardableResult
    private func applyRelocation(_ old: URL, _ new: URL) -> [DocumentSession] {
        let oldPath = old.standardizedFileURL.path
        let moved = sessions.filter { FileService.isAncestor(old, of: $0.url) }
        for s in moved {
            let rest = s.url.standardizedFileURL.path.dropFirst(oldPath.count)
            s.url = URL(fileURLWithPath: new.standardizedFileURL.path + rest).standardizedFileURL
            s.bookmark = try? s.url.bookmarkData()
        }
        autoNamingDidMove(from: old, to: new)
        navigator.replaceURL(old, with: new)
        library.replaceURL(old, with: new)
        if let sel = selection, sel.standardizedFileURL.path == oldPath { selection = new }
        saveSession()
        return moved
    }

    // MARK: Move in a project (outline drag)

    /// Moves project items into `folder` ("" = the root), with 撤销. A taken name stops the whole move.
    func moveProjectItems(_ rels: [String], into folder: String, project id: UUID) {
        let m = ProjectModels.shared.model(id, workspace: self)
        let steps = ProjectMove.steps(rels, into: folder)
        guard !steps.isEmpty, performProjectMove(steps, in: m) else { return }
        m.revealMoved(steps.map(\.to), in: folder)
        let what = steps.count == 1 ? "「\((steps[0].to as NSString).lastPathComponent)」" : L("\(steps.count) items", zh: "\(steps.count) 项")
        let target = m.item(for: folder)?.name ?? folder
        m.showToast(L("Moved \(what) to “\(target)”", zh: "已将\(what)移动到「\(target)」"), actionTitle: L("Undo", zh: "撤销")) { [weak self, weak m] in
            guard let self, let m else { return }
            // After the toast has closed itself, so a failure message stays visible.
            DispatchQueue.main.async { _ = self.performProjectMove(steps.map(\.reversed), in: m) }
        }
    }

    private func performProjectMove(_ steps: [ProjectMove.Step], in m: ProjectModel) -> Bool {
        guard let root = m.root else { return false }
        do { try ProjectMove.perform(steps, root: root) } catch {
            if case FileOperationError.exists(let name) = error {
                m.showToast(L("Couldn’t move: “\(name)” already exists at the destination", zh: "无法移动：目标位置已有「\(name)」"))
            } else {
                m.showToast(L("Couldn’t move: \(error.localizedDescription)", zh: "无法移动：\(error.localizedDescription)"))
            }
            return false
        }
        var moved: [(from: URL, to: URL)] = []
        for s in steps {
            let old = root.appendingPathComponent(s.from).standardizedFileURL
            let new = root.appendingPathComponent(s.to).standardizedFileURL
            for session in applyRelocation(old, new) { session.contentVersion += 1 }   // relative links resolve anew
            AIAssistant.shared.documentDidMove(from: old, to: new)
            // A project may live inside the library.
            if libraryRoot.contains(old) { libraryRoot.store.identity.didMove(from: old, to: new) }
            moved.append((old, new))
        }
        m.itemsMoved(steps)
        BoardController.filesDidChange(moved.flatMap { [$0.from, $0.to] }, moved: moved)
        return true
    }

    func importItems(_ urls: [URL], into folder: URL) {
        let lib = libraryRoot
        let ops = lib.store.operations
        let title = folderTitle(folder)
        lib.toast = LibraryToast(message: L("Importing into “\(title)”…", zh: "正在导入到「\(title)」…"), progress: 0)
        Task { @MainActor [weak self] in
            do {
                let result = try await ops.importItems(urls, into: folder, progress: { p in
                    Task { @MainActor in lib.toast?.progress = p.fraction }
                })
                lib.store.externalChange()
                lib.markFresh(result.created)
                let n = max(result.fileCount, result.created.count)
                self?.revealImported(result.created, in: folder)
                if result.created.count == 1, let one = result.created.first, !FileService.isDirectory(one) {
                    lib.showToast(L("Imported \(n) files into “\(title)”", zh: "已导入 \(n) 个文件到「\(title)」"), action: L("Open", zh: "打开")) { [weak self] in self?.open(one) }
                } else {
                    lib.showToast(L("Imported \(n) files into “\(title)”", zh: "已导入 \(n) 个文件到「\(title)」"))
                }
            } catch {
                lib.showToast(L("Import failed: \(error.localizedDescription)", zh: "导入失败：\(error.localizedDescription)"))
            }
        }
    }

    /// After an import, shows the target folder (navigating there if needed) with the first new item selected.
    private func revealImported(_ created: [URL], in folder: URL) {
        let folder = folder.standardizedFileURL
        if location.standardized != .folder(folder) { go(.folder(folder)) }
        guard case .folder(let here) = location, here.path == folder.path else { return }
        if let first = created.first { selection = first.standardizedFileURL }
    }

    /// 「导入文件…」 through the open panel (copies into `folder`).
    func importWithPanel(into folder: URL) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("Import", zh: "导入")
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        importItems(panel.urls, into: folder)
    }
}

/// Loads file URLs from drop providers and hands them over on the main actor.
func loadDroppedURLs(_ providers: [NSItemProvider], _ completion: @escaping @MainActor ([URL]) -> Void) -> Bool {
    let relevant = providers.filter { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }
    guard !relevant.isEmpty else { return false }
    let group = DispatchGroup()
    let box = URLBox()
    for p in relevant {
        group.enter()
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            if let url { box.append(url) }
            group.leave()
        }
    }
    group.notify(queue: .main) {
        let urls = box.urls
        MainActor.assumeIsolated { completion(urls) }
    }
    return true
}

private final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [URL] = []
    func append(_ u: URL) { lock.lock(); storage.append(u); lock.unlock() }
    var urls: [URL] { lock.lock(); defer { lock.unlock() }; return storage }
}
