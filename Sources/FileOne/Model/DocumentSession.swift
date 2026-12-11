import AppKit
import Observation
import FileOneCore

enum PendingLocation: Equatable {
    case anchor(String)
    case scroll(Double)
    case top
}

enum DiskConflict: Equatable {
    case changedOnDisk
    case missing
}

/// Everything a tab owns: file identity, mode, draft, position and zoom.
@MainActor @Observable
final class DocumentSession: Identifiable {
    enum Mode { case view, edit }

    let id = UUID()
    var url: URL
    var kind: FileKind
    var mode: Mode = .view
    /// Preview tabs come from single clicks and are replaced by the next preview.
    var isPreview = false
    var decoded: DecodedText?
    var draft: String?
    var loadError: String?
    var saveError: String?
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
    var jsonIssue: JSONIssue?
    /// Formatted JSON for view mode (display only).
    var jsonDisplay: String?
    /// Short viewer status shown in the path row, e.g. "Page 3 of 12" or "1920 × 1080".
    var viewerInfo: String?

    @ObservationIgnored var scrollY: Double = 0
    @ObservationIgnored var editorScrollY: Double = 0
    @ObservationIgnored var pdfPageIndex = 0
    @ObservationIgnored var bookmark: Data?
    @ObservationIgnored weak var editorTextView: NSTextView?
    @ObservationIgnored private var outlineTask: Task<Void, Never>?

    init(url: URL) {
        self.url = url.standardizedFileURL
        self.kind = FileKind.forURL(url)
        self.bookmark = try? url.bookmarkData()
    }

    var displayName: String { url.lastPathComponent }
    var text: String { decoded?.text ?? "" }
    var isEditing: Bool { mode == .edit }
    var isDirty: Bool { draft != nil && draft != decoded?.text }
    var canEdit: Bool { kind.isText && decoded != nil }
    var hasOutline: Bool { kind == .markdown && !outline.isEmpty }

    /// Text shown by previews. Full-screen reading of a draft uses the draft snapshot.
    func previewText(useDraft: Bool) -> String {
        useDraft ? (draft ?? text) : text
    }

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
        kind = snapshot.kind
        decoded = snapshot.decoded
        diskModificationDate = snapshot.modificationDate
        fileSize = snapshot.size
        conflict = nil
        refreshDerived()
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
        mode = .edit
        editorJumpLine = activeAnchor.flatMap { a in outline.first { $0.anchor == a }?.line }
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
        guard kind == .markdown || kind == .json else { return }
        outlineTask?.cancel()
        outlineTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard let self, !Task.isCancelled, let draft = self.draft else { return }
            if self.kind == .markdown { self.outline = MarkdownRenderer.outline(draft) }
            if self.kind == .json { self.jsonIssue = JSONFormatter.validate(draft) }
        }
    }

    /// Formats the JSON draft through the text view so the change is undoable.
    func formatJSONDraft() {
        guard kind == .json, let draft else { return }
        switch JSONFormatter.format(draft) {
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

    var currentLocation: DocumentLocation {
        DocumentLocation(url: url, anchor: nil, scrollY: isEditing ? editorScrollY : scrollY)
    }
}
