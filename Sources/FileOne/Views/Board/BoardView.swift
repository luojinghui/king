import SwiftUI
import WebKit
import FileOneCore
import KingServices

/// Whether a document URL opens on the board surface (.kcanvas / .kflow).
func isBoardFile(_ url: URL) -> Bool {
    ItemType.forFileName(url.lastPathComponent).isBoard
}

/// Drives a `.kcanvas` / `.kflow` session in board.js (spec 06, bridge PROTOCOL.md "Board").
/// Native is the only disk writer: `board.changed` is written ~1 s later through the workspace
/// save flow (disk-version check, conflicts).
@MainActor @Observable
final class BoardController: WebSurfaceOwner, WebBridgeClient, FindTarget {
    @ObservationIgnored weak var session: DocumentSession?
    @ObservationIgnored let webView: KingWebView

    // Inspector state from `ui.state`.
    var layers: [LayerItem] = []
    var selection: [String] = []
    var selected: [String: JSONValue]?
    var stats: BoardStats?
    var canUndo = false
    var canRedo = false
    /// Referenced files in board order and the selected frame's member count (属性 page).
    var refs: [FileRef] = []
    var members: Int?
    /// Cards last sent to the web, by `FileRef.key` (to push only what changed; also shown by the inspector).
    var cards: [String: CardData] = [:]

    @ObservationIgnored private var docID = ""
    @ObservationIgnored private var loadedVersion = -1
    @ObservationIgnored private var pendingText: String?
    @ObservationIgnored private var writeTask: Task<Void, Never>?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private var pendingMoves: [(from: URL, to: URL)] = []

    init(session: DocumentSession) {
        self.session = session
        webView = WebSurfacePool.shared.take(.board)
        webView.bridge.client = self
        webView.setAccessibilityLabel(L("Board \(session.displayName)", zh: "画板 \(session.displayName)"))
        webView.fileDropHandler = { [weak self] urls, point in self?.importDropped(urls, at: point) }
        webView.linkHandler = { url in if !url.isFileURL { NSWorkspace.shared.open(url) } }
        webView.magnifyHandler = { [weak self] scale, point in self?.magnify(scale, at: point) }
        webView.keyHandler = { [weak self] in self?.handleKey($0) ?? false }
        session.findTarget = self
    }

    // MARK: Keys

    /// Board shortcuts the main menu would otherwise take (Undo with nothing native to undo, ⌘⌫ =
    /// 「移到废纸篓」 on the board file itself). The page decides whether they hit the board or a text field.
    private func handleKey(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let command: String?
        switch (flags, key) {
        case (.command, "z"): command = "undo"
        case ([.command, .shift], "z"), (.command, "y"): command = "redo"
        case (.command, "a"): command = "selectAll"
        case (.command, "\u{7f}"), (.command, "\u{f728}"): command = "delete"
        default: command = nil
        }
        guard let command else { return false }
        self.command(command)
        return true
    }

    // MARK: Pinch zoom

    /// Pinch deltas are multiplied together while a message is in flight, so the camera follows the
    /// fingers without queueing a backlog of JS calls.
    @ObservationIgnored private var pendingScale = 1.0
    @ObservationIgnored private var pendingPoint = CGPoint.zero
    @ObservationIgnored private var magnifyInFlight = false

    private func magnify(_ scale: Double?, at point: CGPoint) {
        guard let scale else {
            Task { await webView.send(BoardMagnifyMessage(scale: nil, x: point.x, y: point.y)) }
            return
        }
        pendingScale *= scale
        pendingPoint = point
        guard !magnifyInFlight else { return }
        magnifyInFlight = true
        Task { [weak self] in
            while let self, abs(self.pendingScale - 1) > 0.0001 {
                let s = self.pendingScale, p = self.pendingPoint
                self.pendingScale = 1
                await self.webView.send(BoardMagnifyMessage(scale: s, x: p.x, y: p.y))
            }
            self?.magnifyInFlight = false
        }
    }

    func detach() {
        flush()
        webView.bridge.client = nil
        webView.fileDropHandler = nil
        webView.magnifyHandler = nil
        webView.keyHandler = nil
        if session?.findTarget === self { session?.findTarget = nil }
    }

    static func controller(for session: DocumentSession) -> BoardController {
        if let c = WebSurfacePool.shared.owner(session.id), !(c is BoardController) { WebSurfacePool.shared.release(session.id) }
        return WebSurfacePool.shared.owner(session.id) { BoardController(session: session) }
    }

    static func existing(_ id: UUID) -> BoardController? { WebSurfacePool.shared.owner(id) as? BoardController }

