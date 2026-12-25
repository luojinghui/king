import AppKit
import KingServices

/// ⌘W (spec/v7/01-shell.md §6.1): closes what is on screen and goes one level up; only a top-level
/// place closes the window.
extension Workspace {
    /// ⌘W. Other windows (Settings, About…) close directly.
    func closeCurrent() {
        // Holding ⌘W must not run through every level and quit the app.
        if let event = NSApp.currentEvent, event.type == .keyDown, event.isARepeat { return }
        guard let window, NSApp.keyWindow === window else { closeWindow(); return }
        if showQuickOpen { showQuickOpen = false; return }
        if libraryRoot.quickLookURL != nil { libraryRoot.quickLookURL = nil; return }
        if !closeLevel() { closeMainWindow() }
    }

    /// Leaves the current level. False at a top-level place (空间, 最近, 置顶, 回收站, Agents, a project's root).
    private func closeLevel() -> Bool {
        switch location {
        case .browse(let id):
            closeBrowsePage(id)   // a page is a tab: ⌘T opens it, ⌘W closes it
            return true
        case .project(let id, let selection):
            if closeInProject(id, selection: selection) { return true }
        default:
            break
        }
        guard let target = closeTarget else { return false }
        exitFocusMode()
        returnTo(target)
        return true
    }

    /// Closes the change or the selected item of a project. False when only the project itself is left.
    private func closeInProject(_ id: UUID, selection: URL?) -> Bool {
        guard let record = project(id) else { return false }
        if let m = ProjectModels.shared.existingModel(id), m.showsChanges {
            // 变更 shows a diff (or the editor opened from it), not the selected folder.
            guard m.selectedChange != nil || active?.isManualEditing == true || active?.mediaEditor != nil else { return false }
            exitFocusMode()
            m.selectedChange = nil
            selectInProject(nil)
            return true
        }
        guard let selection, selection.standardizedFileURL.path != record.rootURL.standardizedFileURL.path else { return false }
        exitFocusMode()
        selectInProject(projectParent(of: selection, in: record))
        return true
    }

    /// Where closing the current place leads; nil at the top level.
    private var closeTarget: Location? {
        // Opened from 最近, 置顶 or a conversation: back to that list first.
        if let origin = navigator.current?.snapshot.origin, isReachable(origin) { return origin }
        let home = Location.folder(libraryRoot.rootURL)
        switch location {
        case .document(let url):
            if libraryRoot.contains(url) { return .folder(libraryParent(of: url)) }
            if let record = projectContaining(url) {
                return .project(id: record.id, selection: projectParent(of: url, in: record))
            }
            return home
        case .folder(let url):
            if url.standardizedFileURL.path == libraryRoot.rootURL.standardizedFileURL.path { return nil }
            return libraryRoot.contains(url) ? .folder(libraryParent(of: url)) : home
        case .agent:
            return .agents
        case .project(let id, _):
            return project(id) == nil ? home : nil
        case .smart, .agents, .browse:
            return nil
        }
    }

    private func isReachable(_ origin: Location) -> Bool {
        if case .agent(let id?) = origin { return AIAssistant.shared.conversation(id) != nil }
        return true
    }

    /// Steps back in history when the previous entry is that place (scroll and selection return, ⌘]
    /// reopens what was closed), otherwise navigates there.
    private func returnTo(_ target: Location) {
        let target = target.standardized
        guard let back = navigator.backEntry?.location.standardized, back.isSamePlace(as: target) else {
            go(target)
            return
        }
        goBack()
        // The project may have been left with the closed file selected; a diff it was opened from stays.
        if case .project(let id, let parent) = target, location.isSamePlace(as: target),
           ProjectModels.shared.existingModel(id)?.showsChanges != true {
            selectInProject(parent)
        }
    }

    /// Nearest existing folder above `url` in the library.
    private func libraryParent(of url: URL) -> URL {
        existingParent(of: url, below: libraryRoot.rootURL) ?? libraryRoot.rootURL
    }

    /// Nearest existing folder above `url` in the project; nil is the project root.
    private func projectParent(of url: URL, in record: ProjectRecord) -> URL? {
        guard case .available = projects.access(record.id) else { return nil }
        return existingParent(of: url, below: record.rootURL)
    }

    private func existingParent(of url: URL, below root: URL) -> URL? {
        let root = root.standardizedFileURL
        var folder = url.standardizedFileURL.deletingLastPathComponent()
        while folder.path != root.path, FileService.isAncestor(root, of: folder) {
            if FileService.isDirectory(folder) { return folder }
            folder = folder.deletingLastPathComponent()
        }
        return nil
    }
}
