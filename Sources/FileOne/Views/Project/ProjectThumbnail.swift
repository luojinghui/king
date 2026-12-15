import SwiftUI
import QuickLookThumbnailing
import UniformTypeIdentifiers
import FileOneCore

/// Quick Look thumbnails for project files (images, video, PDF, office documents…), cached in
/// memory by path + mtime + size. Failures are remembered so the type symbol stays without retries.
@MainActor
final class FileThumbnailCache {
    static let shared = FileThumbnailCache()
    private let cache = NSCache<NSString, NSImage>()
    private var failed = Set<String>()
    private var inflight: [String: Task<NSImage?, Never>] = [:]

    private init() { cache.countLimit = 600 }

    /// Kinds worth asking Quick Look for; everything else keeps its symbol.
    static func supports(_ url: URL) -> Bool {
        switch FileKind.forURL(url) {
        case .image, .pdf, .media, .document: return true
        default: return false
        }
    }

    static func isVideo(_ url: URL) -> Bool {
        guard case .media = FileKind.forURL(url) else { return false }
        return UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    private func key(_ url: URL, _ size: CGSize, _ modified: Date?) -> String {
        "\(url.path)|\(Int(size.width))x\(Int(size.height))|\(modified?.timeIntervalSinceReferenceDate ?? 0)"
    }

    func cached(_ url: URL, size: CGSize, modified: Date?) -> NSImage? {
        cache.object(forKey: key(url, size, modified) as NSString)
    }

    func load(_ url: URL, size: CGSize, modified: Date?) async -> NSImage? {
        let k = key(url, size, modified)
        if let hit = cache.object(forKey: k as NSString) { return hit }
        if failed.contains(k) { return nil }
        if let task = inflight[k] { return await task.value }
        let scale = NSScreen.main?.backingScaleFactor ?? 2
        let task = Task<NSImage?, Never> {
            let request = QLThumbnailGenerator.Request(fileAt: url, size: size, scale: scale,
                                                       representationTypes: .thumbnail)
            return try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request).nsImage
        }
        inflight[k] = task
        let image = await task.value
        inflight[k] = nil
        if let image { cache.setObject(image, forKey: k as NSString) } else { failed.insert(k) }
        return image
    }
}

/// A file's Quick Look thumbnail, or `placeholder` while loading / when unsupported.
struct FileThumbnail<Placeholder: View>: View {
    let url: URL
    var modified: Date?
    /// Requested thumbnail size in points.
    let size: CGSize
    var contentMode: ContentMode = .fill
    @ViewBuilder var placeholder: Placeholder
    @State private var image: NSImage?

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else {
                placeholder
            }
        }
        .task(id: "\(url.path)|\(modified?.timeIntervalSinceReferenceDate ?? 0)") {
            guard FileThumbnailCache.supports(url) else { image = nil; return }
            image = FileThumbnailCache.shared.cached(url, size: size, modified: modified)
            if image == nil { image = await FileThumbnailCache.shared.load(url, size: size, modified: modified) }
        }
    }
}