    func sync() {
        guard let s = session, s.contentVersion != loadedVersion, s.decoded != nil else { return }
        loadedVersion = s.contentVersion
        load(s)
    }

    private func load(_ s: DocumentSession) {
        docID = s.id.uuidString
        let text = s.text
        let refs = (try? BoardCodec.decode(Data(text.utf8)))?.references.map(\.ref) ?? []
        let theme = KingWebView.currentTheme
        let rev = String(s.diskModificationDate?.timeIntervalSince1970 ?? 0)
        Task { [weak self] in
            let cards = await CardProvider.cards(for: refs)
            guard let self else { return }
            self.cards = cards
            await self.webView.send(BoardPrefsMessage(AppSettings.shared))
            let msg = DocLoadMessage(id: self.docID, kind: "board", text: text, readOnly: !s.canEdit, language: nil,
                                     fileName: s.displayName, theme: theme.theme, dark: theme.dark, zoom: 1, rev: rev,
                                     cards: cards)
            await self.webView.send(msg)
            s.editorReady = true
        }
    }

    // MARK: Settings › 画板

    /// Pushes the board preferences to every open board (they apply live, spec 08 §1).
    static func prefsDidChange() {
        let msg = BoardPrefsMessage(AppSettings.shared)
        for board in WebSurfacePool.shared.owners(of: BoardController.self) {
            Task { await board.webView.send(msg) }
        }
    }

    // MARK: Reference sync (spec 06 §3.3)

    /// Files changed (saved in the app, changed on disk, renamed or moved): every open board refreshes
    /// the cards whose content changed and rewrites references to moved files.
    static func filesDidChange(_ changed: [URL], moved: [(from: URL, to: URL)] = []) {
        for board in WebSurfacePool.shared.owners(of: BoardController.self) {
            board.refreshReferences(changed: changed, moved: moved)
        }
    }

