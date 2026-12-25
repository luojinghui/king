import AppKit
import Observation
import FileOneCore
import KingServices

enum GalleryLayout: String, Hashable { case grid, list }

enum GallerySort: String, CaseIterable, Hashable {
    case modified, name, created, manual

    var title: String {
        switch self {
        case .modified: return L("Date Modified", zh: "修改时间")
        case .name: return L("Name", zh: "名称")
        case .created: return L("Date Created", zh: "创建时间")
        case .manual: return L("Manual", zh: "手动")
        }
    }
}

/// Window state: location and history, the active document, panels, and the document session
/// cache. One document is shown at a time; recently visited sessions stay cached so going back
/// restores drafts, editors and scroll positions.
@MainActor @Observable
final class Workspace {
    static let shared = Workspace()
    /// Clean sessions kept around for back / forward. Dirty or editing sessions are never evicted.
    static let sessionCacheLimit = 8

    let settings = AppSettings.shared
    let library = Library()
    /// Mounted projects (spec 03), persisted in Application Support/King.
    let projects = ProjectStore()
    let libraryRoot = KingLibrary()
    let navigator = Navigator()
    let find = FindController()
    /// Built-in browser pages (sidebar 「浏览」).
    let browser = BrowserStore()

    /// Cached document sessions, most recently used first.
    private(set) var sessions: [DocumentSession] = []

    // Panels.
    var sidebarTemporarilyShown = false
    private(set) var isFocusMode = false
    var focusOutlineVisible = true
    var isNativeFullScreen = false
    /// Focus mode put the window into macOS full screen, so leaving focus mode takes it out again.
    @ObservationIgnored var focusOwnsFullScreen = false
    var showQuickOpen = false
    var inspectorTab: InspectorTab = .outline
    /// Selected item in a folder or smart view (not history).
    var selection: URL?
    /// Expanded folders in the sidebar tree (paths).
    var treeExpanded: Set<String> = []
    var galleryLayout: GalleryLayout = .grid
    var gallerySort: GallerySort = .modified
    var pinnedFirst = true
    /// Scroll offset of the gallery on screen, and the one to restore when a gallery is entered.
    @ObservationIgnored var galleryScrollY: Double = 0
    @ObservationIgnored private(set) var galleryScrollTarget: Double = 0

    // Sheets and alerts.
    var newFileRequest: NewFileRequest?
    var renameTarget: URL?
    /// Project whose display name is being edited (sidebar 「重命名…」).
    var projectRenameTarget: UUID?
    var errorMessage: String?

    @ObservationIgnored weak var window: NSWindow?
    @ObservationIgnored private var monitorTimer: Timer?
    @ObservationIgnored var closeConfirmed = false

