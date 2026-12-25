import AppKit
import KingServices
import Observation
import WebKit
import FileOneCore

/// One heading of the page in the built-in browser (inspector 「大纲」).
struct BrowseHeading: Identifiable, Equatable {
    /// Index assigned in the page (`data-king-h`).
    var id: String
    var level: Int
    var title: String
}

/// A page of the built-in browser (sidebar 「浏览」). Owns its web view so switching away and back keeps
/// the page, its scroll position and its own back / forward history.
@MainActor @Observable
final class BrowsePage: Identifiable {
    let id: UUID
    private(set) var url: URL?
    private(set) var title: String
    /// Text in the address field (follows the page; edited freely while focused).
    var address: String
    private(set) var isLoading = false
    private(set) var progress: Double = 0
    private(set) var canGoBack = false
    private(set) var canGoForward = false
    private(set) var outline: [BrowseHeading] = []
    var activeHeading: String?
    private(set) var loadError: String?
    /// Bumped to move keyboard focus into the address field.
    private(set) var addressFocusRequest = 0

    @ObservationIgnored private var web: BrowseWebView?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored var onChange: (() -> Void)?

    init(id: UUID = UUID(), url: URL? = nil, title: String = "") {
        self.id = id
        self.url = url
        self.title = title
        self.address = url?.absoluteString ?? ""
    }

    var displayTitle: String {
        if !title.isEmpty { return title }
        return url?.host() ?? L("New Tab", zh: "新标签页")
    }

    var isBlank: Bool { url == nil }

    /// Created on first use; a restored page loads its last URL then.
    var webView: BrowseWebView {
        if let web { return web }
        let w = BrowseWebView(page: self)
        web = w
        observe(w)
        if let url { w.load(URLRequest(url: url)) }
        return w
    }

    var hasWebView: Bool { web != nil }

    private func observe(_ w: WKWebView) {
        observations = [
            w.observe(\.title, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.syncFromWebView() }
            },
            w.observe(\.url, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.syncFromWebView() }
            },
            w.observe(\.isLoading, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.syncFromWebView() }
            },
            w.observe(\.estimatedProgress, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.progress = w.estimatedProgress }
            },
            w.observe(\.canGoBack, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.canGoBack = w.canGoBack }
            },
            w.observe(\.canGoForward, options: [.new]) { [weak self] w, _ in
                MainActor.assumeIsolated { self?.canGoForward = w.canGoForward }
            },
        ]
    }

    private func syncFromWebView() {
        guard let web else { return }
        isLoading = web.isLoading
        if let u = web.url, u != url {
            url = u
            address = u.absoluteString
            onChange?()
        }
        let t = web.title ?? ""
        if !t.isEmpty, t != title {
            title = t
            onChange?()
        }
    }

    // MARK: Navigation

    /// Loads what was typed in the address field: a URL, a host (https is added) or a search.
    func submitAddress() {
        guard let target = Self.resolve(address) else { return }
        load(target)
    }

    func load(_ target: URL) {
        loadError = nil
        url = target
        address = target.absoluteString
        outline = []
        activeHeading = nil
        if web == nil { _ = webView } else { webView.load(URLRequest(url: target)) }
        onChange?()
    }

    func reload() { loadError = nil; web?.reload() }
    func stopLoading() { web?.stopLoading() }
    func goBack() { web?.goBack() }
    func goForward() { web?.goForward() }
    func focusAddress() { addressFocusRequest += 1 }

    fileprivate func didFail(_ error: Error) {
        let ns = error as NSError
        // Cancelled navigations (a new load replaced the old one) and plug-in handled loads aren't errors.
        if ns.domain == NSURLErrorDomain && ns.code == NSURLErrorCancelled { return }
        if ns.domain == "WebKitErrorDomain" && ns.code == 102 { return }
        loadError = ns.localizedDescription
    }

    fileprivate func didStart() { loadError = nil }

    fileprivate func updateOutline(_ items: [BrowseHeading]) {
        if items != outline { outline = items }
    }

    /// Text in the address field → URL. Keeps explicit schemes, adds https:// to hosts, http:// to
    /// localhost / IP addresses with a port, and turns everything else into a web search.
    static func resolve(_ raw: String) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let lower = text.lowercased()
        if ["http://", "https://", "file://", "about:", "data:"].contains(where: { lower.hasPrefix($0) }) {
            return URL(string: text) ?? URL(string: text.addingPercentEncoding(withAllowedCharacters: .urlFragmentAllowed) ?? "")
        }
        if text.hasPrefix("/") || text.hasPrefix("~/") {
            return URL(fileURLWithPath: (text as NSString).expandingTildeInPath)
        }
        if !text.contains(" ") {
            let host = text.split(separator: "/", maxSplits: 1).first.map(String.init) ?? text
            let isLocal = host.hasPrefix("localhost") || host.range(of: #"^\d{1,3}(\.\d{1,3}){3}(:\d+)?$"#, options: .regularExpression) != nil
            if isLocal { return URL(string: "http://" + text) }
            if host.contains("."), let u = URL(string: "https://" + text), u.host() != nil { return u }
        }
        var c = URLComponents(string: "https://www.bing.com/search")!
        c.queryItems = [URLQueryItem(name: "q", value: text)]
        return c.url
    }

    // MARK: Outline

    func scroll(to heading: BrowseHeading) {
        activeHeading = heading.id
        web?.evaluateJavaScript("window.__kingScrollTo && window.__kingScrollTo(\(Self.jsString(heading.id)))")
    }

    // MARK: AI snapshot

    /// File the AI assistant reads: title, URL and the page's visible text.
    var snapshotURL: URL {
        BrowserStore.snapshotFolder.appendingPathComponent("\(id.uuidString).md")
    }

    /// Writes the current page text to `snapshotURL` (the AI turn waits for it).
    func writeSnapshot() async {
        var text = ""
        if let web, let body = try? await web.evaluateJavaScript("document.body ? document.body.innerText : ''") as? String {
            text = body
        }
        if text.count > 200_000 { text = String(text.prefix(200_000)) + L("\n\n…(Content truncated)", zh: "\n\n…（内容过长，已截断）") }
        let doc = L("# \(displayTitle)\n\nURL: \(url?.absoluteString ?? "")\n\n---\n\n\(text)\n", zh: "# \(displayTitle)\n\n网址：\(url?.absoluteString ?? "")\n\n---\n\n\(text)\n")
        try? FileManager.default.createDirectory(at: BrowserStore.snapshotFolder, withIntermediateDirectories: true)
        try? Data(doc.utf8).write(to: snapshotURL, options: .atomic)
    }

    func close() {
        observations = []
        web?.stopLoading()
        web?.removeFromSuperview()
        web = nil
        try? FileManager.default.removeItem(at: snapshotURL)
    }

    static func jsString(_ s: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [s])
        let arr = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(arr.dropFirst().dropLast())
    }
}

