import SwiftUI
import WebKit
import FileOneCore
import KingServices

/// Per-session web editors (md-editor.js / code-editor.js), kept in `WebSurfacePool` so navigating
/// away and back keeps the cursor and undo history. Name kept for the workspace's existing calls.
@MainActor
final class MarkdownEditorStore {
    static let shared = MarkdownEditorStore()

    func controller(for session: DocumentSession, surface: WebSurfaceKind) -> DocumentWebController {
        if let c = existing(session.id), c.surface != surface { remove(session.id) }
        return WebSurfacePool.shared.owner(session.id) {
            DocumentWebController(session: session, surface: surface)
        }
    }

    func existing(_ id: UUID) -> DocumentWebController? { WebSurfacePool.shared.owner(id) as? DocumentWebController }

    func remove(_ id: UUID) { WebSurfacePool.shared.release(id) }

    /// Reloads open editors so placeholders and flags follow the UI language.
    func languageDidChange() {
        for editor in WebSurfacePool.shared.owners(of: DocumentWebController.self) {
            editor.reloadForLanguage()
        }
    }
}

/// Drives one document session in a web editor: `doc.load`, mode/zoom/theme, drafts and saves,
/// outline jumps, find and links (bridge PROTOCOL.md).
@MainActor
final class DocumentWebController: WebSurfaceOwner, WebBridgeClient, FindTarget {
    weak var session: DocumentSession?
    let surface: WebSurfaceKind
    let webView: KingWebView
    private var docID = ""
    private var loadedVersion = -1
    private var loadedKind: FileKind?
    private var sentEditing: Bool?
    private var sentZoom: Double?
    private var sentCentered: Bool?
    private var sentReadingWidth: Int?
    private var sentBottomInset: CGFloat?
    private var bottomInset: CGFloat = 0
    private var webOutline: [WebOutlineItem] = []
    private var loading = false

    init(session: DocumentSession, surface: WebSurfaceKind) {
        self.session = session
        self.surface = surface
        webView = WebSurfacePool.shared.take(surface)
        webView.bridge.client = self
        webView.keyHandler = { [weak self] in self?.handleKey($0) ?? false }
        webView.linkHandler = { [weak self] in self?.openLink($0) }
        webView.setAccessibilityLabel("\(surface == .markdown ? "Markdown" : "Code") editor \(session.displayName)")
        session.findTarget = self
        session.editorCommand = { [weak self] command in
            Task { await self?.webView.send(EditorCommandMessage(command: command)) }
        }
    }

    func detach() {
        webView.bridge.client = nil
        webView.keyHandler = nil
        webView.linkHandler = nil
        if session?.findTarget === self { session?.findTarget = nil }
        session?.editorCommand = nil
    }

    private var rev: String { String(session?.diskModificationDate?.timeIntervalSince1970 ?? 0) }

    func reloadForLanguage() {
        loadedVersion = -1
        load(zoom: sentZoom ?? 1, centered: sentCentered ?? false)
    }

    /// Brings the page in line with the session (called on every SwiftUI update).
    func sync(zoom: Double, centered: Bool, bottomInset: CGFloat = 0) {
        guard let s = session else { return }
        self.bottomInset = bottomInset
        if s.contentVersion != loadedVersion || loadedKind != s.kind {
            load(zoom: zoom, centered: centered)
            return
        }
        guard !loading else { return }
        if sentEditing != s.isEditing {
            sentEditing = s.isEditing
            Task { await webView.send(ModeSetMessage(editing: s.isEditing)) }
        }
        if sentZoom != zoom {
            sentZoom = zoom
            Task { await webView.send(ZoomSetMessage(zoom: zoom)) }
        }
        if surface == .markdown, sentCentered != centered {
            sentCentered = centered
            Task { await webView.send(EditorOptionsMessage(centered: centered)) }
        }
        let width = AppSettings.shared.readingWidth
        if surface == .markdown, sentReadingWidth != width {
            sentReadingWidth = width
            Task { await webView.send(EditorOptionsMessage(readingWidth: Double(width))) }
        }
        if surface == .markdown, sentBottomInset != bottomInset {
            sentBottomInset = bottomInset
            Task { await webView.send(EditorOptionsMessage(bottomInset: Double(bottomInset))) }
        }
        applyPendingLocation(s)
    }

