import Foundation
import AppKit
import PDFKit
import QuickLookThumbnailing
import ImageIO
import UniformTypeIdentifiers
import FileOneCore

/// Structured card content shared by the native gallery and web boards (10-architecture §5).
public struct CardSummary: Codable, Hashable, Sendable {
    /// Markdown H1 or the file name.
    public var title: String
    /// Markdown summary (~140 characters of body text).
    public var excerpt: String?
    /// First 12 lines for json/js/css/txt.
    public var codeSnippet: String?
    /// Cached PNG thumbnail (image, PDF first page, …).
    public var thumbnailURL: URL?
    /// First image referenced by a markdown document (for `first-image` covers), as written in the source.
    public var firstImage: String?
    /// Folders: number of visible children.
    public var childCount: Int?
    /// Folders: up to 3 child "papers".
    public var children: [ChildPaper]?
    /// Boards: node layout for the mini-map thumbnail.
    public var board: BoardSketch?

    public struct ChildPaper: Codable, Hashable, Sendable {
        public var name: String
        public var type: ItemType
        public var title: String
        public var thumbnailURL: URL?
    }

    public init(title: String, excerpt: String? = nil, codeSnippet: String? = nil, thumbnailURL: URL? = nil,
                firstImage: String? = nil, childCount: Int? = nil, children: [ChildPaper]? = nil) {
        self.title = title; self.excerpt = excerpt; self.codeSnippet = codeSnippet; self.thumbnailURL = thumbnailURL
        self.firstImage = firstImage; self.childCount = childCount; self.children = children
    }
}

/// Simplified board layout (node boxes in board coordinates + connections) for card thumbnails.
/// Default sizes mirror `boxOf` in web/src/board/engine/geometry.ts; diagram regions are approximated.
public struct BoardSketch: Codable, Hashable, Sendable {
    public struct Shape: Codable, Hashable, Sendable {
        /// Node kind (`frame`, `card`, `html`, `sticky`, `idea`, `text`, `mind`, `flow`, `seq`, `shape`, `todo`, …).
        public var kind: String
        public var x: Double, y: Double, w: Double, h: Double
        /// Accent (frames/regions/ideas) or sticky colour raw value.
        public var color: String?
    }
    public struct Link: Codable, Hashable, Sendable {
        public var x1: Double, y1: Double, x2: Double, y2: Double
        public var dash: Bool?
    }
    public var shapes: [Shape]
    public var links: [Link]

    public init(shapes: [Shape] = [], links: [Link] = []) { self.shapes = shapes; self.links = links }

    public init(_ raw: JSONValue) {
        var shapes: [Shape] = []
        var centers: [String: (Double, Double)] = [:]
        for node in raw["nodes"]?.arrayValue ?? [] {
            guard let k = node["k"]?.stringValue, let x = node["x"]?.doubleValue, let y = node["y"]?.doubleValue,
                  let size = Self.size(of: node, kind: k), size.0 > 0, size.1 > 0 else { continue }
            let (w, h) = size
            shapes.append(Shape(kind: k, x: x, y: y, w: w, h: h, color: node["color"]?.stringValue))
            if let id = node["id"]?.stringValue { centers[id] = (x + w / 2, y + h / 2) }
        }
        // Frames first so contents draw on top.
        shapes.sort { ($0.kind == "frame" ? 0 : 1) < ($1.kind == "frame" ? 0 : 1) }
        var links: [Link] = []
        for e in raw["edges"]?.arrayValue ?? [] {
            guard let a = e["a"]?.stringValue, let b = e["b"]?.stringValue,
                  let p = centers[a], let q = centers[b] else { continue }
            links.append(Link(x1: p.0, y1: p.1, x2: q.0, y2: q.1, dash: e["dash"]?.boolValue))
        }
        self.init(shapes: shapes, links: links)
    }

