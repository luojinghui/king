import AppKit
import Observation
import SwiftUI
import FileOneCore

enum PendingLocation: Equatable {
    case anchor(String)
    case scroll(Double)
    /// Markdown preview: a top-level block as JSON ({index, offset, text, y}), e.g. where the editor was.
    case block(String)
    case top
}

/// Project search: reveal a match in the opened document (select it, highlight every match of the
/// search, scroll it into view). Positions are UTF-16 based, as in the search results.
struct SearchReveal: Equatable {
    let id = UUID()
    var line: Int
    var column: Int
    var length: Int
    /// The matched text (fallback when lines don't line up, e.g. formatted JSON or rendered Markdown).
    var text: String
    var query: String
    var caseSensitive = false
    var wholeWord = false
    var regex = false
}

enum DiskConflict: Equatable {
    case changedOnDisk
    case missing
}

/// Everything an open document owns: file identity, mode, draft, position and zoom. Sessions are
/// cached by the workspace so navigating back restores drafts and editors.
@MainActor @Observable
final class DocumentSession: Identifiable {
    enum Mode { case view, edit }

    let id = UUID()
    var url: URL
    var kind: FileKind
    var mode: Mode = .view
    var decoded: DecodedText?
    var draft: String?
    var loadError: String?
    var saveError: String?
    /// Initial text of a document created in this launch; it is removed again if left untouched.
    @ObservationIgnored var newDocumentStarter: String?
    var conflict: DiskConflict?
    var diskModificationDate: Date?
    var fileSize: Int64 = 0
    var zoom: Double = 1.0
    var outline: [OutlineItem] = []
    var renderedMarkdown: String?
    /// Bumped whenever on-disk content changes so viewers reload.
    var contentVersion = 0
    var activeAnchor: String?
    var pendingLocation: PendingLocation?
    var editorJumpLine: Int?
    /// Pending project-search reveal, consumed by the document view.
    var revealRequest: SearchReveal?
    /// The Markdown editor has rendered; until then the preview stays on screen (no blank flash).
    var editorReady = false
    var jsonIssue: JSONIssue?
    /// Formatted JSON for view mode (display only).
    var jsonDisplay: String?
    /// Short viewer status shown in the path row, e.g. "Page 3 of 12" or "1920 × 1080".
    var viewerInfo: String?

