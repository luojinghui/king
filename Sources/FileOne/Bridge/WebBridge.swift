import Foundation
import WebKit
import KingServices

/// Receives web -> native messages for one surface. Returning a value replies to the page's
/// `postMessage` promise (must be JSON-compatible; nil for fire-and-forget).
@MainActor
protocol WebBridgeClient: AnyObject {
    func bridge(received type: String, body: [String: Any]) async -> Any?
}

/// The `king` script message handler (spec 10 §6). web -> native via
/// `webkit.messageHandlers.king.postMessage(msg)`; native -> web via `window.king.receive(msg)`.
@MainActor
final class WebBridge: NSObject, WKScriptMessageHandlerWithReply {
    static let handlerName = "king"

    weak var webView: WKWebView?
    /// Gets `ready` and every other message.
    weak var client: WebBridgeClient?
    var onReady: ((String) -> Void)?

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        guard let body = message.body as? [String: Any], let type = body["type"] as? String else {
            replyHandler(nil, nil); return
        }
        if (body["v"] as? NSNumber)?.intValue ?? Bridge.version != Bridge.version {
            KingLog.warn("bridge", "unsupported message version in \(type)")
        }
        if type == "ready" {
            onReady?(body["surface"] as? String ?? "")
            replyHandler(nil, nil)
            return
        }
        guard let client else { replyHandler(nil, nil); return }
        Task { @MainActor in
            let reply = await client.bridge(received: type, body: body)
            replyHandler(reply, nil)
        }
    }

    /// Sends a message and returns the surface's reply (nil when unhandled or on error).
    @discardableResult
    func send(_ message: some Encodable) async -> Any? {
        guard let webView, let obj = BridgeJSON.object(message) else { return nil }
        do {
            return try await webView.callAsyncJavaScript("return await window.king.receive(msg)",
                                                         arguments: ["msg": obj], in: nil, contentWorld: .page)
        } catch {
            KingLog.warn("bridge", "send failed: \(error.localizedDescription)")
            return nil
        }
    }
}

/// Weak proxy so the user content controller doesn't retain the bridge (and its web view).
final class WeakBridgeHandler: NSObject, WKScriptMessageHandlerWithReply {
    weak var bridge: WebBridge?
    init(_ bridge: WebBridge) { self.bridge = bridge }

    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
        MainActor.assumeIsolated {
            guard let bridge else { replyHandler(nil, nil); return }
            bridge.userContentController(userContentController, didReceive: message, replyHandler: replyHandler)
        }
    }
}