    private func load(zoom: Double, centered: Bool) {
        guard let s = session else { return }
        loadedVersion = s.contentVersion
        loadedKind = s.kind
        sentEditing = s.isEditing
        sentZoom = zoom
        sentCentered = centered
        sentReadingWidth = AppSettings.shared.readingWidth
        sentBottomInset = nil
        docID = s.id.uuidString
        loading = true
        let theme = KingWebView.currentTheme
        let base = AssetRegistry.shared.fileURL(for: s.url) + "/"
        var msg = DocLoadMessage(id: docID, kind: surface == .markdown ? "markdown" : "code",
                                 text: s.draft ?? s.text, readOnly: !s.canEdit, language: language(s),
                                 fileName: s.displayName, theme: theme.theme, dark: theme.dark, zoom: zoom, rev: rev,
                                 editing: s.isEditing, autoFocus: s.isManualEditing)
        if surface == .markdown {
            msg.readingWidth = Double(AppSettings.shared.readingWidth)
            if let a = s.previewAnchor, let d = try? JSONSerialization.data(withJSONObject: a) {
                msg.anchor = String(data: d, encoding: .utf8)
            }
        } else {
            msg.formatOnView = s.kind == .json
            msg.softWrap = s.kind == .text || s.kind == .markdown ? true : nil
            if s.kind == .html { msg.baseURL = base }
        }
        Task { [weak self] in
            guard let self else { return }
            await self.webView.waitUntilReady()
            // Relative links and images in Markdown resolve against the document's folder.
            if self.surface == .markdown {
                _ = try? await self.webView.evaluateJavaScript(
                    "(document.querySelector('base')||document.head.appendChild(document.createElement('base'))).href=\(Self.jsString(base))")
            }
            await self.webView.send(msg)
            if centered, self.surface == .markdown { await self.webView.send(EditorOptionsMessage(centered: true)) }
            self.loading = false
            guard let s = self.session else { return }
            s.editorReady = true
            if self.webView.window != nil, s.isManualEditing { _ = self.webView.window?.makeFirstResponder(self.webView) }
            self.sync(zoom: self.sentZoom ?? zoom, centered: self.sentCentered ?? centered, bottomInset: self.bottomInset)
        }
    }