    static func size(of n: JSONValue, kind: String) -> (Double, Double)? {
        let w = n["w"]?.doubleValue, h = n["h"]?.doubleValue
        switch kind {
        case "frame", "shape": return w.flatMap { w in h.map { (w, $0) } }
        case "card": return (w ?? 220, h ?? 256)
        case "html": return (w ?? 380, h ?? 280)
        case "sticky": return (w ?? 190, h ?? 150)
        case "idea": return (240, 96)
        case "text":
            let t = n["t"]?.stringValue ?? ""
            return (w ?? min(480, max(80, Double(t.count) * 16)), 40)
        case "todo": return (w ?? 260, 46 + Double(n["items"]?.arrayValue?.count ?? 0) * 32 + 44)
        case "mind", "flow", "seq":
            if let w, let h { return (w, h) }
            if kind == "flow", let nodes = n["flow"]?["nodes"]?.arrayValue, !nodes.isEmpty {
                let r = nodes.compactMap { f -> (Double, Double)? in
                    guard let x = f["x"]?.doubleValue, let y = f["y"]?.doubleValue else { return nil }
                    return (x + (f["w"]?.doubleValue ?? 0), y + (f["h"]?.doubleValue ?? 0))
                }
                return (max(160, (r.map(\.0).max() ?? 0) + 24), max(100, (r.map(\.1).max() ?? 0) + 24))
            }
            if kind == "seq" {
                let parts = n["seq"]?["parts"]?.arrayValue?.count ?? 2
                let msgs = n["seq"]?["msgs"]?.arrayValue?.count ?? 2
                return (Double(max(parts, 2)) * 160, Double(msgs) * 44 + 120)
            }
            func count(_ t: JSONValue?) -> Int { 1 + (t?["c"]?.arrayValue ?? []).reduce(0) { $0 + count($1) } }
            let topics = count(n["tree"])
            return (n["dir"]?.stringValue == "down" ? Double(max(topics, 3)) * 120 : 420, Double(max(topics, 3)) * 36)
        default: return w.flatMap { w in h.map { (w, $0) } }
        }
    }
}