    private func refreshReferences(changed: [URL], moved: [(from: URL, to: URL)]) {
        guard let s = session else { return }
        // Our own autosave is the only change: nothing a card shows can be affected.
        let own = s.url.standardizedFileURL.resolvingSymlinksInPath().path
        if moved.isEmpty, !changed.isEmpty,
           changed.allSatisfy({ $0.standardizedFileURL.resolvingSymlinksInPath().path == own }) { return }
        pendingMoves += moved
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            await self?.pushReferenceUpdates()
        }
    }

    private func pushReferenceUpdates() async {
        guard let s = session, s.decoded != nil, loadedVersion == s.contentVersion else { return }
        let moves = pendingMoves
        pendingMoves = []
        let text = pendingText ?? s.text
        guard let doc = try? BoardCodec.decode(Data(text.utf8)) else { return }
        var seen = Set<String>()
        for ref in doc.references.map(\.ref) where seen.insert(ref.key).inserted {
            if let next = CardProvider.updatedRef(ref, moves: moves) {
                let card = await CardProvider.card(for: next)
                cards[next.key] = card
                await webView.send(BoardRefMovedMessage(from: ref, to: next, card: card))
            } else {
                let card = await CardProvider.card(for: ref)
                guard cards[ref.key] != card else { continue }
                cards[ref.key] = card
                await webView.send(BoardRefUpdatedMessage(key: ref.key, card: card))
            }
        }
    }

    // MARK: Writing

    private func scheduleWrite(_ text: String) {
        pendingText = text
        writeTask?.cancel()
        writeTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled else { return }
            self?.flush()
        }
    }

    /// Writes the pending board document now (also before leaving / eviction).
    func flush() {
        writeTask?.cancel()
        guard let text = pendingText, let s = session, s.conflict == nil else { return }
        pendingText = nil
        guard text != s.text else { return }
        s.draft = text
        Workspace.shared.save(s)
        loadedVersion = s.contentVersion   // our own write: no reload
        Task { await Workspace.shared.libraryRoot.thumbnails.invalidate(id: AssetRegistry.shared.id(for: s.url)) }
    }

    private static func serialize(_ doc: Any) -> String? {
        if let data = try? JSONSerialization.data(withJSONObject: doc),
           let board = try? BoardCodec.decode(data), let out = try? BoardCodec.encode(board) {
            return String(data: out, encoding: .utf8)
        }
        // Unknown to the Swift model: keep the web's JSON verbatim rather than lose content.
        guard let data = try? JSONSerialization.data(withJSONObject: doc, options: [.prettyPrinted, .withoutEscapingSlashes]) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: Drops

    private func importDropped(_ urls: [URL], at point: CGPoint) {
        guard let s = session else { return }
        // Settings › 画板 › 拖入外部文件: 「附件」 next to the board, or the library inbox.
        let ws = Workspace.shared
        let folder: URL, label: String
        if ws.settings.boardDrop == .inbox {
            folder = ws.libraryRoot.store.inbox
            label = KingLayout.inboxName
        } else {
            let parent = s.url.deletingLastPathComponent()
            let chinese = parent.appendingPathComponent("附件", isDirectory: true)
            let english = parent.appendingPathComponent("Attachments", isDirectory: true)
            folder = FileService.isDirectory(chinese) || !FileService.isDirectory(english) ? chinese : english
            label = parent.lastPathComponent + L("/Attachments", zh: "/附件")
        }
        Task { [weak self] in
            guard let result = await CardProvider.importDropped(urls, into: folder), let self else { return }
            for card in result.cards { self.cards[card.ref.key] = card }
            await self.webView.send(BoardDropMessage(cards: result.cards, clientX: point.x, clientY: point.y))
            ws.libraryRoot.showToast(L("Copied \(result.cards.count) files to “\(label)” and referenced them.", zh: "已复制 \(result.cards.count) 个文件到「\(label)」并引用"))
        }
    }

    // MARK: web -> native

    func bridge(received type: String, body: [String: Any]) async -> Any? {
        switch type {
        case "board.changed":
            guard (body["id"] as? String) == docID, let doc = body["doc"], let text = Self.serialize(doc) else { return nil }
            scheduleWrite(text)
        case "doc.changed":
            if let m = BridgeJSON.decode(DocChanged.self, from: body), m.id == docID { scheduleWrite(m.text) }
        case "nav.open":
            guard let m = BridgeJSON.decode(NavOpen.self, from: body), let url = CardProvider.url(for: m.ref) else {
                Workspace.shared.libraryRoot.showToast(L("Referenced file not found", zh: "找不到引用的文件"))
                return nil
            }
            flush()
            Workspace.shared.navigator.updateSnapshot { snap in
                if let sel = m.from?.selection, !sel.isEmpty { snap.selectionID = sel.joined(separator: ",") }
                if let z = m.from?.camera?.z { snap.zoom = z }
            }
            Workspace.shared.open(url)
        case "asset.resolve":
            guard let m = BridgeJSON.decode(AssetResolve.self, from: body) else { return [:] as [String: Any] }
            let resolved = await CardProvider.cards(for: m.refs)
            cards.merge(resolved) { $1 }
            return BridgeJSON.object(resolved)
        case "files.list":
            guard let m = BridgeJSON.decode(FilesList.self, from: body) else { return [] as [Any] }
            return BridgeJSON.object(CardProvider.fileList(scope: m.scope, query: m.query))
        case "ui.state":
            guard let st = BridgeJSON.decode(UIState.self, from: body) else { return nil }
            layers = st.layers ?? layers
            selection = st.selection ?? []
            if case .object(let o)? = st.selected { selected = o } else { selected = nil }
            stats = st.stats ?? stats
            refs = st.refs ?? refs
            members = st.members
            canUndo = st.canUndo ?? false
            canRedo = st.canRedo ?? false
        case "board.refAction":
            if let m = BridgeJSON.decode(RefAction.self, from: body) { await refAction(m.action, on: m.ref) }
        case "board.copyText":
            if let m = BridgeJSON.decode(CopyText.self, from: body) {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(m.text, forType: .string)
            }
        case "link.open":
            if let m = BridgeJSON.decode(LinkOpen.self, from: body), let url = URL(string: m.href), url.scheme != nil {
                NSWorkspace.shared.open(url)
            }
        case "files.create":
            guard let m = BridgeJSON.decode(FilesCreate.self, from: body), let s = session,
                  let card = await CardProvider.createFile(named: m.name, besides: s.url) else {
                Workspace.shared.libraryRoot.showToast(L("Couldn’t create file", zh: "无法新建文件"))
                return nil
            }
            cards[card.ref.key] = card
            Workspace.shared.libraryRoot.showToast(L("Created “\(card.name)” and placed it on the Board.", zh: "已新建「\(card.name)」并放到画板中"))
            return BridgeJSON.object(card)
        case "files.importDropped":
            break   // Finder drops are handled natively (KingWebView.performDragOperation).
        case "log":
            if let m = BridgeJSON.decode(LogMessage.self, from: body) { KingLog.info("web.board", "[\(m.level)] \(m.message)") }
        default:
            break
        }
        return nil
    }

    /// Missing / trashed card actions from the card or the inspector.
    func refAction(_ action: String, on ref: FileRef) async {
        switch action {
        case "relocate":
            let panel = NSOpenPanel()
            panel.message = L("Relocate “\((ref.path as NSString).lastPathComponent)”", zh: "重新定位“\((ref.path as NSString).lastPathComponent)”")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            if let id = ref.libraryID, Workspace.shared.libraryRoot.contains(url) {
                Workspace.shared.libraryRoot.store.identity.register(url, as: id)
            }
            var card = await CardProvider.card(for: CardProvider.ref(for: url) ?? ref)
            card.ref = ref
            cards[ref.key] = card
            await webView.send(BoardRefUpdatedMessage(key: ref.key, card: card))
        case "restore":
            guard let id = ref.libraryID,
                  let entry = Workspace.shared.libraryRoot.trashEntries.first(where: { $0.id == id }) else { return }
            _ = try? Workspace.shared.libraryRoot.store.restore(entry)
            Workspace.shared.libraryRoot.refresh()
            let card = await CardProvider.card(for: ref)
            cards[ref.key] = card
            await webView.send(BoardRefUpdatedMessage(key: ref.key, card: card))
        default:
            break
        }
    }

    // MARK: Inspector actions

    func select(_ id: String) { Task { await webView.send(BoardSelectMessage(ids: [id], fit: true)) } }

    func update(_ id: String, _ patch: [String: JSONValue]) {
        Task { await webView.send(BoardUpdateNodeMessage(id: id, patch: patch)) }
    }

    func command(_ command: String) { Task { await webView.send(BoardCommandMessage(command: command)) } }

    /// Opens a referenced file (inspector 「打开原文件」 / 「引用的文件」).
    func openRef(_ ref: FileRef) {
        guard let url = CardProvider.url(for: ref) else {
            Workspace.shared.libraryRoot.showToast(L("Referenced file not found", zh: "找不到引用的文件"))
            return
        }
        flush()
        Workspace.shared.open(url)
    }

    /// Project file → independent copy in the library (default destination from settings; the file alone, no parent folders, spec 03 §5).
    func copyToLibrary(_ ref: FileRef) {
        guard case .project(let pid, let path) = ref, let uuid = UUID(uuidString: pid),
              let project = Workspace.shared.projects.project(uuid), let url = CardProvider.url(for: ref) else { return }
        let ws = Workspace.shared, lib = ws.libraryRoot
        let inbox = lib.store.inbox
        let target = ws.settings.projectCopyDestination == .inbox && FileService.isDirectory(inbox) ? inbox : lib.rootURL
        let folderName = target.path == lib.rootURL.path ? L("Space", zh: "空间") : target.lastPathComponent
        Task {
            do {
                let result = try await lib.store.operations.copyFromProject([url], projectRoot: project.rootURL, to: target, keepStructure: false)
                ws.projects.markCopied(project.id, relativePaths: [path])
                lib.refresh()
                lib.fresh.formUnion(result.created.map(\.standardizedFileURL.path))
                lib.showToast(L("Copied “\(url.lastPathComponent)” to “\(folderName)”", zh: "已复制「\(url.lastPathComponent)」到「\(folderName)」"), action: L("View", zh: "查看")) {
                    if let one = result.created.first { ws.go(FileService.isDirectory(one) ? .folder(one) : .document(one)) }
                }
            } catch {
                ws.errorMessage = error.localizedDescription
            }
        }
    }

    // MARK: FindTarget

    func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
        let reply = await webView.send(FindRunMessage(query: q, index: index))
        guard let r = BridgeJSON.decode(FindResult.self, from: reply) else { return (0, 0) }
        return (r.count, r.index)
    }

    func clearFind() { Task { await webView.send(BareMessage(type: "find.clear")) } }
}

/// The board surface for a `.kcanvas` / `.kflow` session.
struct BoardView: NSViewRepresentable {
    let session: DocumentSession
    /// Read so SwiftUI updates when the file changes on disk.
    var version: Int

    func makeNSView(context: Context) -> WebSurfaceHostView { WebSurfaceHostView() }

    func updateNSView(_ host: WebSurfaceHostView, context: Context) {
        let controller = BoardController.controller(for: session)
        host.owner = controller
        host.claim()
        controller.sync()
    }
}

/// Main-area page for boards: banners + board.
struct BoardDocumentPane: View {
    let workspace: Workspace
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(spacing: 0) {
            DocumentBanners(session: session, workspace: workspace)
            if let error = session.loadError {
                MessageView(symbol: "exclamationmark.triangle", title: L("Couldn’t Open “\(session.displayName)”", zh: "无法打开“\(session.displayName)”"), message: error) {
                    Button(L("Retry", zh: "重试")) { session.load() }
                }
            } else {
                BoardView(session: session, version: session.contentVersion)
                    .id("board-\(session.id)")
            }
        }
    }
}
