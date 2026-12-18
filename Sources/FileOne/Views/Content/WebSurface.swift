import SwiftUI
import WebKit
import KingServices

/// The web surfaces in Resources/Web (PROTOCOL.md "Surfaces").
enum WebSurfaceKind: String {
    case markdown = "md-editor"
    case code = "code-editor"
    case board
    case diff = "diff-view"

    var pageURL: URL { URL(string: "\(AssetRegistry.scheme)://web/\(rawValue).html")! }
}

/// A WKWebView running one web surface and speaking the `king` bridge.
final class KingWebView: WKWebView, WKNavigationDelegate {
    let surface: WebSurfaceKind
    let bridge = WebBridge()
    private(set) var isReady = false
    private var readyWaiters: [CheckedContinuation<Void, Never>] = []
    /// Key equivalents the owner wants before the menu (⌘S, ⇧⌥F, ⌥⌘F). Return true when handled.
    var keyHandler: ((NSEvent) -> Bool)?
    /// Native Finder drops (board). Point is in web client coordinates.
    var fileDropHandler: (([URL], CGPoint) -> Void)?
    /// Link clicks the page tried to navigate to.
    var linkHandler: ((URL) -> Void)?
    /// Trackpad pinch (scale factor > 0) and two-finger double tap (`nil`) at a point in view coordinates
    /// (top-left origin). Set by surfaces that zoom themselves (the board); otherwise pinch is ignored.
    var magnifyHandler: ((_ scale: Double?, _ point: CGPoint) -> Void)?
    private var themeObserver: UUID?

    init(surface: WebSurfaceKind) {
        self.surface = surface
        let config = WKWebViewConfiguration()
        config.preferences.isElementFullscreenEnabled = false
        config.setURLSchemeHandler(KingAssetSchemeHandler.shared, forURLScheme: AssetRegistry.scheme)
        let controller = WKUserContentController()
        config.userContentController = controller
        super.init(frame: .zero, configuration: config)
        controller.addScriptMessageHandler(WeakBridgeHandler(bridge), contentWorld: .page, name: WebBridge.handlerName)
        bridge.webView = self
        bridge.onReady = { [weak self] _ in self?.didBecomeReady() }
        navigationDelegate = self
        allowsMagnification = false
        allowsBackForwardNavigationGestures = false
        setValue(false, forKey: "drawsBackground")
        if surface == .board { registerForDraggedTypes([.fileURL]) }
        load(URLRequest(url: surface.pageURL))
        themeObserver = ThemeService.shared.addObserver { [weak self] payload in
            guard let self, self.isReady else { return }
            Task { await self.bridge.send(Self.themeMessage(payload)) }
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    deinit {
        if let id = themeObserver { MainActor.assumeIsolated { ThemeService.shared.removeObserver(id) } }
    }

    static func themeMessage(_ payload: [String: Any]) -> ThemeSetMessage {
        ThemeSetMessage(theme: payload["theme"] as? String ?? "paper", dark: payload["appearance"] as? String == "dark")
    }

    static var currentTheme: ThemeSetMessage { themeMessage(ThemeService.shared.webPayload) }

    private func didBecomeReady() {
        guard !isReady else { return }
        isReady = true
        let waiters = readyWaiters
        readyWaiters = []
        waiters.forEach { $0.resume() }
    }

    /// Suspends until the surface posted `ready`.
    func waitUntilReady() async {
        if isReady { return }
        await withCheckedContinuation { readyWaiters.append($0) }
    }

    /// Sends once ready and returns the reply.
    @discardableResult
    func send(_ message: some Encodable) async -> Any? {
        await waitUntilReady()
        return await bridge.send(message)
    }

    // MARK: Events

    override func magnify(with event: NSEvent) {
        magnifyHandler?(1 + event.magnification, topLeftPoint(event))
    }

    override func smartMagnify(with event: NSEvent) {
        magnifyHandler?(nil, topLeftPoint(event))
    }

    private func topLeftPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return isFlipped ? p : CGPoint(x: p.x, y: bounds.height - p.y)
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder.map({ ($0 as? NSView)?.isDescendant(of: self) ?? false }) == true,
           keyHandler?(event) == true { return true }
        // WebKit claims ⌘E and others; King's menu wins for app shortcuts.
        if PreviewWebView.isAppShortcut(event), NSApp.mainMenu?.performKeyEquivalent(with: event) == true { return true }
        return super.performKeyEquivalent(with: event)
    }

    // MARK: Finder drops (board): handled natively so files are copied to 附件/ first.

    private func externalFiles(_ info: NSDraggingInfo) -> [URL]? {
        guard fileDropHandler != nil, info.draggingSource == nil else { return nil }
        let urls = info.draggingPasteboard.readObjects(forClasses: [NSURL.self],
                                                       options: [.urlReadingFileURLsOnly: true]) as? [URL]
        return (urls?.isEmpty ?? true) ? nil : urls
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        externalFiles(sender) != nil ? .copy : super.draggingEntered(sender)
    }

    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        externalFiles(sender) != nil ? .copy : super.draggingUpdated(sender)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        guard let urls = externalFiles(sender) else { return super.performDragOperation(sender) }
        let p = convert(sender.draggingLocation, from: nil)
        fileDropHandler?(urls, CGPoint(x: p.x, y: isFlipped ? p.y : bounds.height - p.y))
        return true
    }

