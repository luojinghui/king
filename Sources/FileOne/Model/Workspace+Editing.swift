import AppKit
import FileOneCore

/// Editing, saving, conflicts, external changes and links.
extension Workspace {
    // MARK: Editing

    func beginEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active else { return }
        if s.canEditMedia { beginMediaEditing(s); return }
        guard s.canEdit, !s.isEditing else { return }
        // Web editors (md/code) switch with `mode.set` and keep the loaded text.
        s.beginEditing()
    }

    /// ⌘E: starts editing, or completes it (Markdown and HTML save; JSON cancels).
    func toggleEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, !s.isLive else { return }
        if s.mediaEditor != nil { cancelMediaEditing(s); return }
        if !s.isEditing { beginEditing(s) } else if s.editsInPlace { finishEditing(s) } else { cancelEditing(s) }
    }

    /// 「✓ 完成」 / ⌘↩: saves and returns to viewing.
    func completeEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active else { return }
        if s.mediaEditor != nil { requestMediaSave(s); return }
        guard s.isManualEditing else { return }
        if s.editsInPlace { finishEditing(s) }
        else if s.newDocumentStarter != nil {
            latestText(of: s) { [weak self] latest in
                guard let self, s.isManualEditing else { return }
                if let latest { s.draft = latest }
                if self.isUntouchedNewDocument(s) { self.leaveUntouchedDocument(s) } else { self.save(s) }
            }
        } else { save(s) }
    }

    /// Leaves in-place editing of Markdown or HTML: takes the latest content from the page,
    /// saves it, and returns to the rendered view.
    func finishEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, s.isEditing, s.editsInPlace else { return }
        let complete: @MainActor (String?, String?) -> Void = { [weak self] latest, anchor in
            guard let self, s.isEditing else { return }
            if let latest { s.draft = latest }
            if self.isUntouchedNewDocument(s) { self.leaveUntouchedDocument(s); return }
            // The preview reopens at the block the editor was showing.
            if let anchor { s.pendingLocation = .block(anchor) }
            if s.isDirty, !self.save(s) { return }   // stays in editing with the error banner
            s.mode = .view
            s.draft = nil
            s.refreshDerived()
            s.contentVersion += 1
        }
        if s.isVisualHTMLEditing {
            WebViewStore.shared.view(for: s).collectHTMLEdits { html in complete(html ?? s.draft, nil) }
        } else if let editor = MarkdownEditorStore.shared.existing(s.id) {
            editor.currentMarkdown(complete)   // md-editor / code-editor (HTML split): `doc.requestText`
        } else if s.kind == .markdown {
            complete(nil, nil)
        } else {
            WebViewStore.shared.view(for: s).collectHTMLEdits { html in complete(html ?? s.draft, nil) }
        }
    }

    /// HTML editing: switches between visual click-to-edit and the source editor, carrying the draft.
    func setHTMLSourceMode(_ source: Bool, for s: DocumentSession? = nil) {
        guard let s = s ?? active, s.kind == .html, s.isEditing, s.htmlSourceMode != source else { return }
        if source {
            let page = WebViewStore.shared.view(for: s)
            page.collectHTMLEdits { html in
                guard s.isEditing, !s.htmlSourceMode else { return }
                if let html, html != s.draft { s.draftDidChange(html) }
                page.endPageEditing()
                // A code editor kept from an earlier source session would show a stale draft.
                MarkdownEditorStore.shared.remove(s.id)
                s.htmlSourceMode = true
            }
        } else {
            let apply: @MainActor (String?) -> Void = { text in
                guard s.isEditing, s.htmlSourceMode else { return }
                if let text, text != s.draft { s.draftDidChange(text) }
                s.htmlSourceMode = false
            }
            if let editor = MarkdownEditorStore.shared.existing(s.id) {
                editor.currentMarkdown { text, _ in apply(text) }
            } else {
                apply(nil)
            }
        }
    }

    func cancelEditing(_ s: DocumentSession? = nil) {
        guard let s = s ?? active, s.isManualEditing else { return }
        if s.isDirty, !Dialogs.confirm(L("Discard changes to \"\(s.displayName)\"?", zh: "放弃对“\(s.displayName)”的修改？"),
                                       info: L("Changes since the last save will be lost.", zh: "上次保存后的修改将会丢失。"), ok: L("Discard", zh: "放弃")) {
            return
        }
        s.discardEditing()
        if isUntouchedNewDocument(s) { leaveUntouchedDocument(s) }
    }

    // MARK: Saving

    /// Saves the draft. On failure the draft and edit mode are kept. Returns true on success.
    @discardableResult
    func save(_ s: DocumentSession? = nil, force: Bool = false) -> Bool {
        guard let s = s ?? active, var draft = s.draft, var decoded = s.decoded else { return true }
        // JSON may be typed as a JS object literal (unquoted keys…): save it as formatted JSON.
        if s.kind == .json, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           case .success(let pretty) = JSONFormatter.format(draft, relaxed: true) {
            draft = pretty + (draft.hasSuffix("\n") ? "\n" : "")
        }
        decoded.text = draft
        do {
            let date = try FileService.write(decoded, to: s.url, expectedDate: s.diskModificationDate, force: force)
            s.decoded = decoded
            s.diskModificationDate = date
            s.fileSize = FileService.attributes(s.url)?.size ?? s.fileSize
            s.saveError = nil
            s.conflict = nil
            s.bookmark = try? s.url.bookmarkData()
            BoardController.filesDidChange([s.url])
            autoNameAfterSave(s, text: decoded.text)
            library.noteOpened(s.url)
            if s.autosaves {
                // Stay in the editor; the draft now matches disk. Keep the editor (and its
                // cursor and undo stack) by not bumping contentVersion.
                s.draft = decoded.text
                if s.isManualEditing { s.flashAutosaveNotice() }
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
        if s.mediaEditor != nil { requestMediaSave(s); return false }
        guard let draft = s.draft ?? s.decoded?.text, var decoded = s.decoded else { return false }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = s.displayName
        panel.directoryURL = s.url.deletingLastPathComponent()
        guard panel.runModal() == .OK, let dest = panel.url else { return false }
        decoded.text = draft
        do {
            _ = try FileService.write(decoded, to: dest, expectedDate: nil, force: true)
            // The session now refers to the new file.
            let old = s.url
            s.url = dest.standardizedFileURL
            s.draft = nil
            s.newDocumentStarter = nil   // saved where the user chose: keep it
            s.mode = .view
            s.load()
            navigator.replaceURL(old, with: s.url)
            library.noteOpened(s.url)
            libraryRoot.refresh()
            saveSession()
            return true
        } catch {
            s.saveError = "Couldn't save “\(dest.lastPathComponent)”: \(error.localizedDescription)"
            return false
        }
    }

    /// Resolves every dirty session before the window closes or the app quits.
    func confirmCloseAll() -> Bool {
        if closeConfirmed { return true }
        for s in sessions where s.isDirty && s.autosaves && s.conflict == nil { save(s) }
        // Media edits are saved through their own panel, so quitting can only keep editing or drop them.
        let media = sessions.filter { $0.mediaEditor?.hasChanges == true }
        if !media.isEmpty {
            let names = media.map { "“\($0.displayName)”" }.joined(separator: "、")
            guard Dialogs.confirm(L("Discard changes to \(names)?", zh: "放弃对\(names)的修改？"), info: L("Image or video edits have not been saved.", zh: "图片或视频的编辑还没有保存。"), ok: L("Discard", zh: "放弃")) else { return false }
        }
        let dirty = sessions.filter(\.isDirty)
        if dirty.isEmpty { discardUntouchedDocumentsNow(); closeConfirmed = true; return true }
        let choice = dirty.count == 1
            ? Dialogs.askSaveChanges(fileName: dirty[0].displayName)
            : Dialogs.askSaveChanges(count: dirty.count)
        switch choice {
        case .cancel: return false
        case .discard:
            for s in dirty { s.draft = nil }
            discardUntouchedDocumentsNow()
            closeConfirmed = true
            return true
        case .save:
            for s in dirty { if !save(s) { return false } }
            discardUntouchedDocumentsNow()
            closeConfirmed = true
            return true
        }
    }

    /// ⇧⌘W: closes the frontmost window. Other windows (Settings, About…) close directly;
    /// the main window asks about unsaved drafts first.
    func closeWindow() {
        if let key = NSApp.keyWindow, key !== window {
            key.performClose(nil)
            return
        }
        closeMainWindow()
    }

    /// Closes the main window after the unsaved-draft check (also its red close button).
    func closeMainWindow() {
        guard let window else { return }
        if confirmCloseAll() { window.close() }
    }

    // MARK: External changes

    func reloadFromDisk(_ s: DocumentSession) {
        if s.hasUnsavedChanges, !Dialogs.confirm("Reload “\(s.displayName)” from disk?",
                                       info: "Your unsaved edits will be replaced by the version on disk.", ok: "Reload") {
            return
        }
        s.draft = nil
        s.mode = .view
        endMediaEditing(s)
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

    /// Polls cached sessions for external changes, moves and deletions.
    func checkDiskChanges() {
        for s in sessions {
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
                // AI 优先 (spec 14 §3): while an agent works, its writes replace the editor's content.
                if AIAssistant.shared.isBusy {
                    reloadAfterAgentWrite(s)
                } else if s.conflict != .changedOnDisk {
                    s.conflict = .changedOnDisk
                }
            } else if s.mediaEditor?.hasChanges == true {
                if s.conflict != .changedOnDisk { s.conflict = .changedOnDisk }
            } else {
                s.load()
                autoNameAfterReload(s)
            }
        }
    }

    private func applyMove(_ s: DocumentSession, to url: URL) {
        let old = s.url
        s.url = url
        s.kind = FileKind.forURL(url)
        s.conflict = nil
        AIAssistant.shared.documentDidMove(from: old, to: url)
        navigator.replaceURL(old, with: url)
        library.replaceURL(old, with: url)
        libraryRoot.refresh()
        saveSession()
    }

    // MARK: Links

    /// Routes a link clicked inside Markdown or HTML. Local targets open in King with history.
    func followLink(_ target: URL, from s: DocumentSession) {
        guard target.isFileURL else {
            NSWorkspace.shared.open(target)
            return
        }
        let anchor = target.fragment.flatMap { $0.removingPercentEncoding ?? $0 }.flatMap { $0.isEmpty ? nil : $0 }
        let path = URL(fileURLWithPath: target.path).standardizedFileURL
        if path.path == s.url.path {
            guard let anchor else { return }
            navigator.updateSnapshot { $0.scrollY = s.scrollY; $0.anchor = nil; $0.zoom = s.zoom }
            navigator.push(.document(s.url), snapshot: LocationSnapshot(anchor: anchor), allowSame: true)
            s.pendingLocation = .anchor(anchor)
            return
        }
        if FileService.isDirectory(path), !FileService.isPackage(path) {
            go(.folder(path))
            return
        }
        go(.document(path), snapshot: LocationSnapshot(anchor: anchor))
        if anchor == nil, let opened = session(for: path), active === opened {
            opened.scrollY = 0
            opened.pendingLocation = .top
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
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
