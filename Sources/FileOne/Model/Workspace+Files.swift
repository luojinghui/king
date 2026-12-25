import AppKit
import FileOneCore
import KingServices

/// Open panels, projects, recents, and file operations.
extension Workspace {
    // MARK: Opening

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = L("Choose a file to open. Choosing a folder adds it as a project.", zh: "选择要打开的文件；选择文件夹会把它添加为项目")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        open(url)
    }

    func openRecent(_ record: RecentRecord) {
        var ref = record.ref
        if let url = ref.resolve() {
            if ref != record.ref { library.relocateRecent(record.ref.path, to: url) }
            open(url)
        } else {
            relocateMissingFile(path: record.ref.path) { [weak self] url in
                self?.library.relocateRecent(record.ref.path, to: url)
                self?.open(url)
            } onRemove: { [weak self] in
                self?.library.removeRecent(record.ref.url)
            }
        }
    }

    private func relocateMissingFile(path: String, onLocate: @escaping (URL) -> Void, onRemove: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = "“\((path as NSString).lastPathComponent)” can't be found"
        alert.informativeText = "The file at \(path) was moved, renamed or deleted."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Remove from List")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = false
            panel.prompt = "Locate"
            panel.directoryURL = URL(fileURLWithPath: (path as NSString).deletingLastPathComponent)
            if panel.runModal() == .OK, let url = panel.url { onLocate(url) }
        case .alertSecondButtonReturn:
            onRemove()
        default: break
        }
    }

    // MARK: Projects

    func addProjectWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = L("Add Project", zh: "添加项目")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let record = projects.add(url)
        go(.project(id: record.id, selection: nil))
    }

    /// Re-authorizes or relocates a project root (system picker preselecting the old path).
    func relocateProject(_ project: ProjectRecord) {
        ProjectActions.reauthorize(project, workspace: self)
    }

    /// Renames a project's display name (the folder on disk is untouched).
    func renameProject(_ id: UUID, to name: String) {
        let v = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !v.isEmpty else { return }
        projects.update(id) { $0.name = v }
    }

    /// 「移除项目」: asks first; only removes the project from King, never the files on disk.
    func confirmRemoveProject(_ project: Project) {
        let alert = NSAlert()
        alert.messageText = L("Remove project \"\(project.name)\"?", zh: "移除项目“\(project.name)”？")
        alert.informativeText = L("This only removes the project from King. The folder and files on disk will not be deleted.", zh: "只会从 King 中移除这个项目，磁盘上的文件夹和文件不会被删除。")
        alert.addButton(withTitle: L("Remove", zh: "移除"))
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { removeProject(project.id) }
    }

    /// Project file / folder 「删除」: confirms, then moves it to the system Trash (recoverable there).
    func confirmTrashProjectItem(_ url: URL) {
        let alert = NSAlert()
        alert.messageText = L("Move \"\(url.lastPathComponent)\" to Trash?", zh: "将“\(url.lastPathComponent)”移到废纸篓？")
        alert.informativeText = L("This is a real file in the project folder. You can restore it from the system Trash.", zh: "这是项目目录中的真实文件，可以在系统废纸篓中恢复。")
        alert.addButton(withTitle: L("Move to Trash", zh: "移到废纸篓"))
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        alert.buttons.first?.hasDestructiveAction = true
        if alert.runModal() == .alertFirstButtonReturn { moveToTrash(url) }
    }

    func removeProject(_ id: UUID) {
        projects.remove(id)
        ProjectModels.shared.drop(id)
        if case .project(let current, _) = location, current == id { go(.folder(libraryRoot.rootURL)) }
    }

    // MARK: Creating

    /// Copies files chosen in an open panel into `folder`.
    func importFiles(into folder: URL? = nil) {
        let dir = writableFolder(folder)
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = L("Import", zh: "导入")
        guard panel.runModal() == .OK else { return }
        for src in panel.urls {
            let ext = src.pathExtension
            let base = src.deletingPathExtension().lastPathComponent
            let dest = dir.appendingPathComponent(FileService.uniqueName(base, ext: ext, in: dir))
            do { try FileManager.default.copyItem(at: src, to: dest) } catch {
                errorMessage = L("Could not import \"\(src.lastPathComponent)\": \(error.localizedDescription)", zh: "无法导入“\(src.lastPathComponent)”：\(error.localizedDescription)")
            }
        }
        libraryRoot.refresh()
    }

    /// Project folders are read-only in structure: new items go to the library instead.
    private func writableFolder(_ folder: URL?) -> URL {
        let dir = folder ?? currentFolder
        if projectContaining(dir) != nil && !libraryRoot.contains(dir) { return libraryRoot.rootURL }
        return dir
    }

    // MARK: Rename and trash

    func rename(_ url: URL, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = FileNaming.validate(name) { errorMessage = issue.localizedDescription; return }
        // A name the user chose is kept: the document no longer names itself after its content.
        if name != url.lastPathComponent { stopAutoNaming(url) }
        performRename(url, to: name, automatic: false)
    }

    /// Renames on disk and moves every reference along. `automatic` (self-naming documents) keeps
    /// the open editor as is: same kind, no reload, so cursor and undo survive.
    @discardableResult
    func performRename(_ url: URL, to name: String, automatic: Bool) -> URL? {
        do {
            let dest = try FileService.rename(url, to: name).standardizedFileURL
            if let s = session(for: url), automatic {
                s.url = dest
                s.bookmark = try? dest.bookmarkData()
            } else if let s = session(for: url) {
                let oldKind = s.kind
                s.url = dest
                s.bookmark = try? dest.bookmarkData()
                if FileKind.forURL(dest) != oldKind {
                    // A new extension may change the viewer; reload from disk while keeping the draft.
                    let draft = s.draft
                    let wasEditing = s.isEditing
                    s.load()
                    if s.canEdit, wasEditing { s.mode = .edit; s.draft = draft } else if !s.isLive { s.mode = .view; s.draft = nil }
                    WebViewStore.shared.remove(s.id)
                } else {
                    s.contentVersion += 1
                }
            }
            AIAssistant.shared.documentDidMove(from: url, to: dest)
            navigator.replaceURL(url, with: dest)
            library.replaceURL(url, with: dest)
            if let sel = selection, sel.path == url.standardizedFileURL.path { selection = dest }
            if treeExpanded.remove(url.standardizedFileURL.path) != nil { treeExpanded.insert(dest.path) }
            // Keep the item's id (and with it pin / colour / tags) across the rename.
            if libraryRoot.contains(url) { libraryRoot.store.identity.didMove(from: url, to: dest) }
            libraryRoot.refresh()
            if case .project(let id, _) = location { ProjectModels.shared.model(id, workspace: self).refresh() }
            BoardController.filesDidChange([url, dest], moved: [(url, dest)])
            saveSession()
            return dest
        } catch {
            if !automatic { errorMessage = L("Could not rename \"\(url.lastPathComponent)\": \(error.localizedDescription)", zh: "无法重命名“\(url.lastPathComponent)”：\(error.localizedDescription)") }
            return nil
        }
    }

    func moveToTrash(_ url: URL) {
        let url = url.standardizedFileURL
        if libraryRoot.contains(url) { trashLibraryItem(url); return }   // King trash with undo (spec 02 §7)
        if let s = session(for: url), s.isDirty {
            switch Dialogs.askSaveChanges(fileName: s.displayName, action: "moving it to the Trash") {
            case .save: guard save(s) else { return }
            case .discard: break
            case .cancel: return
            }
        }
        if let s = session(for: url), s.mediaEditor?.hasChanges == true, !confirmDiscardMedia(s) { return }
        do {
            try FileService.trash(url)
            for s in sessions where FileService.isAncestor(url, of: s.url) { leaveDocument(s) }
            if case .folder(let current) = location, FileService.isAncestor(url, of: current) {
                navigator.replaceCurrent(.folder(url.deletingLastPathComponent()))
            }
            if selection?.path == url.path { selection = nil }
            if case .project(let id, let sel) = location {
                if let sel, FileService.isAncestor(url, of: sel) { navigator.replaceCurrent(.project(id: id, selection: nil)) }
                ProjectModels.shared.model(id, workspace: self).refresh()
            }
            library.removeRecent(url)
            libraryRoot.refresh()
            saveSession()
        } catch {
            errorMessage = L("Could not move \"\(url.lastPathComponent)\" to Trash: \(error.localizedDescription)", zh: "无法将“\(url.lastPathComponent)”移到废纸篓：\(error.localizedDescription)")
        }
    }

    /// The file or folder that path commands (copy path, reveal, rename, trash) act on.
    var commandTarget: URL? {
        switch location {
        case .document(let url): return url
        case .folder(let url): return selection ?? url
        case .project(let id, let sel): return sel ?? project(id)?.ref.url
        case .smart: return selection
        case .browse, .agent, .agents: return nil
        }
    }
}