    @ObservationIgnored var scrollY: Double = 0
    @ObservationIgnored var editorScrollY: Double = 0
    /// Markdown preview: the block at the top of the viewport ({index, offset, text, y}), so the
    /// editor opens where the reader was.
    @ObservationIgnored var previewAnchor: [String: Any]?
    @ObservationIgnored var pdfPageIndex = 0
    @ObservationIgnored var bookmark: Data?
    @ObservationIgnored weak var editorTextView: NSTextView?
    /// Native viewers (text, code, PDF) register themselves for ⌘F; web views are looked up by id.
    @ObservationIgnored weak var findTarget: (any FindTarget)?
    /// Web editors (bridge `editor.command`) take menu commands such as `format`.
    @ObservationIgnored var editorCommand: ((String) -> Void)?
    @ObservationIgnored private var outlineTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url.standardizedFileURL
        self.kind = FileKind.forURL(url)
        self.bookmark = try? url.bookmarkData()
    }

    var displayName: String { url.lastPathComponent }
    var text: String { decoded?.text ?? "" }
    var isEditing: Bool { mode == .edit }
    /// Edited in place with autosave; there is no separate view mode or Edit/Save step.
    var isLive: Bool { kind.isLiveEditable && decoded != nil }
    /// Edit mode the user entered explicitly (Markdown, HTML, JSON).
    var isManualEditing: Bool { isEditing && !isLive }
    /// Markdown (WYSIWYG) and HTML (click-to-edit) are edited in place and saved as you go;
    /// "Done" leaves editing. JSON keeps Cancel and Save.
    var editsInPlace: Bool { kind == .markdown || kind == .html }
    /// HTML editing surface: visual click-to-edit (default) or the source code editor.
    var htmlSourceMode = false
    /// HTML being edited visually on the rendered page.
    var isVisualHTMLEditing: Bool { kind == .html && isEditing && !htmlSourceMode }
    /// Whether draft changes are written to disk automatically.
    var autosaves: Bool { isEditing && (isLive || editsInPlace) }

    /// Called after typing pauses in an autosaving editor; the workspace writes the draft to disk.
    @ObservationIgnored static var autosaveHandler: ((DocumentSession) -> Void)?
    @ObservationIgnored private var autosaveTask: Task<Void, Never>?
    /// True for ~2s after an autosave so the toolbar can flash 「已自动保存」.
    private(set) var showsAutosaveNotice = false
    @ObservationIgnored private var autosaveNoticeTask: Task<Void, Never>?

    func flashAutosaveNotice() {
        withAnimation(.easeOut(duration: 0.15)) { showsAutosaveNotice = true }
        autosaveNoticeTask?.cancel()
        autosaveNoticeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard let self, !Task.isCancelled else { return }
            withAnimation(.easeOut(duration: 0.3)) { self.showsAutosaveNotice = false }
        }
    }
    var isDirty: Bool { draft != nil && draft != decoded?.text }
    var canEdit: Bool { kind.isText && decoded != nil }

    /// Image or video being edited; nil while viewing.
    var mediaEditor: MediaEditor?
    var isVideo: Bool { FileThumbnailCache.isVideo(url) }
    var canEditMedia: Bool { loadError == nil && (kind == .image || isVideo) }
    /// Text drafts and image or video edits that would be lost.
    var hasUnsavedChanges: Bool { isDirty || mediaEditor?.hasChanges == true }
    var hasOutline: Bool { kind == .markdown && !outline.isEmpty }

    func load() {
        do {
            let snapshot = try FileService.load(url)
            apply(snapshot)
            loadError = nil
        } catch {
            loadError = error.localizedDescription
            decoded = nil
        }
    }

    func apply(_ snapshot: FileSnapshot) {
        let hadEdits = isDirty
        kind = snapshot.kind
        decoded = snapshot.decoded
        diskModificationDate = snapshot.modificationDate
        fileSize = snapshot.size
        conflict = nil
        refreshDerived()
        if isLive {
            mode = .edit
            if !hadEdits { draft = text }
        }
        contentVersion += 1
    }

    func refreshDerived() {
        switch kind {
        case .markdown:
            let r = MarkdownRenderer.render(text)
            renderedMarkdown = r.html
            if !isEditing { outline = r.outline }
        case .json:
            switch JSONFormatter.format(text) {
            case .success(let pretty): jsonDisplay = pretty; jsonIssue = nil
            case .failure(let issue): jsonDisplay = nil; jsonIssue = issue
            }
        default: break
        }
    }

    func beginEditing() {
        guard canEdit, mode == .view else { return }
        draft = text
        saveError = nil
        editorReady = false
        htmlSourceMode = false
        mode = .edit
        // Markdown opens at the preview's visible block instead (see MarkdownEditorWebView).
        if kind != .markdown || previewAnchor == nil {
            editorJumpLine = activeAnchor.flatMap { a in outline.first { $0.anchor == a }?.line }
        }
    }

    func discardEditing() {
        draft = nil
        saveError = nil
        mode = .view
        if kind == .markdown { outline = MarkdownRenderer.outline(text) }
        jsonIssue = kind == .json ? JSONFormatter.validate(text) : nil
    }

    func draftDidChange(_ newText: String) {
        draft = newText
        if autosaves { scheduleAutosave() }
        guard kind == .markdown || kind == .json else { return }
        outlineTask?.cancel()
        outlineTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, let draft = self.draft else { return }
            if self.kind == .markdown { self.outline = MarkdownRenderer.outline(draft) }
            // Editing accepts JS object-literal syntax; saving converts it to JSON.
            if self.kind == .json { self.jsonIssue = JSONFormatter.validate(draft, relaxed: self.isEditing) }
        }
    }

    private func scheduleAutosave() {
        autosaveTask?.cancel()
        autosaveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(600))
            guard let self, !Task.isCancelled, self.isDirty, self.conflict == nil else { return }
            Self.autosaveHandler?(self)
        }
    }

    /// Formats the JSON draft through the text view so the change is undoable.
    func formatJSONDraft() {
        guard kind == .json, let draft else { return }
        if isEditing, let editorCommand { editorCommand("format"); return }
        switch JSONFormatter.format(draft, relaxed: true) {
        case .failure(let issue):
            jsonIssue = issue
        case .success(let pretty):
            jsonIssue = nil
            guard pretty != draft else { return }
            if let tv = editorTextView {
                // Undo validation follows the responder chain, so the editor must own focus.
                tv.window?.makeFirstResponder(tv)
                let full = NSRange(location: 0, length: (tv.string as NSString).length)
                if tv.shouldChangeText(in: full, replacementString: pretty) {
                    tv.textStorage?.replaceCharacters(in: full, with: pretty)
                    tv.didChangeText()
                    tv.undoManager?.setActionName("Format JSON")
                }
            } else {
                draftDidChange(pretty)
            }
        }
    }
}
