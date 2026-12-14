import SwiftUI
import WebKit
import FileOneCore

/// Location of the bundled Milkdown Crepe editor (built from `editor/` into `Resources/Editor`).
enum EditorAssets {
    static let directory: URL? = {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("Editor", isDirectory: true),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("milkdown.js").path) {
            return res
        }
        // `swift run` has no app bundle: use the copy in the source tree.
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let dev = repo.appendingPathComponent("Resources/Editor", isDirectory: true)
        return FileManager.default.fileExists(atPath: dev.appendingPathComponent("milkdown.js").path) ? dev : nil
    }()
}

/// One WYSIWYG editor per tab while it is being edited, so switching tabs or entering
/// full-screen reading keeps the cursor and undo history.
@MainActor
final class MarkdownEditorStore {
    static let shared = MarkdownEditorStore()
    private var views: [UUID: MarkdownEditorWebView] = [:]

    func view(for session: DocumentSession) -> MarkdownEditorWebView {
        if let v = views[session.id] { return v }
        let v = MarkdownEditorWebView(session: session)
        views[session.id] = v
        return v
    }

    func existing(_ id: UUID) -> MarkdownEditorWebView? { views[id] }

    func remove(_ id: UUID) {
        views.removeValue(forKey: id)?.removeFromSuperview()
        try? FileManager.default.removeItem(at: MarkdownEditorWebView.pageURL(for: id))
    }
}

private final class WeakEditorHandler: NSObject, WKScriptMessageHandler {
    weak var target: MarkdownEditorWebView?
    init(_ target: MarkdownEditorWebView) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        MainActor.assumeIsolated { target?.handle(message) }
    }
}

final class MarkdownEditorWebView: WKWebView, WKNavigationDelegate {
    weak var session: DocumentSession?
    private var pageURL: URL
    private var isReady = false
    private var isCentered = false
    /// Heading index to scroll to once the editor is ready.
    private var pendingHeading: Int?

    static func pageURL(for id: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("FileOne", isDirectory: true)
            .appendingPathComponent("\(id.uuidString)-edit.html")
    }

    init(session: DocumentSession) {
        self.session = session
        pageURL = Self.pageURL(for: session.id)
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let controller = WKUserContentController()
        config.userContentController = controller
        super.init(frame: .zero, configuration: config)
        controller.add(WeakEditorHandler(self), name: "fileone")
        navigationDelegate = self
        allowsMagnification = false
        allowsBackForwardNavigationGestures = false
        setValue(false, forKey: "drawsBackground")
        underPageBackgroundColor = .textBackgroundColor
        setAccessibilityLabel("Markdown editor \(session.displayName)")
        load(markdown: session.draft ?? session.text, base: session.url)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func magnify(with event: NSEvent) {}
    override func smartMagnify(with event: NSEvent) {}

    /// WebKit claims ⌘E (Use Selection for Find) and others; King's menu (Done, Save, Close) wins.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if PreviewWebView.isAppShortcut(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    private func load(markdown: String, base: URL) {
        guard let assets = EditorAssets.directory else {
            session?.loadError = "The Markdown editor is missing from this build of King."
            return
        }
        var initial: [String: Any] = ["markdown": markdown, "centered": isCentered]
        if let anchor = session?.previewAnchor, JSONSerialization.isValidJSONObject(anchor) { initial["anchor"] = anchor }
        let json = (try? JSONSerialization.data(withJSONObject: initial)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        // "</" would end the inline script early.
        let safe = json.replacingOccurrences(of: "</", with: "<\\/")
        let attr = PreviewWebView.escapeAttr
        let page = """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <base href="\(attr(base.absoluteString))">
        <meta name="color-scheme" content="light dark">
        <link rel="stylesheet" href="\(attr(assets.appendingPathComponent("milkdown.css").absoluteString))">
        <link rel="stylesheet" href="\(attr(assets.appendingPathComponent("milkdown-dark.css").absoluteString))" media="(prefers-color-scheme: dark)">
        <script>window.__foInit = \(safe);</script>
        </head><body><div id="editor"></div>
        <script src="\(attr(assets.appendingPathComponent("milkdown.js").absoluteString))"></script>
        </body></html>
        """
        try? FileManager.default.createDirectory(at: pageURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? page.data(using: .utf8)?.write(to: pageURL, options: .atomic)
        loadFileURL(pageURL, allowingReadAccessTo: URL(fileURLWithPath: "/"))
        // Never leave the editor hidden if the page fails to report ready.
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) { [weak self] in
            MainActor.assumeIsolated { self?.session?.editorReady = true }
        }
    }

    func update(zoom: Double, centered: Bool) {
        if abs(pageZoom - zoom) > 0.001 { pageZoom = zoom }
        if centered != isCentered {
            isCentered = centered
            if isReady { evaluateJavaScript("window.__foSetCentered && window.__foSetCentered(\(centered))") }
        }
    }

    func scrollToHeading(_ index: Int) {
        guard isReady else { pendingHeading = index; return }
        evaluateJavaScript("window.__foScrollToHeading && window.__foScrollToHeading(\(index))")
    }

    /// The editor's current Markdown (nil when the page isn't ready: nothing was edited then) and the
    /// block at the top of its viewport as JSON (nil when unknown).
    func currentMarkdown(_ completion: @escaping @MainActor (String?, String?) -> Void) {
        guard isReady else { completion(nil, nil); return }
        let js = "JSON.stringify({markdown: window.__foGetMarkdown(), anchor: window.__foGetAnchor ? window.__foGetAnchor() : null})"
        evaluateJavaScript(js) { result, _ in
            MainActor.assumeIsolated {
                guard let json = result as? String, let data = json.data(using: .utf8),
                      let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    completion(nil, nil); return
                }
                var anchor: String?
                if let a = obj["anchor"] as? [String: Any], let d = try? JSONSerialization.data(withJSONObject: a) {
                    anchor = String(data: d, encoding: .utf8)
                }
                completion(obj["markdown"] as? String, anchor)
            }
        }
    }

