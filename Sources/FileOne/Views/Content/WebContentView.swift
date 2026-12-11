import SwiftUI
import WebKit
import FileOneCore

/// Keeps one WKWebView per tab so switching tabs preserves scroll and avoids reloads.
@MainActor
final class WebViewStore {
    static let shared = WebViewStore()
    private var views: [UUID: PreviewWebView] = [:]

    func view(for session: DocumentSession) -> PreviewWebView {
        if let v = views[session.id] { return v }
        let v = PreviewWebView(session: session)
        views[session.id] = v
        return v
    }

    func remove(_ id: UUID) {
        views.removeValue(forKey: id)?.removeFromSuperview()
        try? FileManager.default.removeItem(at: PreviewWebView.tempURL(for: id))
    }
}

private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
    weak var target: PreviewWebView?
    init(_ target: PreviewWebView) { self.target = target }
    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        target?.handle(message)
    }
}

final class PreviewWebView: WKWebView, WKNavigationDelegate {
    weak var session: DocumentSession?
    private var loadedKey: String?
    private var expectedURL: URL?
    private var isLoaded = false
    private var isCentered = false

    static func tempURL(for id: UUID) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("FileOne", isDirectory: true)
            .appendingPathComponent("\(id.uuidString).html")
    }

    init(session: DocumentSession) {
        self.session = session
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.bridgeScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = controller
        super.init(frame: .zero, configuration: config)
        controller.add(WeakMessageHandler(self), name: "fileone")
        navigationDelegate = self
        allowsMagnification = false
        allowsBackForwardNavigationGestures = false
        setValue(false, forKey: "drawsBackground")
        underPageBackgroundColor = .textBackgroundColor
    }

    required init?(coder: NSCoder) { fatalError() }

    /// Pinch is handled by FileOne's zoom; don't let WebKit magnify on its own.
    override func magnify(with event: NSEvent) {}
    override func smartMagnify(with event: NSEvent) {}

    @MainActor
    func update(source: String, isMarkdown: Bool, fileURL: URL, version: Int, zoom: Double, centered: Bool = false) {
        if abs(pageZoom - zoom) > 0.001 { pageZoom = zoom }
        if isMarkdown, centered != isCentered {
            // Toggle the column style in place, so entering reading mode doesn't reload the page.
            isCentered = centered
            evaluateJavaScript("document.body.classList.toggle('reader', \(centered))")
        }
        let key = "\(fileURL.path)|\(version)|\(source.hashValue)|\(isMarkdown)"
        if key != loadedKey {
            loadedKey = key
            isLoaded = false
            load(source: source, isMarkdown: isMarkdown, fileURL: fileURL)
        } else if isLoaded {
            applyPendingLocation()
        }
    }

    @MainActor
    private func load(source: String, isMarkdown: Bool, fileURL: URL) {
        let readAccess = URL(fileURLWithPath: "/")
        let page: String
        if isMarkdown {
            page = Self.markdownPage(body: source, base: fileURL)
        } else if let session, source == session.text {
            // Load the real file so relative resources and scripts behave as in a browser.
            expectedURL = fileURL
            loadFileURL(fileURL, allowingReadAccessTo: readAccess)
            return
        } else {
            page = Self.injectBase(into: source, base: fileURL)
        }
        let temp = Self.tempURL(for: session?.id ?? UUID())
        try? FileManager.default.createDirectory(at: temp.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? page.data(using: .utf8)?.write(to: temp, options: .atomic)
        expectedURL = temp
        loadFileURL(temp, allowingReadAccessTo: readAccess)
    }

    @MainActor
    func applyPendingLocation() {
        guard let session, let pending = session.pendingLocation else { return }
        session.pendingLocation = nil
        switch pending {
        case .anchor(let id):
            let escaped = id.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
            evaluateJavaScript("window.__foScrollTo && window.__foScrollTo('\(escaped)')")
        case .scroll(let y):
            evaluateJavaScript("window.__foSetScroll && window.__foSetScroll(\(y))")
        case .top:
            evaluateJavaScript("window.__foSetScroll && window.__foSetScroll(0)")
        }
    }

    @MainActor
    fileprivate func handle(_ message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String, let session else { return }
        switch type {
        case "link":
            guard let href = body["href"] as? String, let url = URL(string: href) else { return }
            var target = url
            // Links inside the temporary preview page refer to the original document.
            if url.isFileURL, let expectedURL, url.path == expectedURL.path,
               expectedURL.path != session.url.path {
                var c = URLComponents(url: session.url, resolvingAgainstBaseURL: false)
                c?.fragment = url.fragment
                target = c?.url ?? session.url
            }
            Workspace.shared.followLink(target, from: session)
        case "scroll":
            if let y = body["y"] as? Double { session.scrollY = y }
            let active = body["active"] as? String
            if session.activeAnchor != active, !session.isEditing { session.activeAnchor = active }
        default: break
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard action.targetFrame?.isMainFrame ?? true, let url = action.request.url else {
            decisionHandler(.allow); return
        }
        if url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" { decisionHandler(.allow); return }
        if let expectedURL, url.isFileURL, url.path == expectedURL.path,
           action.navigationType == .other || action.navigationType == .reload {
            decisionHandler(.allow); return
        }
        // Everything else (script navigations, form posts, target=_blank) goes through FileOne routing.
        decisionHandler(.cancel)
        if let session { Workspace.shared.followLink(url, from: session) }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        isLoaded = true
        if isCentered { evaluateJavaScript("document.body.classList.add('reader')") }
        if let session, session.pendingLocation == nil, session.scrollY > 0 {
            session.pendingLocation = .scroll(session.scrollY)
        }
        applyPendingLocation()
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url, let session { Workspace.shared.followLink(url, from: session) }
        return nil
    }

    // MARK: Page assembly

    static func injectBase(into html: String, base: URL) -> String {
        let tag = "<base href=\"\(escapeAttr(base.absoluteString))\">"
        if let r = html.range(of: "<head[^>]*>", options: [.regularExpression, .caseInsensitive]) {
            var out = html
            out.insert(contentsOf: tag, at: r.upperBound)
            return out
        }
        return tag + html
    }

    static func escapeAttr(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func markdownPage(body: String, base: URL) -> String {
        """
        <!doctype html>
        <html><head><meta charset="utf-8">
        <base href="\(escapeAttr(base.absoluteString))">
        <meta name="color-scheme" content="light dark">
        <style>\(markdownCSS)</style>
        </head><body><article class="markdown-body">
        \(body)
        </article></body></html>
        """
    }

    static let markdownCSS = """
    :root { color-scheme: light dark; --fg: #1d1d1f; --muted: #6e6e73; --border: rgba(0,0,0,.1);
            --code-bg: rgba(0,0,0,.045); --link: #0a64d8; }
    @media (prefers-color-scheme: dark) {
      :root { --fg: #f2f2f7; --muted: #a1a1a6; --border: rgba(255,255,255,.14);
              --code-bg: rgba(255,255,255,.07); --link: #4ea1ff; }
    }
    html, body { background: transparent; margin: 0; }
    body { font: 15px/1.65 -apple-system, BlinkMacSystemFont, "PingFang SC", "Helvetica Neue", sans-serif;
           color: var(--fg); -webkit-font-smoothing: antialiased; }
    .markdown-body { padding: 28px 32px 48px; }
    body.reader .markdown-body { max-width: 1144px; margin: 0 auto; padding-top: 56px; }
    h1, h2, h3, h4, h5, h6 { font-weight: 700; line-height: 1.25; margin: 1.4em 0 .5em; scroll-margin-top: 16px; }
    h1 { font-size: 2em; margin-top: .3em; letter-spacing: -.01em; }
    h2 { font-size: 1.55em; } h3 { font-size: 1.25em; } h4 { font-size: 1.05em; }
    h5, h6 { font-size: .95em; color: var(--muted); }
    p, ul, ol, blockquote, pre, table { margin: 0 0 1em; }
    a { color: var(--link); text-decoration: none; } a:hover { text-decoration: underline; }
    code { font: .88em/1.5 ui-monospace, "SF Mono", Menlo, monospace; background: var(--code-bg);
           padding: .12em .35em; border-radius: 5px; }
    pre { background: var(--code-bg); padding: 12px 14px; border-radius: 8px; overflow-x: auto; }
    pre code { background: none; padding: 0; font-size: .86em; }
    blockquote { margin-left: 0; padding: 0 1em; border-left: 3px solid var(--border); color: var(--muted); }
    img { max-width: 100%; border-radius: 6px; }
    hr { border: 0; border-top: 1px solid var(--border); margin: 2em 0; }
    table { border-collapse: collapse; display: block; overflow-x: auto; }
    th, td { border: 1px solid var(--border); padding: 6px 12px; }
    th { background: var(--code-bg); font-weight: 600; }
    ul.task-list { list-style: none; padding-left: 1.2em; }
    ul.task-list input { margin: 0 .4em 0 -1.2em; }
    li + li { margin-top: .2em; }
    """

    static let bridgeScript = """
    (function(){
      if (window.__foInstalled) return; window.__foInstalled = true;
      var post = function(m){ try { window.webkit.messageHandlers.fileone.postMessage(m); } catch(e){} };
      document.addEventListener('click', function(e){
        if (e.defaultPrevented || e.button !== 0) return;
        var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
        if (!a) return;
        var raw = a.getAttribute('href');
        if (!raw || raw.indexOf('javascript:') === 0) return;
        e.preventDefault();
        post({type: 'link', href: a.href});
      }, true);
      var headings = function(){ return Array.prototype.slice.call(document.querySelectorAll('h1[id],h2[id],h3[id],h4[id],h5[id],h6[id]')); };
      var ticking = false;
      function report(){
        ticking = false;
        var hs = headings(), active = null;
        for (var i = 0; i < hs.length; i++) { if (hs[i].getBoundingClientRect().top <= 96) active = hs[i].id; else break; }
        if (!active && hs.length) active = hs[0].id;
        if ((window.innerHeight + window.scrollY) >= document.documentElement.scrollHeight - 2 && hs.length) {
          var last = hs[hs.length - 1]; if (last.getBoundingClientRect().top < window.innerHeight) active = last.id;
        }
        post({type: 'scroll', y: window.scrollY, active: active});
      }
      window.addEventListener('scroll', function(){ if (!ticking) { ticking = true; requestAnimationFrame(report); } }, {passive: true});
      window.addEventListener('resize', function(){ if (!ticking) { ticking = true; requestAnimationFrame(report); } });
      window.__foScrollTo = function(id){
        var el = document.getElementById(id) || document.getElementsByName(id)[0];
        if (!el) { try { el = document.getElementById(decodeURIComponent(id)); } catch(e){} }
        if (el) el.scrollIntoView({block: 'start'});
        report(); return !!el;
      };
      window.__foSetScroll = function(y){ window.scrollTo(0, y); report(); };
      report();
    })();
    """
}

/// Hosts the tab's cached web view. Only a container that is on screen claims the view, so the
/// outgoing container (e.g. when switching to full-screen reading) can't keep it.
final class WebHostView: NSView {
    var session: DocumentSession?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainActor.assumeIsolated { claim() }
    }

    @MainActor
    func claim() {
        guard window != nil, let session else { return }
        let web = WebViewStore.shared.view(for: session)
        // SwiftUI reuses this host across tabs: drop any other tab's web view so pages never stack.
        for other in subviews where other !== web { other.removeFromSuperview() }
        guard web.superview !== self else { return }
        web.removeFromSuperview()
        web.frame = bounds
        web.autoresizingMask = [.width, .height]
        addSubview(web)
    }
}

struct WebContentView: NSViewRepresentable {
    let session: DocumentSession
    let source: String
    let isMarkdown: Bool
    let zoom: Double
    let version: Int
    // Read so SwiftUI re-runs update when a jump is requested.
    let pendingLocation: PendingLocation?
    /// Full-screen reading centers a comfortable text column inside the full-width view.
    var centered = false

    func makeNSView(context: Context) -> WebHostView {
        let host = WebHostView()
        host.session = session
        return host
    }

    func updateNSView(_ host: WebHostView, context: Context) {
        host.session = session
        host.claim()
        WebViewStore.shared.view(for: session)
            .update(source: source, isMarkdown: isMarkdown, fileURL: session.url, version: version, zoom: zoom,
                    centered: centered)
    }
}
