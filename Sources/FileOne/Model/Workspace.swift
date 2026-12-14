import AppKit
import Observation
import FileOneCore

/// Window state: tabs, link history, panels, file navigation and file operations.
@MainActor @Observable
final class Workspace {
    static let shared = Workspace()

    let settings = AppSettings.shared
    let library = Library()
    let fileTree = FileTreeModel()

    private(set) var tabs: [DocumentSession] = []
    private(set) var activeID: UUID?
    private(set) var history = LinkHistory()

    // Panel state for this window. Files always starts hidden.
    var filesVisible = false
    var sidebarTemporarilyShown = false
    var isReading = false

    // Sheets and alerts.
    var showNewFile = false
    var renameTarget: URL?
    var errorMessage: String?
    var missingFromSession: [FileReference] = []

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var monitorTimer: Timer?
    @ObservationIgnored private var enteredNativeFullScreen = false
    @ObservationIgnored var closeConfirmed = false

    var active: DocumentSession? { tabs.first { $0.id == activeID } }

    private init() {
        DocumentSession.autosaveHandler = { [weak self] s in
            guard let self, self.tabs.contains(where: { $0.id == s.id }) else { return }
            self.keepOpen(s)
            self.save(s)
        }
        restoreSession()
        if let id = library.selectedProjectID, let p = library.projects.first(where: { $0.id == id }), p.ref.exists,
           active == nil {
            fileTree.setRoot(p.ref.url)
        }
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDiskChanges() }
        }
    }

    // MARK: Opening

    /// The single open flow used by Finder, Files, Recents, path menus, links and history.
    @discardableResult
    func open(_ url: URL, at location: PendingLocation? = nil, noteRecent: Bool = true) -> DocumentSession? {
        let url = url.standardizedFileURL
        if FileService.isDirectory(url) {
            library.addProject(url)
            fileTree.setRoot(url)
            filesVisible = true
            return nil
        }
        if let existing = session(for: url) {
            activate(existing, noteRecent: noteRecent)
            if let location { existing.pendingLocation = location }
            return existing
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = FileServiceError.notFound(url).localizedDescription
            return nil
        }
        let s = DocumentSession(url: url)
        s.load()
        s.pendingLocation = location
        tabs.append(s)
        activate(s, noteRecent: noteRecent)
        saveSession()
        return s
    }

    func session(for url: URL) -> DocumentSession? {
        let path = url.standardizedFileURL.path
        return tabs.first { $0.url.path == path }
    }

    func activate(_ s: DocumentSession, noteRecent: Bool = true) {
        activeID = s.id
        // Previews don't reorder Recents; keeping the tab open does.
        if noteRecent && !s.isPreview { library.noteOpened(s.url) }
        reveal(s.url)
        saveSession()
    }

    // MARK: Preview tabs

    /// Opens a file from a list click: a single click previews it, a double click keeps it open.
    func openFromList(_ url: URL, keep: Bool? = nil) {
        let double = (NSApp.currentEvent?.clickCount ?? 1) >= 2
        if keep ?? double {
            if let s = open(url) { keepOpen(s) }
        } else {
            openPreview(url)
        }
    }

    /// Shows the file in the single preview tab, replacing the previous preview if it has no edits.
    @discardableResult
    func openPreview(_ url: URL) -> DocumentSession? {
        let url = url.standardizedFileURL
        if FileService.isDirectory(url) { return open(url) }
        if let existing = session(for: url) {
            activate(existing)
            return existing
        }
        guard FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = FileServiceError.notFound(url).localizedDescription
            return nil
        }
        let s = DocumentSession(url: url)
        s.isPreview = true
        s.load()
        if let i = tabs.firstIndex(where: { $0.isPreview && !$0.isDirty && !$0.isManualEditing }) {
            WebViewStore.shared.remove(tabs[i].id)
            tabs[i] = s
        } else {
            tabs.append(s)
        }
        activate(s)
        saveSession()
        return s
    }

    /// Turns a preview tab into a regular tab and moves the file to the top of Recents.
    func keepOpen(_ s: DocumentSession) {
        guard s.isPreview else { return }
        s.isPreview = false
        library.noteOpened(s.url)
        saveSession()
    }

    /// Reveals a file in Files, rooted at its project when it belongs to one.
    func reveal(_ url: URL) {
        fileTree.reveal(url, preferredRoot: projectRoot(containing: url))
    }

    /// The project folder containing `url`: the selected project first, otherwise the deepest match.
    func projectRoot(containing url: URL) -> URL? {
        let candidates = library.projects.filter { $0.ref.exists && FileService.isAncestor($0.ref.url, of: url) }
        if let id = library.selectedProjectID, let selected = candidates.first(where: { $0.id == id }) {
            return selected.ref.url
        }
        return candidates.max { $0.ref.path.count < $1.ref.path.count }?.ref.url
    }

    /// Closes every tab except `keep`, asking about unsaved changes. Stops if the user cancels.
    func closeOthers(keeping keep: DocumentSession) {
        for s in tabs where s.id != keep.id {
            if !close(s) { break }
        }
        if tabs.contains(where: { $0.id == keep.id }) { activate(keep, noteRecent: false) }
    }

    func showOpenPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.message = "Choose files to open, or a folder to add as a project."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls { open(url) }
    }

    func addProjectWithPanel() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "Add Project"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        addProject(url)
    }

    /// Adds a folder to Projects (or selects it if already there) and browses it in Files.
    func addProject(_ url: URL) {
        library.addProject(url)
        fileTree.setRoot(url)
        filesVisible = true
    }

    func selectProject(_ project: ProjectRecord) {
        var ref = project.ref
        guard let url = ref.resolve() else {
            relocateProject(project)
            return
        }
        if ref != project.ref { library.relocateProject(project.id, to: url) }
        library.selectedProjectID = project.id
        library.save()
        fileTree.setRoot(url)
        filesVisible = true
    }

    func relocateProject(_ project: ProjectRecord) {
        let alert = NSAlert()
        alert.messageText = "“\(project.name)” can't be found"
        alert.informativeText = "The folder at \(project.ref.path) was moved, renamed or deleted."
        alert.addButton(withTitle: "Locate…")
        alert.addButton(withTitle: "Remove Project")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.prompt = "Locate"
            if panel.runModal() == .OK, let url = panel.url {
                library.relocateProject(project.id, to: url)
                library.selectedProjectID = project.id
                fileTree.setRoot(url)
            }
        case .alertSecondButtonReturn:
            library.removeProject(project.id)
        default: break
        }
    }

    func openRecent(_ record: RecentRecord, keep: Bool? = nil) {
        var ref = record.ref
        if let url = ref.resolve() {
            if ref != record.ref { library.relocateRecent(record.ref.path, to: url) }
            openFromList(url, keep: keep)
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

    func locateMissingSessionFile(_ ref: FileReference) {
        relocateMissingFile(path: ref.path) { [weak self] url in
            self?.missingFromSession.removeAll { $0 == ref }
            self?.open(url)
        } onRemove: { [weak self] in
            self?.missingFromSession.removeAll { $0 == ref }
            self?.library.removeRecent(ref.url)
        }
    }

    // MARK: Tabs

    func selectNextTab(_ delta: Int) {
        guard let i = tabs.firstIndex(where: { $0.id == activeID }), !tabs.isEmpty else { return }
        activate(tabs[(i + delta + tabs.count) % tabs.count])
    }

    /// Closes a tab, asking about unsaved changes first. Returns false when cancelled.
    @discardableResult
    func close(_ s: DocumentSession, force: Bool = false) -> Bool {
        if !force, s.isDirty, s.autosaves, s.conflict == nil, save(s) {
            // Live tabs flush their pending autosave instead of asking.
        } else if !force, s.isDirty {
            switch Dialogs.askSaveChanges(fileName: s.displayName) {
            case .save: guard save(s) else { return false }
            case .discard: break
            case .cancel: return false
            }
        }
        guard let i = tabs.firstIndex(where: { $0.id == s.id }) else { return true }
        tabs.remove(at: i)
        WebViewStore.shared.remove(s.id)
        MarkdownEditorStore.shared.remove(s.id)
        if activeID == s.id {
            if tabs.indices.contains(i) { activate(tabs[i], noteRecent: false) }
            else if let last = tabs.last { activate(last, noteRecent: false) }
            else { activeID = nil }
        }
        // The Files selection mirrors the active tab; with nothing open there is nothing to mark.
        if tabs.isEmpty { fileTree.selectedURL = nil }
        if tabs.isEmpty && isReading { exitReading() }
        saveSession()
        return true
    }

    func closeActiveTabOrWindow() {
        if let active { close(active) } else { window?.performClose(nil) }
    }

    /// Resolves every dirty tab before the window closes or the app quits.
    func confirmCloseAll() -> Bool {
        if closeConfirmed { return true }
        for s in tabs where s.isDirty && s.autosaves && s.conflict == nil { save(s) }
        let dirty = tabs.filter(\.isDirty)
        if dirty.isEmpty { closeConfirmed = true; return true }
        let choice = dirty.count == 1
            ? Dialogs.askSaveChanges(fileName: dirty[0].displayName)
            : Dialogs.askSaveChanges(count: dirty.count)
        switch choice {
        case .cancel: return false
        case .discard: closeConfirmed = true; return true
        case .save:
            for s in dirty { if !save(s) { return false } }
            closeConfirmed = true
            return true
        }
    }

    // MARK: Editing and saving

    func beginEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, !s.isEditing else { return }
        keepOpen(s)
        // A fresh editor always starts from the current text.
        MarkdownEditorStore.shared.remove(s.id)
        s.beginEditing()
    }

    /// Toggles editing for ⌘E and the toolbar: Markdown and HTML finish (saving), JSON cancels.
    func toggleEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, !s.isLive else { return }
        if !s.isEditing { beginEditing(s) } else if s.editsInPlace { finishEditing(s) } else { cancelEditing(s) }
    }

    /// Leaves in-place editing of Markdown or HTML: takes the latest content from the page,
    /// saves it, and returns to the rendered view.
    func finishEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, s.isEditing, s.editsInPlace else { return }
        let complete: @MainActor (String?, String?) -> Void = { [weak self] latest, anchor in
            guard let self, s.isEditing else { return }
            if let latest { s.draft = latest }
            // The preview reopens at the block the editor was showing.
            if let anchor { s.pendingLocation = .block(anchor) }
            if s.isDirty, !self.save(s) { return }   // stays in editing with the error banner
            s.mode = .view
            s.draft = nil
            s.refreshDerived()
            s.contentVersion += 1
            MarkdownEditorStore.shared.remove(s.id)
        }
        if s.kind == .markdown {
            if let editor = MarkdownEditorStore.shared.existing(s.id) { editor.currentMarkdown(complete) } else { complete(nil, nil) }
        } else {
            WebViewStore.shared.view(for: s).collectHTMLEdits { html in complete(html ?? s.draft, nil) }
        }
    }

    func cancelEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, s.isManualEditing else { return }
        if s.isDirty, !Dialogs.confirm("Discard changes to “\(s.displayName)”?",
                                       info: "Your edits since the last save will be lost.", ok: "Discard") {
            return
        }
        s.discardEditing()
    }

    /// Saves the draft. On failure the draft and edit mode are kept. Returns true on success.
    @discardableResult
    func save(_ s: DocumentSession? = nil, force: Bool = false) -> Bool {
        guard let s = s ?? active, let draft = s.draft, var decoded = s.decoded else { return true }
        decoded.text = draft
        do {
            let date = try FileService.write(decoded, to: s.url, expectedDate: s.diskModificationDate, force: force)
            s.decoded = decoded
            s.diskModificationDate = date
            s.fileSize = FileService.attributes(s.url)?.size ?? s.fileSize
            s.saveError = nil
            s.conflict = nil
            s.bookmark = try? s.url.bookmarkData()
            if s.autosaves {
                // Stay in the editor; the draft now matches disk. Keep the editor (and its
                // cursor and undo stack) by not bumping contentVersion.
                s.draft = decoded.text
                return true
            }
            s.draft = nil
            s.mode = .view
            s.refreshDerived()
            s.contentVersion += 1
            return true
        } catch FileServiceError.changedOnDisk {
            return resolveSaveConflict(s)
        } catch FileServiceError.notFound {
            s.conflict = .missing
            return resolveSaveConflict(s)
        } catch {
            s.saveError = "Couldn't save “\(s.displayName)”: \(error.localizedDescription)"
            return false
        }
    }

    private func resolveSaveConflict(_ s: DocumentSession) -> Bool {
        let missing = s.conflict == .missing || !FileManager.default.fileExists(atPath: s.url.path)
        let alert = NSAlert()
        alert.messageText = missing ? "“\(s.displayName)” no longer exists on disk"
                                    : "“\(s.displayName)” was changed by another application"
        alert.informativeText = missing
            ? "You can recreate it at the original location or save your edits somewhere else."
            : "Overwrite the changes on disk, save your edits as a new file, or keep editing."
        alert.addButton(withTitle: missing ? "Recreate" : "Overwrite")
        alert.addButton(withTitle: "Save As…")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return save(s, force: true)
        case .alertSecondButtonReturn: return saveAs(s)
        default:
            s.saveError = missing ? "The file is missing on disk. Your edits are kept."
                                  : "The file changed on disk. Your edits are kept."
            return false
        }
    }

    @discardableResult
    func saveAs(_ s: DocumentSession) -> Bool {
        guard let draft = s.draft ?? s.decoded?.text, var decoded = s.decoded else { return false }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = s.displayName
        panel.directoryURL = s.url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return false }
        decoded.text = draft
        do {
            _ = try FileService.write(decoded, to: dest, expectedDate: nil, force: true)
            // The tab now refers to the new file.
            let old = s.url
            s.url = dest.standardizedFileURL
            s.draft = nil
            s.mode = .view
            s.load()
            history.replaceURL(old, with: s.url)
            library.noteOpened(s.url)
            fileTree.refresh()
            saveSession()
            return true
        } catch {
            s.saveError = "Couldn't save “\(dest.lastPathComponent)”: \(error.localizedDescription)"
            return false
        }
    }

    func reloadFromDisk(_ s: DocumentSession) {
        if s.isDirty, !Dialogs.confirm("Reload “\(s.displayName)” from disk?",
                                       info: "Your unsaved edits will be replaced by the version on disk.", ok: "Reload") {
            return
        }
        s.draft = nil
        s.mode = .view
        MarkdownEditorStore.shared.remove(s.id)
        s.load()
    }

    func keepDraftAfterConflict(_ s: DocumentSession) {
        // Adopt the disk version as the new baseline but keep the draft untouched.
        if let snapshot = try? FileService.load(s.url) {
            let draft = s.draft
            s.apply(snapshot)
            s.draft = draft
        } else {
            s.conflict = nil
        }
    }

    /// Polls open files for external changes, moves and deletions.
    func checkDiskChanges() {
        for s in tabs {
            guard let attrs = FileService.attributes(s.url) else {
                // Try to follow a move through the bookmark.
                if let bookmark = s.bookmark {
                    var stale = false
                    if let moved = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], relativeTo: nil,
                                            bookmarkDataIsStale: &stale),
                       moved.standardizedFileURL.path != s.url.path,
                       FileManager.default.fileExists(atPath: moved.path), !moved.path.contains("/.Trash/") {
                        applyMove(s, to: moved.standardizedFileURL)
                        continue
                    }
                }
                if s.conflict != .missing { s.conflict = .missing }
                continue
            }
            if s.conflict == .missing { s.conflict = nil }
            guard let date = attrs.date, let known = s.diskModificationDate,
                  abs(date.timeIntervalSince(known)) > 0.0005 else { continue }
            if s.isDirty || s.isManualEditing {
                if s.conflict != .changedOnDisk { s.conflict = .changedOnDisk }
            } else {
                s.load()
            }
        }
    }

    private func applyMove(_ s: DocumentSession, to url: URL) {
        let old = s.url
        s.url = url
        s.kind = FileKind.forURL(url)
        s.conflict = nil
        history.replaceURL(old, with: url)
        library.replaceURL(old, with: url)
        if activeID == s.id { reveal(url) }
        saveSession()
    }

    // MARK: Links and history

    /// Routes a link clicked inside Markdown or HTML.
    func followLink(_ target: URL, from s: DocumentSession) {
        guard target.isFileURL else {
            NSWorkspace.shared.open(target)
            return
        }
        let anchor = target.fragment.flatMap { $0.removingPercentEncoding ?? $0 }
        let path = URL(fileURLWithPath: target.path).standardizedFileURL
        let source = s.currentLocation
        if path.path == s.url.path {
            guard let anchor, !anchor.isEmpty else { return }
            history.follow(from: source, to: DocumentLocation(url: s.url, anchor: anchor))
            s.pendingLocation = .anchor(anchor)
            return
        }
        if FileService.isDirectory(path) {
            fileTree.setRoot(path)
            filesVisible = true
            return
        }
        guard FileManager.default.fileExists(atPath: path.path) else {
            errorMessage = FileServiceError.notFound(path).localizedDescription
            return
        }
        history.follow(from: source, to: DocumentLocation(url: path, anchor: anchor))
        open(path, at: anchor.map { .anchor($0) } ?? .top)
    }

    var canGoBack: Bool { history.canGoBack }
    var canGoForward: Bool { history.canGoForward }

    func goBack() {
        if let loc = history.goBack(current: active?.currentLocation) { navigate(to: loc) }
    }

    func goForward() {
        if let loc = history.goForward(current: active?.currentLocation) { navigate(to: loc) }
    }

    private func navigate(to loc: DocumentLocation) {
        let pending: PendingLocation
        if let anchor = loc.anchor, loc.scrollY == 0 { pending = .anchor(anchor) } else { pending = .scroll(loc.scrollY) }
        if open(loc.url, at: pending) == nil, session(for: loc.url) == nil {
            // The file is unreachable: stay on the current page; errorMessage explains why.
        }
    }

    // MARK: File operations

    func createFile(named name: String, in directory: URL) throws {
        if let issue = FileNaming.validate(name) { throw issue }
        let url = try FileService.createEmptyFile(named: name.trimmingCharacters(in: .whitespacesAndNewlines), in: directory)
        if let s = open(url), s.canEdit { s.beginEditing() }
        fileTree.refresh()
    }

    func rename(_ url: URL, to newName: String) {
        let name = newName.trimmingCharacters(in: .whitespacesAndNewlines)
        if let issue = FileNaming.validate(name) { errorMessage = issue.localizedDescription; return }
        do {
            let dest = try FileService.rename(url, to: name).standardizedFileURL
            if let s = session(for: url) {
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
            history.replaceURL(url, with: dest)
            library.replaceURL(url, with: dest)
            if fileTree.selectedURL?.path == url.standardizedFileURL.path { fileTree.selectedURL = dest }
            fileTree.refresh()
            saveSession()
        } catch {
            errorMessage = "Couldn't rename “\(url.lastPathComponent)”: \(error.localizedDescription)"
        }
    }

    func moveToTrash(_ url: URL) {
        if let s = session(for: url), s.isDirty {
            switch Dialogs.askSaveChanges(fileName: s.displayName, action: "moving it to the Trash") {
            case .save: guard save(s) else { return }
            case .discard: break
            case .cancel: return
            }
        }
        do {
            try FileService.trash(url)
            if let s = session(for: url) { close(s, force: true) }
            library.removeRecent(url)
            fileTree.refresh()
        } catch {
            errorMessage = "Couldn't move “\(url.lastPathComponent)” to the Trash: \(error.localizedDescription)"
        }
    }

    // MARK: Zoom

    func setZoom(_ value: Double, for s: DocumentSession? = nil) {
        guard let s = s ?? active else { return }
        s.zoom = min(max(value, 0.8), 1.5)
    }

    func stepZoom(_ delta: Double) {
        guard let s = active else { return }
        setZoom((s.zoom * 10).rounded() / 10 + delta, for: s)
    }

    // MARK: Reading mode

    func enterReading() {
        guard active != nil, !isReading else { return }
        isReading = true
        if let window, !window.styleMask.contains(.fullScreen) {
            enteredNativeFullScreen = true
            window.toggleFullScreen(nil)
        }
    }

    func exitReading() {
        guard isReading else { return }
        isReading = false
        if enteredNativeFullScreen, let window, window.styleMask.contains(.fullScreen) {
            window.toggleFullScreen(nil)
        }
        enteredNativeFullScreen = false
    }

    func windowDidExitFullScreen() {
        enteredNativeFullScreen = false
        if isReading { isReading = false }
    }

    // MARK: Session persistence

    func saveSession() {
        let state = SessionState(tabs: tabs.map { FileReference(url: $0.url) }, activePath: active?.url.path)
        library.saveSession(state)
    }

    private func restoreSession() {
        let state = library.loadSession()
        var activeSession: DocumentSession?
        for var ref in state.tabs {
            guard let url = ref.resolve() else { missingFromSession.append(ref); continue }
            let s = DocumentSession(url: url)
            s.load()
            tabs.append(s)
            if ref.path == state.activePath || url.path == state.activePath { activeSession = s }
        }
        if let s = activeSession ?? tabs.first {
            activeID = s.id
            reveal(s.url)
        }
    }
}

enum SaveChoice { case save, discard, cancel }

enum Dialogs {
    @MainActor
    static func askSaveChanges(fileName: String, action: String = "closing") -> SaveChoice {
        let alert = NSAlert()
        alert.messageText = "Save changes to “\(fileName)” before \(action)?"
        alert.informativeText = "Your changes will be lost if you don't save them."
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    @MainActor
    static func askSaveChanges(count: Int) -> SaveChoice {
        let alert = NSAlert()
        alert.messageText = "You have unsaved changes in \(count) files."
        alert.informativeText = "Save them before closing?"
        alert.addButton(withTitle: "Save All")
        alert.addButton(withTitle: "Discard Changes")
        alert.addButton(withTitle: "Cancel")
        switch alert.runModal() {
        case .alertFirstButtonReturn: return .save
        case .alertSecondButtonReturn: return .discard
        default: return .cancel
        }
    }

    @MainActor
    static func confirm(_ message: String, info: String, ok: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = message
        alert.informativeText = info
        alert.addButton(withTitle: ok)
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }
}
