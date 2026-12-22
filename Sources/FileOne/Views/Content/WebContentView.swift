import SwiftUI
import WebKit
import FileOneCore

/// Keeps one WKWebView per document session so going back preserves scroll and avoids reloads.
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

    func existing(_ id: UUID) -> PreviewWebView? { views[id] }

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
    /// Rendered Markdown (find highlights in the page) versus a user HTML page (WebKit find).
    private(set) var isMarkdownPage = false
    let nativeFindState = NativeFindState()
    /// HTML text editing: elements become editable when clicked.
    private var isEditingPage = false
    private var editBaseline = ""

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

    /// King's shortcuts win even when a page has focus (WebKit uses ⌘E and ⌘G for its own find,
    /// and ⌘[ / ⌘] for page history).
    static func isAppShortcut(_ event: NSEvent) -> Bool {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        switch flags {
        case .command: return ["e", "s", "w", "f", "g", "k", "[", "]", "\\", "\r"].contains(key)
        case [.command, .shift]: return ["g", "w"].contains(key)
        case [.command, .control]: return key == "f"
        case [.command, .option]: return key == "i"
        default: return false
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if Self.isAppShortcut(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    @MainActor
    func update(source: String, isMarkdown: Bool, fileURL: URL, version: Int, zoom: Double, centered: Bool = false,
                editing: Bool = false) {
        if abs(pageZoom - zoom) > 0.001 {
            pageZoom = zoom
            evaluateJavaScript("window.__foInvalidate && window.__foInvalidate()")
        }
        let key = "\(fileURL.path)|\(version)|\(source.hashValue)|\(isMarkdown)"
        if editing != isEditingPage {
            isEditingPage = editing
            if editing {
                // The page must show exactly the baseline the edits are matched against.
                editBaseline = source
                if key != loadedKey {
                    loadedKey = key
                    isLoaded = false
                    load(source: source, isMarkdown: isMarkdown, fileURL: fileURL)   // didFinish starts editing
                    return
                }
            } else {
                // The page DOM carries the edits; reload what is on disk.
                loadedKey = nil
            }
            if isLoaded { applyEditMode() }
        }
        // While editing, the page is the document: autosaves must not reload it.
        if isEditingPage { return }
        if isMarkdown, centered != isCentered {
            // Toggle the column style in place, so entering reading mode doesn't reload the page.
            isCentered = centered
            evaluateJavaScript("document.body.classList.toggle('reader', \(centered))")
        }
        isMarkdownPage = isMarkdown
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
    private func applyEditMode() {
        if isEditingPage {
            let json = (try? JSONSerialization.data(withJSONObject: [editBaseline]))
                .flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
            evaluateJavaScript(Self.editScript)
            evaluateJavaScript("window.__foEdit.start(\(json)[0])")
        } else {
            evaluateJavaScript("window.__foEdit && window.__foEdit.stop()")
        }
    }

    /// The HTML source with the text edits made on the page applied, or nil when nothing changed
    /// or the page isn't editable.
    @MainActor
    func collectHTMLEdits(_ completion: @escaping @MainActor (String?) -> Void) {
        guard isEditingPage, isLoaded else { completion(nil); return }
        evaluateJavaScript("window.__foEdit ? window.__foEdit.collect() : null") { result, _ in
            MainActor.assumeIsolated { completion(result as? String) }
        }
    }

    /// Leaves visual editing without a SwiftUI update (switching to the source editor); the next
    /// visual session reloads the page from the draft.
    @MainActor
    func endPageEditing() {
        guard isEditingPage else { return }
        isEditingPage = false
        loadedKey = nil
        if isLoaded { applyEditMode() }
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
        case .block(let json):
            // JSON is valid JS; "</" can't occur outside a script tag here.
            evaluateJavaScript("window.__foScrollToBlock && window.__foScrollToBlock(\(json))")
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
        case "htmlDraft":
            guard session.isEditing, let html = body["html"] as? String, html != session.draft else { return }
            session.draftDidChange(html)
        case "htmlEditFailed":
            session.saveError = "Some edits couldn't be matched to the HTML source and weren't saved. "
                + "Elements created by scripts can't be edited."
        case "scroll":
            // A page that is still loading reports the top; that must not replace the saved position.
            guard isLoaded else { return }
            if let y = body["y"] as? Double { session.scrollY = y }
            if !session.isEditing, let anchor = body["anchor"] as? [String: Any] { session.previewAnchor = anchor }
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
        if isEditingPage { applyEditMode() }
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
    /* Page margins match the Markdown editor (editor/src/host.css). */
    .markdown-body { box-sizing: border-box; max-width: 1208px; margin: 0 auto; padding: 28px 48px 48px; }
    body.reader .markdown-body { padding-top: 56px; }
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

    /// Click-to-edit for HTML pages. Clicking text makes that element editable (plain text only);
    /// edits are written back by splicing the element's original markup in the source, or, when
    /// that markup isn't unique, by locating the element in a script-free parse of the source.
    static let editScript = """
    (function(){
      if (window.__foEdit) return;
      var post = function(m){ try { window.webkit.messageHandlers.fileone.postMessage(m); } catch(e){} };
      var on = false, source = '', records = [], nextId = 1, timer = null, style = null, hoverEl = null;
      function hasText(el){
        for (var n = el.firstChild; n; n = n.nextSibling) if (n.nodeType === 3 && n.nodeValue.trim()) return true;
        return false;
      }
      function pick(t){
        for (var el = t && t.nodeType === 1 ? t : t && t.parentElement; el && el !== document.body && el !== document.documentElement; el = el.parentElement) {
          if (/^(SCRIPT|STYLE|NOSCRIPT|TEXTAREA|INPUT|SELECT|OPTION|svg)$/i.test(el.tagName)) return null;
          if (hasText(el)) return el;
        }
        return null;
      }
      function path(el){
        var p = [];
        for (; el && el !== document.documentElement; el = el.parentElement) {
          var i = 0; for (var s = el.previousElementSibling; s; s = s.previousElementSibling) i++;
          p.unshift(i);
        }
        return p;
      }
      function clean(node){
        node.removeAttribute('contenteditable'); node.removeAttribute('data-fo-id');
        node.removeAttribute('data-fo-hover'); node.removeAttribute('spellcheck');
      }
      // Markup of an element as the source had it: nested edited elements get their old content back.
      function originalHTML(el){
        var c = el.cloneNode(true);
        c.querySelectorAll('[data-fo-id]').forEach(function(n){
          var r = records.find(function(r){ return String(r.id) === n.getAttribute('data-fo-id'); });
          if (r) n.innerHTML = r.oldHTML;
        });
        c.querySelectorAll('[contenteditable],[data-fo-id],[data-fo-hover]').forEach(clean);
        return c.innerHTML;
      }
      function currentHTML(el){
        var c = el.cloneNode(true);
        c.querySelectorAll('[contenteditable],[data-fo-id],[data-fo-hover]').forEach(clean);
        return c.innerHTML;
      }
      function activate(el, x, y){
        if (!el.hasAttribute('data-fo-id')) {
          var inner = records.filter(function(r){ return el.contains(r.el); });
          var rec = { id: nextId++, el: el, path: path(el), oldHTML: originalHTML(el) };
          rec.oldText = (function(){ var d = document.createElement('div'); d.innerHTML = rec.oldHTML; return d.textContent; })();
          inner.forEach(function(r){ clean(r.el); });
          records = records.filter(function(r){ return inner.indexOf(r) < 0; });
          records.push(rec);
          el.setAttribute('data-fo-id', rec.id);
        }
        records.forEach(function(r){ if (r.el !== el) r.el.removeAttribute('contenteditable'); });
        el.setAttribute('contenteditable', 'plaintext-only');
        el.setAttribute('spellcheck', 'false');
        el.focus();
        var range = document.caretRangeFromPoint && document.caretRangeFromPoint(x, y);
        if (range && el.contains(range.startContainer)) {
          var sel = window.getSelection(); sel.removeAllRanges(); sel.addRange(range);
        }
      }
      function collect(){
        var out = source, failed = false, rest = [];
        records.forEach(function(r){
          var now = currentHTML(r.el);
          if (now === r.oldHTML) return;
          var first = out.indexOf(r.oldHTML);
          if (r.oldHTML && first >= 0 && out.indexOf(r.oldHTML, first + 1) < 0) {
            out = out.slice(0, first) + now + out.slice(first + r.oldHTML.length);
          } else {
            rest.push({ r: r, html: now });
          }
        });
        if (rest.length) {
          var doc = new DOMParser().parseFromString(out, 'text/html');
          rest.forEach(function(e){
            var node = doc.documentElement;
            for (var i = 0; node && i < e.r.path.length; i++) node = node.children[e.r.path[i]];
            if (node && node.textContent.trim() === e.r.oldText.trim()) node.innerHTML = e.html; else failed = true;
          });
          var m = out.match(/^[\\s\\S]*?(?=<html[\\s>])/i);
          out = (m ? m[0] : '<!DOCTYPE html>\\n') + doc.documentElement.outerHTML + '\\n';
        }
        if (failed) post({ type: 'htmlEditFailed' });
        return out === source ? null : out;
      }
      function schedule(){
        clearTimeout(timer);
        timer = setTimeout(function(){ var html = collect(); post({ type: 'htmlDraft', html: html === null ? source : html }); }, 400);
      }
      function down(e){
        if (!on || e.button !== 0) return;
        var editing = e.target.closest && e.target.closest('[contenteditable]');
        if (editing) return;
        var el = pick(e.target);
        e.preventDefault(); e.stopImmediatePropagation();
        if (el) activate(el, e.clientX, e.clientY);
      }
      function block(e){
        if (!on) return;
        // Links and page scripts stay inert while editing.
        if (!(e.target.closest && e.target.closest('[contenteditable]')) || e.target.closest('a[href]')) e.preventDefault();
        e.stopImmediatePropagation();
      }
      function move(e){
        if (!on) return;
        var el = pick(e.target);
        if (el === hoverEl) return;
        if (hoverEl) hoverEl.removeAttribute('data-fo-hover');
        hoverEl = el;
        if (el && !el.hasAttribute('contenteditable')) el.setAttribute('data-fo-hover', '');
      }
      window.addEventListener('mousedown', down, true);
      window.addEventListener('click', block, true);
      window.addEventListener('dblclick', block, true);
      window.addEventListener('submit', block, true);
      window.addEventListener('mousemove', move, true);
      window.addEventListener('input', function(){ if (on) schedule(); }, true);
      window.__foEdit = {
        start: function(src){
          source = src; on = true; records = [];
          if (!style) {
            style = document.createElement('style');
            style.textContent = '[data-fo-hover]{outline:1px dashed rgba(10,100,216,.55)!important;outline-offset:2px;cursor:text!important}' +
              '[contenteditable]{outline:2px solid rgba(10,100,216,.75)!important;outline-offset:2px;cursor:text!important}' +
              'html.fo-editing a{cursor:text!important}';
          }
          document.head.appendChild(style);
          document.documentElement.classList.add('fo-editing');
        },
        stop: function(){
          on = false; clearTimeout(timer);
          document.querySelectorAll('[contenteditable],[data-fo-id],[data-fo-hover]').forEach(clean);
          records = []; hoverEl = null;
          if (style && style.parentNode) style.parentNode.removeChild(style);
          document.documentElement.classList.remove('fo-editing');
        },
        collect: collect
      };
    })();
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
      // Scrolling must stay cheap: heading offsets are measured once (again after resizes and image
      // loads), Swift hears about the active heading only when it changes, and about the scroll
      // position once scrolling pauses.
      var heads = null, offsets = null, lastActive, idle = null, ticking = false;
      function measure(){
        heads = Array.prototype.slice.call(document.querySelectorAll('h1[id],h2[id],h3[id],h4[id],h5[id],h6[id]'));
        var y = window.scrollY;
        offsets = heads.map(function(h){ return h.getBoundingClientRect().top + y; });
      }
      function invalidate(){ offsets = null; schedule(); }
      function activeAt(y){
        if (!offsets) measure();
        var active = null;
        for (var i = 0; i < offsets.length; i++) { if (offsets[i] - y <= 96) active = heads[i].id; else break; }
        if (!active && heads.length) active = heads[0].id;
        var doc = document.documentElement;
        if (heads.length && window.innerHeight + y >= doc.scrollHeight - 2 &&
            offsets[offsets.length - 1] - y < window.innerHeight) active = heads[heads.length - 1].id;
        return active;
      }
      function report(){
        ticking = false;
        var y = window.scrollY, active = activeAt(y);
        if (active !== lastActive) { lastActive = active; post({type: 'scroll', y: y, active: active}); }
        clearTimeout(idle);
        idle = setTimeout(function(){ post({type: 'scroll', y: window.scrollY, active: lastActive, anchor: anchor()}); }, 120);
      }
      // Markdown: the first top-level block at the top of the viewport, so the editor can open at
      // the same place. `text` is a whitespace-free fingerprint used to find the block again.
      function anchor(){
        var article = document.querySelector('article.markdown-body');
        if (!article) return null;
        var blocks = article.children;
        for (var i = 0; i < blocks.length; i++) {
          var r = blocks[i].getBoundingClientRect();
          if (r.bottom > 1) {
            return {index: i, offset: Math.max(0, -r.top), y: window.scrollY,
                    text: (blocks[i].textContent || '').replace(/\\s+/g, '').slice(0, 32)};
          }
        }
        return {index: blocks.length, offset: 0, y: window.scrollY, text: ''};
      }
      function schedule(){ if (!ticking) { ticking = true; requestAnimationFrame(report); } }
      window.addEventListener('scroll', schedule, {passive: true});
      window.addEventListener('resize', invalidate);
      window.addEventListener('load', invalidate, true);
      window.__foScrollTo = function(id){
        var el = document.getElementById(id) || document.getElementsByName(id)[0];
        if (!el) { try { el = document.getElementById(decodeURIComponent(id)); } catch(e){} }
        if (el) el.scrollIntoView({block: 'start'});
        offsets = null; report(); return !!el;
      };
      window.__foInvalidate = invalidate;
      window.__foSetScroll = function(y){ window.scrollTo(0, y); offsets = null; report(); };
      // Markdown: scrolls a top-level block (see anchor()) back to the top, found by index and text
      // fingerprint; images and code blocks may settle a frame later, so it is applied twice.
      window.__foScrollToBlock = function(a){
        var article = document.querySelector('article.markdown-body');
        if (!article || !a) return;
        var fp = function(el){ return (el.textContent || '').replace(/\\s+/g, '').slice(0, 32); };
        var apply = function(){
          var blocks = article.children, el = null, want = (a.text || '').slice(0, 16);
          if (want) {
            for (var d = 0; d < 24 && !el; d++) {
              var cands = d ? [a.index - d, a.index + d] : [a.index];
              for (var k = 0; k < cands.length; k++) {
                var b = blocks[cands[k]];
                if (b && fp(b).indexOf(want) >= 0) { el = b; break; }
              }
            }
          }
          if (!el) el = blocks[Math.min(a.index, blocks.length - 1)];
          if (!el) { window.scrollTo(0, a.y || 0); return; }
          var top = el.getBoundingClientRect().top + window.scrollY;
          window.scrollTo(0, top + Math.min(a.offset || 0, el.offsetHeight));
        };
        apply(); requestAnimationFrame(function(){ apply(); offsets = null; report(); });
      };
      report();
    })();
    """
}

/// Hosts the session's cached web view. Only a container that is on screen claims the view, so the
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
        // SwiftUI reuses this host across documents: drop any other web view so pages never stack.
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
    /// HTML pages: click-to-edit text.
    var editing = false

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
                    centered: centered, editing: editing)
    }
}
