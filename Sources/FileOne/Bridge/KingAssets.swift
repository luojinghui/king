import Foundation
import WebKit
import CryptoKit
import UniformTypeIdentifiers
import KingServices

/// Location of the built web surfaces (`web/` → `Resources/Web`).
enum WebAssets {
    static let directory: URL? = {
        if let res = Bundle.main.resourceURL?.appendingPathComponent("Web", isDirectory: true),
           FileManager.default.fileExists(atPath: res.appendingPathComponent("md-editor.js").path) {
            return res
        }
        // `swift run` has no app bundle: use the copy in the source tree.
        var dir = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { dir.deleteLastPathComponent() }
        let dev = dir.appendingPathComponent("Resources/Web", isDirectory: true)
        return FileManager.default.fileExists(atPath: dev.appendingPathComponent("md-editor.js").path) ? dev : nil
    }()
}

/// Ids the `king-asset://` scheme may serve. Only files native registered (cards, open documents)
/// or library files resolvable by their stable UUID are reachable; arbitrary paths never are.
@MainActor
final class AssetRegistry {
    static let shared = AssetRegistry()
    nonisolated static let scheme = "king-asset"

    private var files: [String: URL] = [:]
    private var thumbs: [String: URL] = [:]

    /// Library UUID when the file is in the library, else a stable hash of its path.
    func id(for url: URL) -> String {
        let url = url.standardizedFileURL
        let lib = Workspace.shared.libraryRoot
        if lib.contains(url), let id = lib.store.identity.id(for: url) { return id.uuidString }
        let d = Array(Insecure.MD5.hash(data: Data(url.path.utf8)))
        return UUID(uuid: (d[0], d[1], d[2], d[3], d[4], d[5], d[6], d[7], d[8], d[9], d[10], d[11], d[12], d[13], d[14], d[15])).uuidString
    }

    /// Registers `url` and returns `king-asset://file/<id>` (append `/` to use it as a base for siblings).
    @discardableResult
    func fileURL(for url: URL) -> String {
        let id = id(for: url)
        files[id] = url.standardizedFileURL
        return "\(Self.scheme)://file/\(id)"
    }

    func thumbURL(id: String, file: URL) -> String {
        thumbs[id] = file
        return "\(Self.scheme)://thumb/\(id)"
    }

    /// Resolves `file/<id>[/<relative>]`; relative paths must stay inside the file's directory.
    func resolveFile(id: String, relative: [String]) -> URL? {
        var base = files[id]
        if base == nil, let uuid = UUID(uuidString: id) {
            base = Workspace.shared.libraryRoot.store.identity.resolve(uuid)
        }
        guard let base else { return nil }
        guard !relative.isEmpty else { return base }
        if relative.contains(where: { $0 == ".." || $0 == "." || $0.isEmpty }) { return nil }
        let dir = FileService.isDirectory(base) ? base : base.deletingLastPathComponent()
        let target = relative.reduce(dir) { $0.appendingPathComponent($1) }.standardizedFileURL.resolvingSymlinksInPath()
        let root = dir.standardizedFileURL.resolvingSymlinksInPath().path
        return target.path.hasPrefix(root + "/") ? target : nil
    }

    func resolveThumb(id: String) -> URL? { thumbs[id] }
}

/// `king-asset://web/<surface>.{html,js,css}`, `king-asset://thumb/<id>`, `king-asset://file/<id>[/<rel>]`.
final class KingAssetSchemeHandler: NSObject, WKURLSchemeHandler {
    static let shared = KingAssetSchemeHandler()

    /// Host page for a surface: one CSS + one JS file (PROTOCOL.md "Pages").
    static func page(_ name: String) -> Data? {
        let surface = (name as NSString).deletingPathExtension
        guard ["md-editor", "code-editor", "board", "diff-view"].contains(surface) else { return nil }
        let css = surface == "board" ? "" : "<link rel=\"stylesheet\" href=\"\(surface).css\">"
        let root = surface == "board" ? "<div id=\"board\"></div>" : ""
        return """
        <!doctype html><html><head><meta charset="utf-8"><meta name="color-scheme" content="light dark">
        <base href="\(AssetRegistry.scheme)://web/">\(css)</head>
        <body>\(root)<script src="\(AssetRegistry.scheme)://web/\(surface).js"></script></body></html>
        """.data(using: .utf8)
    }

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        MainActor.assumeIsolated {
            guard let url = task.request.url, let host = url.host else { return fail(task) }
            let parts = url.pathComponents.filter { $0 != "/" }.map { $0.removingPercentEncoding ?? $0 }
            switch host {
            case "web":
                guard parts.count == 1, let name = parts.first else { return fail(task) }
                if name.hasSuffix(".html") {
                    guard let data = Self.page(name) else { return fail(task) }
                    return respond(task, url: url, data: data, mime: "text/html")
                }
                guard ["js", "css", "json"].contains((name as NSString).pathExtension),
                      let file = WebAssets.directory?.appendingPathComponent(name) else { return fail(task) }
                serve(task, url: url, file: file)
            case "thumb":
                guard let id = parts.first, let file = AssetRegistry.shared.resolveThumb(id: id) else { return fail(task) }
                serve(task, url: url, file: file)
            case "file":
                guard let id = parts.first,
                      let file = AssetRegistry.shared.resolveFile(id: id, relative: Array(parts.dropFirst())),
                      !FileService.isDirectory(file) else { return fail(task) }
                serve(task, url: url, file: file)
            default:
                fail(task)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}

    private func serve(_ task: any WKURLSchemeTask, url: URL, file: URL) {
        guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { return fail(task) }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        respond(task, url: url, data: data, mime: mime)
    }

    private func respond(_ task: any WKURLSchemeTask, url: URL, data: Data, mime: String) {
        let type = mime.hasPrefix("text/") || mime.contains("javascript") || mime.contains("json") ? "\(mime); charset=utf-8" : mime
        let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: [
            "Content-Type": type, "Content-Length": "\(data.count)", "Cache-Control": "no-cache",
            "Access-Control-Allow-Origin": "*",
        ])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    private func fail(_ task: any WKURLSchemeTask) {
        task.didFailWithError(NSError(domain: NSURLErrorDomain, code: NSURLErrorFileDoesNotExist))
    }
}
