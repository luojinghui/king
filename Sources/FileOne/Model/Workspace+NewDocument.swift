import Foundation
import FileOneCore
import KingServices

/// A new document the user never wrote anything in leaves no file behind: going back, finishing,
/// cancelling, closing or quitting removes it. A name, pin, colour or tag the user gave it keeps it.
extension Workspace {
    /// Called right after a file is created and opened.
    func noteCreatedDocument(_ s: DocumentSession) {
        guard hasAutomaticName(s) else { return }
        s.newDocumentStarter = s.text
    }

    private func hasAutomaticName(_ s: DocumentSession) -> Bool {
        FileNaming.isDefaultDocumentBase(s.url.deletingPathExtension().lastPathComponent)
            || (s.kind == .markdown && isAutoNamed(s.url))
    }

    /// Whether `s` is a new document whose content (`latest`, else the draft) and file are both still blank.
    func isUntouchedNewDocument(_ s: DocumentSession, latest: String? = nil) -> Bool {
        guard let starter = s.newDocumentStarter, s.conflict == nil, hasAutomaticName(s) else { return false }
        let markdown = s.kind == .markdown
        func blank(_ text: String) -> Bool { FileNaming.isBlankDocument(text, starter: starter, markdown: markdown) }
        guard blank(latest ?? s.draft ?? s.text),
              // The file itself decides last: another app or the AI may have written to it.
              let onDisk = try? FileService.load(s.url).decoded?.text, blank(onDisk) else { return false }
        if libraryRoot.contains(s.url), let id = libraryRoot.store.identity.existingID(for: s.url),
           !libraryRoot.store.metadata.meta(for: id).isEmpty { return false }
        return true
    }

    /// Finish / Cancel on an untouched new document: back to where it was created. Leaving removes the file.
    func leaveUntouchedDocument(_ s: DocumentSession) {
        guard active === s else { return }
        if case .document = location, canGoBack { goBack() }
        if active === s { _ = closeLevel() }
    }

    /// Removes untouched new documents that are no longer on screen. Waits while an AI turn runs (it may
    /// be about to write the file); the end of the turn calls this again.
    func discardUntouchedDocuments() {
        for s in sessions where s.newDocumentStarter != nil && s !== active {
            // The page reports typing with a delay, so ask it for the text before deciding.
            latestText(of: s) { [weak self] latest in
                guard let self, self.active !== s, self.sessions.contains(where: { $0 === s }),
                      AIAssistant.shared.busyConversations.isEmpty, self.isUntouchedNewDocument(s, latest: latest) else { return }
                self.removeUntouchedDocument(s)
            }
        }
    }

    /// Quitting or closing the window: removes them right away, the one on screen included.
    func discardUntouchedDocumentsNow() {
        for s in sessions where isUntouchedNewDocument(s) { removeUntouchedDocument(s) }
    }

    func latestText(of s: DocumentSession, _ completion: @escaping @MainActor (String?) -> Void) {
        if s.isVisualHTMLEditing, let page = WebViewStore.shared.existing(s.id) {
            page.collectHTMLEdits(completion)
        } else if let editor = MarkdownEditorStore.shared.existing(s.id) {
            editor.currentMarkdown { text, _ in completion(text) }
        } else {
            completion(nil)
        }
    }

    private func removeUntouchedDocument(_ s: DocumentSession) {
        let url = s.url
        do { try FileManager.default.removeItem(at: url) } catch {
            KingLog.info("doc", "untouched new document not removed: \(error.localizedDescription)")
            return
        }
        stopAutoNaming(url)
        leaveDocument(s)
        navigator.remove(url)
        if selection?.standardizedFileURL.path == url.path { selection = nil }
        library.removeRecent(url)
        if libraryRoot.contains(url) { _ = libraryRoot.store.identity.forget(url) }
        libraryRoot.refresh()
        if let record = projectContaining(url) { ProjectModels.shared.existingModel(record.id)?.refresh() }
        saveSession()
    }
}
