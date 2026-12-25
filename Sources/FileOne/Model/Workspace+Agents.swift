import AppKit
import KingServices
import FileOneCore

/// AI anywhere (spec/v7/14-agents.md §2, §3): what the dock talks about, getting back to a conversation's
/// place, and the 「AI 优先」 rules for documents being edited.
extension Workspace {
    /// The place the dock talks about, or nil where the dock is not shown (trash, Agents pages, blank pages).
    var aiAnchor: AgentAnchor? {
        switch location {
        case .document(let url):
            return AgentAnchor(kind: .document, path: url.path, name: url.lastPathComponent)
        case .folder(let url):
            let name = url.standardizedFileURL.path == libraryRoot.rootURL.standardizedFileURL.path ? L("Space", zh: "空间") : url.lastPathComponent
            return AgentAnchor(kind: .folder, path: url.path, name: name)
        case .project(let id, let sel):
            guard let p = project(id) else { return nil }
            return AgentAnchor(kind: .project, path: sel?.path, projectID: id, name: p.name)
        case .smart(let view):
            guard view != .trash else { return nil }
            return AgentAnchor(kind: .smart, smart: view.rawValue, name: view.title)
        case .browse(let id):
            guard let page = browser.page(id), !page.isBlank else { return nil }
            return AgentAnchor(kind: .webPage, path: page.snapshotURL.standardizedFileURL.path, pageID: id,
                               pageURL: page.url?.absoluteString, name: page.displayTitle)
        case .agent, .agents:
            return nil
        }
    }

    /// Where an anchor lives now, or nil when it is gone (spec §9.3).
    func location(for a: AgentAnchor) -> Location? {
        switch a.kind {
        case .document:
            guard let u = a.url, FileManager.default.fileExists(atPath: u.path) else { return nil }
            if let p = projectContaining(u), !libraryRoot.contains(u) { return .project(id: p.id, selection: u) }
            return .document(u)
        case .folder:
            guard let u = a.url, FileService.isDirectory(u) else { return nil }
            if let p = projectContaining(u), !libraryRoot.contains(u) {
                return .project(id: p.id, selection: u.standardizedFileURL.path == p.rootURL.standardizedFileURL.path ? nil : u)
            }
            return .folder(u)
        case .project:
            guard let id = a.projectID, project(id) != nil else { return nil }
            let sel = a.url.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }
            return .project(id: id, selection: sel)
        case .webPage:
            guard let id = a.pageID, browser.page(id) != nil else { return nil }
            return .browse(id)
        case .smart:
            return SmartView(rawValue: a.smart ?? "").map { .smart($0) }
        case .none:
            return nil
        }
    }

    /// Replaces the current history entry (the 「新对话」 page becoming the conversation page).
    func replaceLocation(_ target: Location) {
        navigator.replaceCurrent(target.standardized)
        saveSession()
    }

    /// Up to `limit` file URLs shown in a smart view (context for the agent).
    func smartItemURLs(_ view: SmartView, limit: Int) -> [URL] {
        switch view {
        case .pinned: return Array(libraryRoot.pinnedItems.prefix(limit).map(\.url))
        case .recent: return Array(library.recents.prefix(limit).map { $0.ref.url })
        case .trash: return []
        }
    }

    // MARK: AI 优先 (spec §3)

    /// Writes unsaved drafts of the given open files to disk without leaving edit mode, so the agent reads
    /// what the user sees. JSON and other manually saved files included.
    func flushDraftsForAI(_ urls: [URL]) {
        let paths = Set(urls.map { $0.standardizedFileURL.path })
        for s in sessions where s.isDirty && s.conflict == nil && paths.contains(s.url.standardizedFileURL.path) {
            guard let draft = s.draft, var decoded = s.decoded else { continue }
            decoded.text = draft
            if let date = try? FileService.write(decoded, to: s.url, expectedDate: s.diskModificationDate, force: true) {
                s.decoded = decoded
                s.diskModificationDate = date
                s.fileSize = FileService.attributes(s.url)?.size ?? s.fileSize
                s.saveError = nil
            }
        }
    }

    /// The agent changed a file open in an editor: show the new content right away and keep any unsaved
    /// text as a backup in the conversation (no conflict banner).
    func reloadAfterAgentWrite(_ s: DocumentSession) {
        guard let snap = try? FileService.load(s.url) else { return }
        let editing = s.isEditing
        let unsaved = s.isDirty ? s.draft : nil
        MarkdownEditorStore.shared.remove(s.id)
        s.apply(snap)
        if editing {
            s.mode = .edit
            s.draft = s.text
        } else {
            s.draft = nil
        }
        if let unsaved, unsaved != s.text {
            AIAssistant.shared.agentOverwrote(s.url, draft: unsaved, newText: s.text)
        }
    }

    /// 「恢复」: puts the overwritten text back as an unsaved draft.
    func restoreOverwrittenDraft(file: URL, backup: URL) {
        guard let text = try? String(contentsOf: backup, encoding: .utf8) else {
            errorMessage = L("The backup no longer exists.", zh: "备份已不存在。")
            return
        }
        if location.documentURL?.standardizedFileURL != file.standardizedFileURL {
            open(file)
        }
        guard let s = session(for: file.standardizedFileURL) else { return }
        if !s.isEditing { s.beginEditing() }
        MarkdownEditorStore.shared.remove(s.id)
        s.draft = text
        s.contentVersion += 1
    }

    /// Trees and galleries pick up files the agent created, moved or deleted.
    func refreshAfterAgentWrite() {
        libraryRoot.refresh()
        if case .project(let id, _) = location {
            ProjectModels.shared.model(id, workspace: self).refresh()
        }
    }
}