    // MARK: Navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        let isMain = action.targetFrame?.isMainFrame ?? false
        if url.scheme == AssetRegistry.scheme || url.scheme == "about" || url.scheme == "blob" || url.scheme == "data" {
            // The page itself, or iframes (HTML split preview, board embeds).
            decisionHandler(isMain && url != surface.pageURL ? .cancel : .allow)
            return
        }
        decisionHandler(.cancel)
        if action.navigationType == .linkActivated || isMain { linkHandler?(url) }
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        KingLog.warn("web", "web content process terminated, reloading \(surface.pageURL.lastPathComponent)")
        isReady = false
        load(URLRequest(url: surface.pageURL))
    }
}

/// Something that owns a pooled web view (one per document session).
@MainActor
protocol WebSurfaceOwner: AnyObject {
    var webView: KingWebView { get }
    /// Called before the owner is dropped from the pool.
    func detach()
}

/// Keeps one warm web view per surface ready (spec 10 §4 `WebSurfacePool`) plus a few per-session
/// views so going back to a document keeps its cursor and undo history.
@MainActor
final class WebSurfacePool {
    static let shared = WebSurfacePool()
    static let ownerLimit = 6

    private var spares: [WebSurfaceKind: KingWebView] = [:]
    private var owners: [UUID: WebSurfaceOwner] = [:]
    private var order: [UUID] = []

    /// A ready-to-load view for `surface`; the next spare warms up in the background.
    func take(_ surface: WebSurfaceKind) -> KingWebView {
        let view = spares.removeValue(forKey: surface) ?? KingWebView(surface: surface)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self, self.spares[surface] == nil else { return }
            self.spares[surface] = KingWebView(surface: surface)
        }
        return view
    }

    func owner(_ id: UUID) -> WebSurfaceOwner? { owners[id] }

    /// Live owners of one type (e.g. every open board).
    func owners<T: WebSurfaceOwner>(of type: T.Type) -> [T] { owners.values.compactMap { $0 as? T } }

    func owner<T: WebSurfaceOwner>(_ id: UUID, make: () -> T) -> T {
        if let o = owners[id] as? T { touch(id); return o }
        if owners[id] != nil { release(id) }
        let o = make()
        owners[id] = o
        touch(id)
        evict()
        return o
    }

    func release(_ id: UUID) {
        order.removeAll { $0 == id }
        guard let o = owners.removeValue(forKey: id) else { return }
        o.detach()
        o.webView.removeFromSuperview()
    }

    private func touch(_ id: UUID) {
        order.removeAll { $0 == id }
        order.insert(id, at: 0)
    }

    private func evict() {
        while order.count > Self.ownerLimit, let victim = order.last(where: { owners[$0]?.webView.window == nil }) {
            release(victim)
        }
    }
}

/// Places an owner's web view in the hierarchy; only an on-screen host claims it.
final class WebSurfaceHostView: NSView {
    var owner: WebSurfaceOwner?

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        MainActor.assumeIsolated { claim() }
    }

    @MainActor
    func claim() {
        guard window != nil, let view = owner?.webView else { return }
        for other in subviews where other !== view { other.removeFromSuperview() }
        guard view.superview !== self else { return }
        view.removeFromSuperview()
        view.frame = bounds
        view.autoresizingMask = [.width, .height]
        addSubview(view)
    }
}