/// The open browser pages, persisted (id, URL, title) so they come back after a restart.
@MainActor @Observable
final class BrowserStore {
    private(set) var pages: [BrowsePage] = []
    @ObservationIgnored private let key = "king.browse.pages"

    nonisolated static var snapshotFolder: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("King/Browse", isDirectory: true)
    }

    private struct Stored: Codable {
        var id: UUID
        var url: String?
        var title: String
    }

    init() {
        let stored = (UserDefaults.standard.data(forKey: key))
            .flatMap { try? JSONDecoder().decode([Stored].self, from: $0) } ?? []
        pages = stored.map { BrowsePage(id: $0.id, url: $0.url.flatMap(URL.init(string:)), title: $0.title) }
        pages.forEach(attach)
    }

    func page(_ id: UUID) -> BrowsePage? { pages.first { $0.id == id } }

    /// The page whose AI snapshot is `url`, if any.
    func page(snapshot url: URL) -> BrowsePage? {
        let path = url.standardizedFileURL.path
        return pages.first { $0.snapshotURL.standardizedFileURL.path == path }
    }

    @discardableResult
    func add() -> BrowsePage {
        let p = BrowsePage()
        attach(p)
        pages.append(p)
        save()
        return p
    }

    func remove(_ id: UUID) {
        guard let i = pages.firstIndex(where: { $0.id == id }) else { return }
        pages.remove(at: i).close()
        save()
    }

    /// Puts a page right before `target` (nil = last).
    func place(_ id: UUID, before target: UUID?) {
        let ids = pages.map(\.id)
        let placed = ListReorder.place(id, before: target, in: ids)
        guard placed != ids else { return }
        pages = placed.compactMap(page)
        save()
    }

    private func attach(_ p: BrowsePage) {
        p.onChange = { [weak self] in self?.save() }
    }

    func save() {
        let stored = pages.map { Stored(id: $0.id, url: $0.url?.absoluteString, title: $0.title) }
        if let data = try? JSONEncoder().encode(stored) { UserDefaults.standard.set(data, forKey: key) }
    }
}

private final class BrowseMessageHandler: NSObject, WKScriptMessageHandler {
    weak var page: BrowsePage?
    init(_ page: BrowsePage) { self.page = page }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else { return }
        MainActor.assumeIsolated {
            switch type {
            case "outline":
                let raw = body["items"] as? [[String: Any]] ?? []
                let items = raw.compactMap { d -> BrowseHeading? in
                    guard let id = d["id"] as? String, let title = d["title"] as? String else { return nil }
                    return BrowseHeading(id: id, level: (d["level"] as? Int) ?? 1, title: title)
                }
                page?.updateOutline(items)
            case "active":
                let id = body["id"] as? String
                if page?.activeHeading != id { page?.activeHeading = id }
            default:
                break
            }
        }
    }
}