    fileprivate func handle(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String, let session else { return }
        switch type {
        case "ready":
            guard !isReady else { return }
            isReady = true
            session.editorReady = true
            if isCentered { evaluateJavaScript("window.__foSetCentered(true)") }
            if let h = pendingHeading { pendingHeading = nil; scrollToHeading(h) }
            window?.makeFirstResponder(self)
        case "change":
            guard session.isEditing, let md = body["markdown"] as? String, md != session.draft else { return }
            session.draftDidChange(md)
        case "link":
            if let href = body["href"] as? String, let url = URL(string: href) {
                Workspace.shared.followLink(url, from: session)
            }
        default: break
        }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" ||
            (url.isFileURL && url.path == pageURL.path) || !(action.targetFrame?.isMainFrame ?? true) {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }
}

/// Places the tab's editor in the hierarchy; only an on-screen host claims it.
final class MarkdownEditorHostView: NSView {
    var session: DocumentSession?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainActor.assumeIsolated { claim() }
    }

    @MainActor
    func claim() {
        guard window != nil, let session else { return }
        let editor = MarkdownEditorStore.shared.view(for: session)
        for other in subviews where other !== editor { other.removeFromSuperview() }
        guard editor.superview !== self else { return }
        editor.removeFromSuperview()
        editor.frame = bounds
        editor.autoresizingMask = [.width, .height]
        addSubview(editor)
    }
}

struct MarkdownEditorView: NSViewRepresentable {
    let session: DocumentSession
    let zoom: Double
    var centered = false
    /// Outline clicks while editing arrive as a source line.
    let jumpLine: Int?

    func makeNSView(context: Context) -> MarkdownEditorHostView {
        let host = MarkdownEditorHostView()
        host.session = session
        return host
    }

    func updateNSView(_ host: MarkdownEditorHostView, context: Context) {
        host.session = session
        host.claim()
        let editor = MarkdownEditorStore.shared.view(for: session)
        editor.update(zoom: zoom, centered: centered)
        if let line = jumpLine {
            if let index = session.outline.firstIndex(where: { $0.line == line }) { editor.scrollToHeading(index) }
            DispatchQueue.main.async { if session.editorJumpLine == line { session.editorJumpLine = nil } }
        }
    }
}