    private static func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data("[\"\"]".utf8)
        return String(String(data: data, encoding: .utf8)!.dropFirst().dropLast())
    }

    private func language(_ s: DocumentSession) -> String? {
        switch s.kind {
        case .markdown: return "md"
        case .json: return "json"
        case .html: return "html"
        case .text: return "txt"
        default:
            let ext = s.url.pathExtension.lowercased()
            return ext.isEmpty ? "txt" : ext
        }
    }

    /// Outline clicks (inspector) and in-document anchors become `outline.goto`.
    private func applyPendingLocation(_ s: DocumentSession) {
        if let r = s.revealRequest {
            // The reveal wins over a restored scroll position or outline jump queued by the open.
            DispatchQueue.main.async {
                if s.revealRequest?.id == r.id { s.revealRequest = nil }
                s.pendingLocation = nil
                s.editorJumpLine = nil
            }
            reveal(r, in: s)
            return
        }
        guard surface == .markdown else {
            if s.editorJumpLine != nil { DispatchQueue.main.async { s.editorJumpLine = nil } }
            return
        }
        var item: OutlineItem?
        if case .anchor(let a)? = s.pendingLocation {
            item = s.outline.first { $0.anchor == a }
            DispatchQueue.main.async { if s.pendingLocation == .anchor(a) { s.pendingLocation = nil } }
        } else if let line = s.editorJumpLine {
            item = s.outline.first { $0.line == line }
            DispatchQueue.main.async { if s.editorJumpLine == line { s.editorJumpLine = nil } }
        } else if s.pendingLocation != nil {
            DispatchQueue.main.async { s.pendingLocation = nil }
        }
        guard let item, let index = webIndex(for: item, in: s) else { return }
        Task { await webView.send(OutlineGotoMessage(index: index)) }
    }

    /// Project search: code selects the exact position; rendered Markdown has no source lines, so it
    /// finds the n-th occurrence of the matched text instead.
    private func reveal(_ r: SearchReveal, in s: DocumentSession) {
        let occurrence = ContentSearch.occurrence(of: r.text, line: r.line, column: r.column, in: s.draft ?? s.text)
        if surface == .code {
            let msg = EditorRevealMessage(line: r.line, column: r.column, length: r.length, text: r.text,
                                          occurrence: occurrence, query: r.query, caseSensitive: r.caseSensitive,
                                          wholeWord: r.wholeWord, regex: r.regex)
            Task { await webView.send(msg) }
        } else {
            Task { await webView.send(FindRunMessage(query: r.text, index: occurrence)) }
        }
    }

    /// Matches a native outline item to the web outline by title occurrence.
    private func webIndex(for item: OutlineItem, in s: DocumentSession) -> Int? {
        let nth = s.outline.prefix { $0.anchor != item.anchor }.filter { $0.title == item.title }.count
        let matches = webOutline.filter { $0.text == item.title }
        if nth < matches.count { return matches[nth].index }
        return s.outline.firstIndex { $0.anchor == item.anchor }
    }

    /// The latest text (flushes the pending `doc.changed`) and the md scroll anchor.
    func currentMarkdown(_ completion: @escaping @MainActor (String?, String?) -> Void) {
        guard webView.isReady, !loading else { completion(nil, nil); return }
        Task {
            let reply = await webView.bridge.send(BareMessage(type: "doc.requestText"))
            let text = BridgeJSON.decode(TextReply.self, from: reply)?.text
            var anchor: String?
            if let a = session?.previewAnchor, let d = try? JSONSerialization.data(withJSONObject: a) {
                anchor = String(data: d, encoding: .utf8)
            }
            completion(text, anchor)
        }
    }

    // MARK: Keys

    private func handleKey(_ event: NSEvent) -> Bool {
        guard let s = session, s.isEditing else { return false }
        let flags = event.modifierFlags.intersection([.command, .shift, .option, .control])
        let key = event.charactersIgnoringModifiers?.lowercased()
        var command: String?
        if flags == [.command], key == "s" { command = "save" }
        if flags == [.shift, .option], key == "f" || event.keyCode == 3, s.kind == .json { command = "format" }
        if flags == [.command, .option], key == "f" || event.keyCode == 3, surface == .code { command = "replace" }
        guard let command else { return false }
        Task { await webView.send(EditorCommandMessage(command: command)) }
        return true
    }

    // MARK: web -> native

    func bridge(received type: String, body: [String: Any]) async -> Any? {
        guard let s = session else { return nil }
        switch type {
        case "doc.changed":
            guard let m = BridgeJSON.decode(DocChanged.self, from: body), m.id == docID, s.isEditing,
                  m.text != s.draft else { return nil }
            s.draftDidChange(m.text)
        case "doc.save":
            guard let m = BridgeJSON.decode(DocSave.self, from: body), m.id == docID else {
                return BridgeJSON.object(SaveResult(ok: false, error: "unknown document"))
            }
            guard s.isEditing || s.isLive else { return BridgeJSON.object(SaveResult(ok: false, error: "not editing")) }
            s.draft = m.text
            // Workspace.save checks the disk version (rev) and runs the conflict flow.
            let keepEditing = s.autosaves
            let ok = Workspace.shared.save(s)
            if ok, !keepEditing { loadedVersion = s.contentVersion; sentEditing = s.isEditing }
            return BridgeJSON.object(SaveResult(ok: ok, rev: ok ? rev : nil, error: ok ? nil : s.saveError ?? L("Save Failed", zh: "保存失败")))
        case "ui.state":
            if let st = BridgeJSON.decode(UIState.self, from: body), let outline = st.outline { webOutline = outline }
        case "scroll":
            if let m = BridgeJSON.decode(ScrollMessage.self, from: body), let d = m.anchor.data(using: .utf8),
               let a = try? JSONSerialization.jsonObject(with: d) as? [String: Any] {
                s.previewAnchor = a
                s.scrollY = m.y ?? s.scrollY
            }
        case "link.open":
            if let m = BridgeJSON.decode(LinkOpen.self, from: body) { openHref(m.href) }
        case "log":
            if let m = BridgeJSON.decode(LogMessage.self, from: body) { KingLog.info("web.\(surface.rawValue)", "[\(m.level)] \(m.message)") }
        default:
            break
        }
        return nil
    }

    private func openHref(_ href: String) {
        guard let s = session else { return }
        if href.hasPrefix("#") {
            openLink(URL(string: href, relativeTo: s.url)?.absoluteURL ?? s.url)
        } else if let url = URL(string: href), url.scheme != nil, url.scheme != AssetRegistry.scheme {
            openLink(url)
        } else if let url = URL(string: href.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.union(["#"])) ?? href,
                                relativeTo: s.url.deletingLastPathComponent()) {
            openLink(url.absoluteURL)
        }
    }

    private func openLink(_ url: URL) {
        guard let s = session else { return }
        if url.scheme == "about" || url.scheme == AssetRegistry.scheme { return }
        Workspace.shared.followLink(url, from: s)
    }

    // MARK: FindTarget

    func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
        let reply = await webView.send(FindRunMessage(query: q, index: index))
        guard let r = BridgeJSON.decode(FindResult.self, from: reply) else { return (0, 0) }
        return (r.count, r.index)
    }

    func clearFind() { Task { await webView.send(BareMessage(type: "find.clear")) } }
}

/// A document session shown in md-editor.js or code-editor.js.
struct KingDocumentWebView: NSViewRepresentable {
    let session: DocumentSession
    let surface: WebSurfaceKind
    let zoom: Double
    var centered = false
    /// Read so SwiftUI updates on mode, content, outline jumps.
    var editing: Bool
    var version: Int
    var pendingLocation: PendingLocation?
    var jumpLine: Int?
    var reveal: SearchReveal?
    /// Read so a settings change re-syncs the open page.
    var readingWidth = AppSettings.defaultReadingWidth
    /// Markdown: scroll room below the text for the floating AI input (the page runs under it).
    var bottomInset: CGFloat = 0

    func makeNSView(context: Context) -> WebSurfaceHostView { WebSurfaceHostView() }

    func updateNSView(_ host: WebSurfaceHostView, context: Context) {
        let controller = MarkdownEditorStore.shared.controller(for: session, surface: surface)
        host.owner = controller
        host.claim()
        controller.sync(zoom: zoom, centered: centered, bottomInset: bottomInset)
    }
}