/// Produces `CardSummary` values asynchronously with a disk cache (`~/Library/Caches/King/thumbs`, keyed by
/// id + mtime). Failures return nil so the UI keeps its type placeholder. Cancellation is honored between steps.
public actor ThumbnailService {
    public static let excerptLength = 140
    public static let codeLines = 12

    public let cacheDirectory: URL
    public let thumbnailSize: CGSize
    private var memory: [String: CardSummary] = [:]
    private var memoryOrder: [String] = []
    private let memoryLimit = 500

    public init(directories: KingDirectories = .standard, thumbnailSize: CGSize = CGSize(width: 440, height: 512)) {
        cacheDirectory = directories.thumbnailsDirectory
        self.thumbnailSize = thumbnailSize
    }

    /// Summary for a library/project item. `id` is any stable key (library UUID string, project ref key).
    public func summary(for url: URL, id: String, type: ItemType? = nil) async -> CardSummary? {
        let isDir = FileIO.isDirectory(url)
        let type = type ?? ItemType.forURL(url, isDirectory: isDir)
        guard let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate else { return nil }
        let key = cacheKey(id: id, mtime: mtime)
        if type != .folder {
            if let hit = memory[key] { return hit }
            if let disk = FileIO.readJSON(CardSummary.self, from: jsonURL(key)),
               disk.thumbnailURL.map({ FileIO.exists($0) }) ?? true,
               !((type == .canvas || type == .flow) && disk.board == nil) {
                remember(key, disk)
                return disk
            }
        }
        guard !Task.isCancelled else { return nil }
        let summary: CardSummary?
        switch type {
        case .folder: summary = await folderSummary(url)
        case .md: summary = Self.markdownSummary(url)
        case .json, .js, .css, .txt: summary = Self.codeSummary(url)
        case .png: summary = await imageSummary(url, key: key)
        case .pdf: summary = pdfSummary(url, key: key)
        case .html: summary = Self.htmlSummary(url)
        case .canvas, .flow: summary = boardSummary(url, key: key)
        case .other: summary = CardSummary(title: url.lastPathComponent)
        }
        guard let summary, !Task.isCancelled else { return nil }
        if type != .folder {
            try? FileIO.writeJSON(summary, to: jsonURL(key), pretty: false)
            remember(key, summary)
        }
        return summary
    }

    /// Removes cached entries for an id (all mtimes).
    public func invalidate(id: String) {
        let prefix = Self.safe(id) + "-"
        memory = memory.filter { !$0.key.hasPrefix(prefix) }
        memoryOrder.removeAll { $0.hasPrefix(prefix) }
        for name in (try? FileManager.default.contentsOfDirectory(atPath: cacheDirectory.path)) ?? [] where name.hasPrefix(prefix) {
            try? FileManager.default.removeItem(at: cacheDirectory.appendingPathComponent(name))
        }
    }

    public func clearCache() {
        memory = [:]; memoryOrder = []
        try? FileManager.default.removeItem(at: cacheDirectory)
    }

    // MARK: Text summaries (pure, testable)

    /// H1 title (or file name) + ~140 characters of body text + first image.
    public static func markdownSummary(text: String, fileName: String) -> CardSummary {
        var title: String?
        var body: [String] = []
        var firstImage: String?
        var inFence = false
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") || line.hasPrefix("~~~") { inFence.toggle(); continue }
            if firstImage == nil, let img = firstImageRef(in: line) { firstImage = img }
            if inFence || line.isEmpty { continue }
            if title == nil, line.hasPrefix("# ") { title = String(line.dropFirst(2)).trimmingCharacters(in: .whitespaces); continue }
            if line.hasPrefix("#") { continue }
            let plain = stripInline(line)
            if !plain.isEmpty { body.append(plain) }
            if body.joined(separator: " ").count > excerptLength * 2 { break }
        }
        let joined = body.joined(separator: " ")
        let excerpt = joined.count > excerptLength ? String(joined.prefix(excerptLength)) + "…" : joined
        let fallback = (fileName as NSString).deletingPathExtension
        return CardSummary(title: title ?? fallback, excerpt: excerpt.isEmpty ? nil : excerpt, firstImage: firstImage)
    }

    public static func markdownSummary(_ url: URL) -> CardSummary? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        let text = (try? TextCodec.decode(data).text) ?? String(decoding: data, as: UTF8.self)
        return markdownSummary(text: text, fileName: url.lastPathComponent)
    }

    /// First `codeLines` lines of a text file.
    public static func codeSnippet(text: String) -> String {
        text.components(separatedBy: .newlines).prefix(codeLines).joined(separator: "\n")
    }

    static func codeSummary(_ url: URL) -> CardSummary? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        let data = (try? h.read(upToCount: 16 * 1024)) ?? Data()
        let text = (try? TextCodec.decode(data).text) ?? String(decoding: data, as: UTF8.self)
        return CardSummary(title: url.lastPathComponent, codeSnippet: codeSnippet(text: text))
    }

    static func htmlSummary(_ url: URL) -> CardSummary? {
        var title = url.lastPathComponent
        if let data = try? Data(contentsOf: url), let s = String(data: data.prefix(64 * 1024), encoding: .utf8),
           let r = s.range(of: "<title>(.*?)</title>", options: [.regularExpression, .caseInsensitive]) {
            let t = s[r].replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { title = t }
        }
        return CardSummary(title: title)
    }

    static func firstImageRef(in line: String) -> String? {
        guard let r = line.range(of: #"!\[[^\]]*\]\(([^)\s]+)"#, options: .regularExpression) else { return nil }
        let m = line[r]
        guard let open = m.firstIndex(of: "(") else { return nil }
        return String(m[m.index(after: open)...])
    }

    static func stripInline(_ line: String) -> String {
        var s = line
        s = s.replacingOccurrences(of: #"^(\s*([-*+]|\d+\.)\s+|>\s*)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"!\[[^\]]*\]\([^)]*\)"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_`~]"#, with: "", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespaces)
    }

    // MARK: Images & PDF

    private func imageSummary(_ url: URL, key: String) async -> CardSummary? {
        let request = QLThumbnailGenerator.Request(fileAt: url, size: thumbnailSize, scale: 2, representationTypes: .thumbnail)
        guard let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) else {
            // Fallback: ImageIO downsample (works for most images without Quick Look).
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceThumbnailMaxPixelSize: Int(max(thumbnailSize.width, thumbnailSize.height) * 2),
                    kCGImageSourceCreateThumbnailWithTransform: true] as CFDictionary),
                  let png = writePNG(cg, key: key) else { return nil }
            return CardSummary(title: url.lastPathComponent, thumbnailURL: png)
        }
        guard let png = writePNG(rep.cgImage, key: key) else { return nil }
        return CardSummary(title: url.lastPathComponent, thumbnailURL: png)
    }

    private func pdfSummary(_ url: URL, key: String) -> CardSummary? {
        guard let doc = PDFDocument(url: url), let page = doc.page(at: 0) else { return nil }
        let image = page.thumbnail(of: thumbnailSize, for: .mediaBox)
        var rect = CGRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil),
              let png = writePNG(cg, key: key) else { return nil }
        let title = (doc.documentAttributes?[PDFDocumentAttribute.titleAttribute] as? String).flatMap { $0.isEmpty ? nil : $0 }
        return CardSummary(title: title ?? url.lastPathComponent, thumbnailURL: png)
    }

    /// Boards: the optional embedded `preview` (base64 PNG) when present, plus a layout sketch of the nodes.
    private func boardSummary(_ url: URL, key: String) -> CardSummary? {
        var summary = CardSummary(title: (url.lastPathComponent as NSString).deletingPathExtension)
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode(JSONValue.self, from: data) else { return summary }
        summary.board = BoardSketch(raw)
        if let b64 = (raw["preview"] ?? raw["preview.png"])?.stringValue,
           let png = Data(base64Encoded: b64.replacingOccurrences(of: "data:image/png;base64,", with: "")) {
            let out = cacheDirectory.appendingPathComponent("\(key).png")
            if (try? FileIO.atomicWrite(png, to: out)) != nil { summary.thumbnailURL = out }
        }
        return summary
    }

    private func folderSummary(_ url: URL) async -> CardSummary? {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isDirectoryKey]
        guard let items = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
                                                                         options: [.skipsHiddenFiles]) else { return nil }
        let sorted = items.sorted {
            let a = (try? $0.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            let b = (try? $1.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            return a > b
        }
        var papers: [CardSummary.ChildPaper] = []
        for child in sorted.prefix(3) {
            guard !Task.isCancelled else { return nil }
            let isDir = FileIO.isDirectory(child)
            let type = ItemType.forURL(child, isDirectory: isDir)
            var title = child.lastPathComponent
            var thumb: URL?
            if !isDir, let s = await summary(for: child, id: "child:" + child.path, type: type) {
                title = s.title
                thumb = s.thumbnailURL
            }
            papers.append(.init(name: child.lastPathComponent, type: type, title: title, thumbnailURL: thumb))
        }
        return CardSummary(title: url.lastPathComponent, childCount: items.count, children: papers)
    }

    // MARK: Cache

    private func writePNG(_ image: CGImage, key: String) -> URL? {
        try? FileManager.default.createDirectory(at: cacheDirectory, withIntermediateDirectories: true)
        let out = cacheDirectory.appendingPathComponent("\(key).png")
        guard let dest = CGImageDestinationCreateWithURL(out as CFURL, UTType.png.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, image, nil)
        return CGImageDestinationFinalize(dest) ? out : nil
    }

    private func cacheKey(id: String, mtime: Date) -> String {
        "\(Self.safe(id))-\(Int64(mtime.timeIntervalSince1970 * 1000))"
    }

    private static func safe(_ id: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let s = String(id.unicodeScalars.map { allowed.contains($0) ? Character($0) : "_" })
        return s.count > 80 ? FileIO.sha256Hex(Data(id.utf8)) : s
    }

    private func jsonURL(_ key: String) -> URL { cacheDirectory.appendingPathComponent("\(key).json") }

    private func remember(_ key: String, _ value: CardSummary) {
        if memory[key] == nil { memoryOrder.append(key) }
        memory[key] = value
        if memoryOrder.count > memoryLimit {
            let drop = memoryOrder.removeFirst()
            memory[drop] = nil
        }
    }
}