/// WKWebView for a browser page: King's shortcuts win, pages open in place (target=_blank too).
final class BrowseWebView: WKWebView, WKNavigationDelegate, WKUIDelegate {
    weak var page: BrowsePage?
    let nativeFindState = NativeFindState()

    init(page: BrowsePage) {
        self.page = page
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.preferences.isElementFullscreenEnabled = true
        let controller = WKUserContentController()
        controller.addUserScript(WKUserScript(source: Self.outlineScript, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        config.userContentController = controller
        super.init(frame: .zero, configuration: config)
        controller.add(BrowseMessageHandler(page), name: "king")
        navigationDelegate = self
        uiDelegate = self
        allowsBackForwardNavigationGestures = true
        allowsMagnification = true
        // A desktop Safari user agent so sites don't serve a reduced page.
        customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
    }

    required init?(coder: NSCoder) { fatalError() }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if PreviewWebView.isAppShortcut(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        if flags == .command, ["l", "r", "t"].contains(key), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        MainActor.assumeIsolated { page?.didStart() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { page?.didFail(error) }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        MainActor.assumeIsolated { page?.didFail(error) }
    }

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        // Schemes WebKit can't show (mailto:, tel:, app links) go to the system.
        if let url = action.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "file", "about", "data", "blob", "javascript"].contains(scheme) {
            NSWorkspace.shared.open(url)
            decisionHandler(.cancel)
            return
        }
        decisionHandler(.allow)
    }

    // MARK: WKUIDelegate

    /// target=_blank and window.open load in this page instead of being dropped.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if action.targetFrame == nil, let url = action.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? L("Web Page", zh: "网页")
        alert.informativeText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void) {
        let alert = NSAlert()
        alert.messageText = frame.request.url?.host() ?? L("Web Page", zh: "网页")
        alert.informativeText = message
        alert.addButton(withTitle: L("OK", zh: "好"))
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }

    func webView(_ webView: WKWebView, runOpenPanelWith parameters: WKOpenPanelParameters,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor ([URL]?) -> Void) {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = parameters.allowsMultipleSelection
        panel.canChooseDirectories = parameters.allowsDirectories
        completionHandler(panel.runModal() == .OK ? panel.urls : nil)
    }

    /// Collects h1–h4 (visible, non-empty), posts them as the outline, and reports the heading at the
    /// top of the viewport while scrolling. Re-collects (debounced) when the page changes.
    static let outlineScript = #"""
    (function () {
      if (window.__kingOutlineInstalled) return;
      window.__kingOutlineInstalled = true;
      var post = function (m) { try { window.webkit.messageHandlers.king.postMessage(m); } catch (e) {} };
      var heads = [], last = '';
      var collect = function () {
        var list = document.querySelectorAll('h1, h2, h3, h4');
        heads = []; var items = [];
        for (var i = 0; i < list.length; i++) {
          var h = list[i];
          var title = (h.innerText || h.textContent || '').replace(/\s+/g, ' ').trim();
          if (!title || h.getClientRects().length === 0) continue;
          if (!h.hasAttribute('data-king-h')) h.setAttribute('data-king-h', 'k' + i + '-' + Math.random().toString(36).slice(2, 7));
          var id = h.getAttribute('data-king-h');
          heads.push(h);
          items.push({ id: id, level: parseInt(h.tagName.substring(1), 10), title: title.slice(0, 120) });
        }
        var key = JSON.stringify(items);
        if (key !== last) { last = key; post({ type: 'outline', items: items }); }
        active();
      };
      var activeID = null;
      var active = function () {
        var cur = null;
        for (var i = 0; i < heads.length; i++) {
          if (heads[i].getBoundingClientRect().top <= 80) cur = heads[i]; else break;
        }
        var id = cur ? cur.getAttribute('data-king-h') : (heads[0] ? heads[0].getAttribute('data-king-h') : null);
        if (id !== activeID) { activeID = id; post({ type: 'active', id: id }); }
      };
      window.__kingScrollTo = function (id) {
        var el = document.querySelector('[data-king-h="' + id + '"]');
        if (el) el.scrollIntoView({ behavior: 'smooth', block: 'start' });
      };
      var timer = null;
      var schedule = function () { clearTimeout(timer); timer = setTimeout(collect, 600); };
      new MutationObserver(schedule).observe(document.documentElement, { childList: true, subtree: true });
      var ticking = false;
      window.addEventListener('scroll', function () {
        if (ticking) return; ticking = true;
        requestAnimationFrame(function () { ticking = false; active(); });
      }, { passive: true, capture: true });
      window.addEventListener('load', collect);
      collect();
    })();
    """#
}

extension BrowseWebView: FindTarget {
    func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
        await nativeFind(q, index: index, state: nativeFindState)
    }

    func clearFind() { clearNativeFind(state: nativeFindState) }
}