    private init() {
        DocumentSession.autosaveHandler = { [weak self] s in
            guard let self, self.sessions.contains(where: { $0 === s }) else { return }
            // An agent is writing this file, or already changed it: its version wins (the reload keeps a backup).
            if AIAssistant.shared.isAgentWriting(s.url) { return }
            if AIAssistant.shared.isBusy, let date = FileService.attributes(s.url)?.date, let known = s.diskModificationDate,
               abs(date.timeIntervalSince(known)) > 0.0005 {
                self.checkDiskChanges()
                return
            }
            self.save(s)
        }
        find.resolveTarget = { [weak self] in self?.documentFindTarget() }
        migrateLegacyProjects()
        restoreSession()
        monitorTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.checkDiskChanges() }
        }
    }

    // MARK: Current state

    var location: Location { navigator.location ?? .folder(libraryRoot.rootURL) }

    /// The file whose session is on screen: the document, or the file selected in a project.
    var activeDocumentURL: URL? {
        switch location {
        case .document(let url): return url
        case .project(_, let sel?) where !FileService.isDirectory(sel): return sel
        default: return nil
        }
    }

    var active: DocumentSession? { activeDocumentURL.flatMap(session(for:)) }

    /// Folder that new items go into: the current folder, or the current document's folder.
    var currentFolder: URL {
        switch location {
        case .folder(let url): return url
        case .document(let url): return url.deletingLastPathComponent()
        case .project(_, let sel?): return FileService.isDirectory(sel) ? sel : sel.deletingLastPathComponent()
        default: return libraryRoot.rootURL
        }
    }

    func project(_ id: UUID) -> ProjectRecord? { projects.project(id) }

    /// The project folder containing `url`, preferring the deepest match.
    func projectContaining(_ url: URL) -> ProjectRecord? {
        projects.projects.filter { FileService.isAncestor($0.rootURL, of: url) }
            .max { $0.path.count < $1.path.count }
    }

    // MARK: Navigation

    var canGoBack: Bool { navigator.canGoBack }
    var canGoForward: Bool { navigator.canGoForward }

    /// The single open flow used by Finder, the open panel, recents, quick open and links.
    func open(_ url: URL) {
        let url = url.standardizedFileURL
        var snapshot = LocationSnapshot()
        switch location {
        case .smart, .agent, .agents: snapshot.origin = location
        default: break
        }
        guard FileService.isDirectory(url), !FileService.isPackage(url) else {
            go(.document(url), snapshot: snapshot)
            return
        }
        if libraryRoot.contains(url) {
            go(.folder(url), snapshot: snapshot)
        } else {
            let record = projects.add(url)
            go(.project(id: record.id, selection: nil), snapshot: snapshot)
        }
    }

    /// Navigates and records history.
    func go(_ target: Location, snapshot: LocationSnapshot = .init(), allowSame: Bool = false) {
        let target = target.standardized
        guard prepare(target) else { return }
        let from = location
        leaveCurrent()
        navigator.push(target, snapshot: snapshot, allowSame: allowSame)
        if let entry = navigator.current { enter(entry, from: from, fresh: true) }
    }

    func goBack() {
        guard let entry = navigator.backEntry, prepare(entry.location) else { return }
        let from = location
        leaveCurrent()
        navigator.goBack()
        enter(entry, from: from, fresh: false)
    }

    func goForward() {
        guard let entry = navigator.forwardEntry, prepare(entry.location) else { return }
        let from = location
        leaveCurrent()
        navigator.goForward()
        enter(entry, from: from, fresh: false)
    }

    /// A step inside the current project worth a history entry (变更 → 打开文件): ← returns to
    /// the page and selection it started from.
    func goWithinProject(selection url: URL?, snapshot: LocationSnapshot) {
        guard case .project(let id, _) = location else { return }
        go(.project(id: id, selection: url?.standardizedFileURL), snapshot: snapshot, allowSame: true)
    }

    /// Selects a file or folder inside the current project. Not history (spec 01 §6).
    func selectInProject(_ url: URL?) {
        guard case .project(let id, _) = location else { return }
        let target = Location.project(id: id, selection: url?.standardizedFileURL)
        guard prepare(target) else { return }
        flushActiveDraft()
        // In-page find belongs to the previous file; the outline search stays as it is.
        if target != location.standardized { find.close() }
        navigator.replaceCurrent(target)
        if let s = active { touch(s); library.noteOpened(s.url) }
        saveSession()
        discardUntouchedDocuments()
    }

    /// Project search: opens `url` in the project and reveals a match in it.
    func revealSearchMatch(_ url: URL, _ reveal: SearchReveal) {
        selectInProject(url)
        guard let s = active, s.url.standardizedFileURL.path == url.standardizedFileURL.path,
              s.decoded != nil else { return }
        // Only the web editors reveal (Markdown, code, JSON, text); HTML previews just open.
        switch s.kind {
        case .markdown, .json, .code, .text: s.revealRequest = reveal
        default: break
        }
    }

    /// Writes into the current history entry (galleries report scroll offsets this way).
    func updateSnapshot(_ body: (inout LocationSnapshot) -> Void) {
        navigator.updateSnapshot(body)
    }

    /// Validates a target and loads its document session. False (with an error shown) when unreachable.
    private func prepare(_ target: Location) -> Bool {
        switch target {
        case .document(let url):
            guard FileManager.default.fileExists(atPath: url.path) else {
                errorMessage = FileServiceError.notFound(url).localizedDescription
                return false
            }
            return obtainSession(url) != nil
        case .folder(let url):
            guard FileService.isDirectory(url) else {
                errorMessage = FileServiceError.notFound(url).localizedDescription
                return false
            }
            return true
        case .project(let id, let sel):
            // Missing or unauthorized roots still open: the project view shows the recovery guide.
            guard project(id) != nil else { return false }
            guard case .available = projects.access(id) else { return sel == nil }
            if let sel, !FileService.isDirectory(sel) {
                guard FileManager.default.fileExists(atPath: sel.path) else {
                    errorMessage = FileServiceError.notFound(sel).localizedDescription
                    return false
                }
                return obtainSession(sel) != nil
            }
            return true
        case .smart:
            return true
        case .browse(let id):
            return browser.page(id) != nil
        case .agent(let id?):
            return AIAssistant.shared.conversation(id) != nil
        case .agent(nil), .agents:
            return true
        }
    }

    /// Saves where the user is in the current entry, flushes drafts and closes find.
    private func leaveCurrent() {
        captureSnapshot()
        flushActiveDraft()
        find.close()
    }

    private func captureSnapshot() {
        let loc = location
        let selected = selection
        let tab = inspectorTab
        let doc = active
        let galleryY = galleryScrollY
        navigator.updateSnapshot { snap in
            switch loc {
            case .document:
                guard let s = doc else { return }
                snap.scrollY = s.isEditing ? s.editorScrollY : s.scrollY
                if snap.scrollY > 0 { snap.anchor = nil }
                snap.zoom = s.zoom
                snap.inspectorTab = tab
            case .folder, .smart:
                snap.selectionID = selected?.path
                snap.scrollY = galleryY
            case .project(let id, _):
                guard let m = ProjectModels.shared.existingModel(id) else { return }
                snap.projectOutlineMode = m.outlineMode.rawValue
                snap.projectChange = m.selectedChange
            case .browse, .agent, .agents:
                break
            }
        }
    }

    /// Autosaving editors (Markdown, HTML, live text) write their pending draft before leaving.
    private func flushActiveDraft() {
        if let s = active, s.autosaves, s.isDirty, s.conflict == nil { save(s) }
    }

    private func enter(_ entry: NavigationEntry, from: Location, fresh: Bool) {
        KingLog.info("nav", "\(fresh ? "go" : "history") → \(entry.location)")
        let snap = entry.snapshot
        if !entry.location.isDocument { exitFocusMode() }
        switch entry.location {
        case .folder, .smart:
            galleryScrollTarget = fresh ? 0 : snap.scrollY
            galleryScrollY = galleryScrollTarget
            noteSpaceTab(entry.location)
        default: break
        }
        switch entry.location {
        case .document(let url):
            guard let s = session(for: url) else { break }
            touch(s)
            library.noteOpened(url)
            restore(s, from: snap, fresh: fresh)
            inspectorTab = snap.inspectorTab ?? (s.kind == .markdown ? .outline : .info)
            selection = nil
            expandAncestors(of: url)
        case .folder(let url):
            libraryRoot.refresh()
            selection = snap.selectionID.map { URL(fileURLWithPath: $0) } ?? returningSelection(from: from, into: url)
            expandAncestors(of: url)
        case .smart:
            selection = snap.selectionID.map { URL(fileURLWithPath: $0) }
        case .project(let id, _):
            if let s = active { touch(s); library.noteOpened(s.url) }
            selection = nil
            if let raw = snap.projectOutlineMode, let mode = OutlineMode(rawValue: raw) {
                let m = ProjectModels.shared.model(id, workspace: self)
                m.outlineMode = mode
                if mode == .changes, let rel = snap.projectChange { m.selectedChange = rel }
            }
        case .browse:
            selection = nil
            inspectorTab = .outline
        case .agent(let id):
            selection = nil
            if let id { AIAssistant.shared.markRead(id) }
        case .agents:
            selection = nil
        }
        find.reset()
        find.scope = Self.findScope(for: entry.location)
        evictSessions()
        saveSession()
        discardUntouchedDocuments()
    }

    /// Returning from a document or subfolder to its folder selects that item (spec 01 §6).
    private func returningSelection(from: Location, into folder: URL) -> URL? {
        let child: URL
        switch from {
        case .document(let url), .folder(let url): child = url
        default: return nil
        }
        return child.deletingLastPathComponent().path == folder.path ? child : nil
    }

    private func restore(_ s: DocumentSession, from snap: LocationSnapshot, fresh: Bool) {
        if let zoom = snap.zoom { s.zoom = zoom }
        guard !s.isEditing else { return }
        if let anchor = snap.anchor, snap.scrollY == 0 {
            s.pendingLocation = .anchor(anchor)
        } else if !fresh {
            s.scrollY = snap.scrollY
            if s.kind.hasRenderedPreview { s.pendingLocation = snap.scrollY > 0 ? .scroll(snap.scrollY) : .top }
        }
    }

    func expandAncestors(of url: URL) {
        let folders = libraryRoot.ancestorFolders(of: url).dropFirst()   // the root itself isn't a row
        let leaf = libraryRoot.isFolder(url) ? url.standardizedFileURL.path : nil
        for f in folders where f.path != leaf { treeExpanded.insert(f.path) }
    }

    static func findScope(for location: Location) -> String {
        switch location {
        case .document: return L("Current Document", zh: "当前文档")
        case .project: return L("Current Document", zh: "当前文档")
        case .folder, .smart: return L("Current Folder", zh: "当前目录")
        case .browse: return L("Current Page", zh: "当前网页")
        case .agent, .agents: return L("Chat", zh: "对话")
        }
    }

    // MARK: Sessions

    func session(for url: URL) -> DocumentSession? {
        let path = url.standardizedFileURL.path
        return sessions.first { $0.url.path == path }
    }

    @discardableResult
    private func obtainSession(_ url: URL) -> DocumentSession? {
        if let existing = session(for: url) { return existing }
        let s = DocumentSession(url: url)
        s.load()
        sessions.insert(s, at: 0)
        return s
    }

    private func touch(_ s: DocumentSession) {
        guard let i = sessions.firstIndex(where: { $0 === s }), i > 0 else { return }
        sessions.remove(at: i)
        sessions.insert(s, at: 0)
    }

    private func evictSessions() {
        let current = active
        while sessions.count > Self.sessionCacheLimit,
              let victim = sessions.last(where: { $0 !== current && !$0.isDirty && !$0.isManualEditing && $0.mediaEditor == nil }) {
            discard(victim)
        }
    }

    /// Drops a session and its cached web views.
    func discard(_ s: DocumentSession) {
        endMediaEditing(s)
        sessions.removeAll { $0 === s }
        WebViewStore.shared.remove(s.id)
        MarkdownEditorStore.shared.remove(s.id)
    }

    /// Leaves a document that can't stay open (trashed, missing): back to its folder, without history.
    func leaveDocument(_ s: DocumentSession) {
        let wasActive = active === s
        discard(s)
        guard wasActive else { return }
        let parent = s.url.deletingLastPathComponent()
        let fallback: Location = FileService.isDirectory(parent) ? .folder(parent) : .folder(libraryRoot.rootURL)
        if case .project(let id, _) = location {
            navigator.replaceCurrent(.project(id: id, selection: nil))
        } else {
            navigator.replaceCurrent(fallback)
            exitFocusMode()
            selection = s.url
        }
        saveSession()
    }

    // MARK: Panels

    func toggleSidebar(fits: Bool = true) {
        if sidebarTemporarilyShown { sidebarTemporarilyShown = false }
        else if settings.sidebarVisible { settings.sidebarVisible = false }
        else if fits { settings.sidebarVisible = true }
        else { sidebarTemporarilyShown = true }
    }

    func toggleInspector() { settings.inspectorVisible.toggle() }

    /// 「全屏查看」 (spec 01 §5): one mode for documents and project previews. It hides the toolbar, sidebar,
    /// inspector and project panels, and (setting, default on) puts the window into macOS full screen.
    /// It never touches history, so leaving it restores exactly the layout it started from.
    var canEnterFocusMode: Bool {
        if let page = currentBrowsePage { return !page.isBlank }
        guard let active, active.mediaEditor == nil else { return false }
        switch location {
        case .document: return true
        case .project(_, let sel): return sel.map { !FileService.isDirectory($0) } ?? false
        default: return false
        }
    }

    func enterFocusMode() {
        guard canEnterFocusMode, !isFocusMode else { return }
        focusOutlineVisible = settings.outlineVisibleInReader
        isFocusMode = true
        if settings.focusUsesNativeFullScreen, let window, !window.styleMask.contains(.fullScreen) {
            focusOwnsFullScreen = true
            window.toggleFullScreen(nil)
        }
    }

    func exitFocusMode() {
        guard isFocusMode else { return }
        isFocusMode = false
        if focusOwnsFullScreen {
            focusOwnsFullScreen = false
            if let window, window.styleMask.contains(.fullScreen) { window.toggleFullScreen(nil) }
        }
    }

    func toggleFocusMode() { if isFocusMode { exitFocusMode() } else { enterFocusMode() } }

    /// The window left macOS full screen by itself (green button, ⌃⌘F, Mission Control): a full-screen
    /// view that entered it ends with it.
    func nativeFullScreenDidExit() {
        isNativeFullScreen = false
        if focusOwnsFullScreen { focusOwnsFullScreen = false; isFocusMode = false }
    }

    /// 「铺满窗口」 from the project view: the previewed file takes the whole main area (document view).
    func expandProjectFile(_ url: URL) { go(.document(url)) }

    /// The project a document view's file lives in (drives 「还原到项目」).
    var projectOfOpenDocument: ProjectRecord? {
        guard case .document(let url) = location else { return nil }
        return projectContaining(url)
    }

    /// 「还原到项目」: back to the project view with this file selected. Uses history when the previous
    /// entry is exactly that place (so ⌘] still works), otherwise navigates there.
    func restoreToProject() {
        guard case .document(let url) = location, let p = projectContaining(url) else { return }
        let target = Location.project(id: p.id, selection: url.standardizedFileURL)
        if let back = navigator.backEntry?.location.standardized, back.isSamePlace(as: target.standardized) {
            goBack()
            if case .project(let id, let sel) = location, id == p.id, sel?.path != url.standardizedFileURL.path {
                selectInProject(url)
            }
        } else {
            go(target)
        }
    }

    /// esc: closes find first, then focus mode. Returns whether it was consumed.
    func handleEscape() -> Bool {
        if showQuickOpen { showQuickOpen = false; return true }
        if find.isOpen { find.close(); return true }
        if AIAssistant.shared.isOpen, AIAssistant.shared.handleEscape() { return true }
        if isFocusMode { exitFocusMode(); return true }
        return false
    }

    /// ⌘F: in-page find for what's on screen. In a project with no searchable file selected
    /// (folder, image, nothing) it focuses the outline search instead.
    func openFind() {
        if case .project(let id, _) = location, documentFindTarget() == nil {
            searchProject(id)
            return
        }
        find.scope = Self.findScope(for: location)
        find.open()
    }

    /// ⇧⌘F: focus the project outline search (all files in the project).
    func openProjectSearch() {
        guard case .project(let id, _) = location else { return }
        searchProject(id)
    }

    var canSearchProject: Bool { if case .project = location { return true }; return false }

    private func searchProject(_ id: UUID) {
        find.close()
        ProjectModels.shared.model(id, workspace: self).focusSearch()
    }

    private func documentFindTarget() -> (any FindTarget)? {
        if let page = currentBrowsePage { return page.hasWebView && !page.isBlank ? page.webView : nil }
        guard let s = active else { return nil }
        switch s.kind {
        case .html where !s.isEditing || !s.htmlSourceMode:
            return WebViewStore.shared.existing(s.id)
        default:
            return s.findTarget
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

    // MARK: Session persistence

    func saveSession() {
        library.saveSession(SessionState(location: StoredLocation(location)))
    }

    private func restoreSession() {
        let state = library.loadSession()
        var candidates: [Location] = []
        if let stored = state.location?.location { candidates.append(stored) }
        if let path = state.activePath { candidates.append(.document(URL(fileURLWithPath: path))) }
        candidates.append(.folder(libraryRoot.rootURL))
        for candidate in candidates {
            let target = candidate.standardized
            if case .project = target, project(idOf: target) == nil { continue }
            if prepare(target) {
                navigator.push(target)
                if let entry = navigator.current { enter(entry, from: target, fresh: true) }
                break
            }
        }
        errorMessage = nil
    }

    private func project(idOf location: Location) -> ProjectRecord? {
        if case .project(let id, _) = location { return project(id) }
        return nil
    }
}
