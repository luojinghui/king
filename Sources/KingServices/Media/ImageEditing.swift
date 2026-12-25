import AppKit
import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Image formats King can write.
public enum ImageFormat: String, CaseIterable, Identifiable, Sendable {
    case png, jpeg, heic, avif, tiff, gif, bmp

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .jpeg: return "JPEG"
        default: return rawValue.uppercased()
        }
    }

    public var fileExtension: String { self == .jpeg ? "jpg" : rawValue }

    public var type: UTType {
        switch self {
        case .png: return .png
        case .jpeg: return .jpeg
        case .heic: return .heic
        case .avif: return UTType("public.avif") ?? .image
        case .tiff: return .tiff
        case .gif: return .gif
        case .bmp: return .bmp
        }
    }

    /// Whether the quality slider applies.
    public var hasQuality: Bool { self == .jpeg || self == .heic || self == .avif }
    public var hasAlpha: Bool { self != .jpeg && self != .bmp }

    public static func forURL(_ url: URL) -> ImageFormat? {
        switch url.pathExtension.lowercased() {
        case "png": return .png
        case "jpg", "jpeg", "jpe": return .jpeg
        case "heic", "heif": return .heic
        case "avif": return .avif
        case "tif", "tiff": return .tiff
        case "gif": return .gif
        case "bmp": return .bmp
        default: return nil
        }
    }

    /// Formats this system has an encoder for.
    public static let writable: [ImageFormat] = {
        let ids = Set(CGImageDestinationCopyTypeIdentifiers() as? [String] ?? [])
        return allCases.filter { ids.contains($0.type.identifier) }
    }()
}

public struct ImageExportOptions: Hashable, Sendable {
    public var format: ImageFormat
    /// 0…1, for formats with `hasQuality`.
    public var quality: Double
    /// Final pixel size; nil keeps the edited size.
    public var size: CGSize?
    /// Drops EXIF, location and camera details.
    public var stripsMetadata: Bool

    public init(format: ImageFormat, quality: Double = 0.85, size: CGSize? = nil, stripsMetadata: Bool = false) {
        self.format = format; self.quality = quality; self.size = size; self.stripsMetadata = stripsMetadata
    }
}

/// A decoded image, upright, ready to edit. Animated GIFs keep all their frames for saving.
public struct EditableImage: @unchecked Sendable {
    public let pixelSize: CGSize
    public let frameCount: Int
    /// The file's own format when King can write it back.
    public let format: ImageFormat?
    /// Differs for every load, so a reloaded file can be told apart from the previous one.
    public let identity = Identity()
    public final class Identity: Sendable {}
    let source: CGImageSource?
    let first: CIImage
    let colorSpace: CGColorSpace
    let isOpaque: Bool
    let isDeep: Bool

    /// Saving over the file would lose nothing but what the user edited: King can write the format, and
    /// the file has no extra frames or pages (animated GIFs are written back whole).
    public var canOverwrite: Bool { format != nil && (frameCount == 1 || format == .gif) }

    public init(url: URL) throws {
        // Read into memory: the file may be replaced or renamed while it is being edited.
        guard let data = try? Data(contentsOf: url) else { throw MediaEditError.unreadable }
        if let source = CGImageSourceCreateWithData(data as CFData, nil), CGImageSourceGetCount(source) > 0,
           let cg = CGImageSourceCreateImageAtIndex(source, 0, nil) {
            let image = Self.upright(cg, source: source, index: 0)
            self.source = source
            first = image
            pixelSize = image.extent.size
            frameCount = CGImageSourceGetCount(source)
            // Trust the content, not the name: a PNG called .jpg must not be "overwritten" as JPEG silently.
            let named = ImageFormat.forURL(url)
            let actual = CGImageSourceGetType(source) as String?
            format = named.flatMap { f in
                ImageFormat.writable.contains(f) && (actual == f.type.identifier || (f == .heic && actual == "public.heif")) ? f : nil
            }
            colorSpace = cg.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? Self.sRGB
            isOpaque = [.none, .noneSkipFirst, .noneSkipLast].contains(cg.alphaInfo)
            isDeep = cg.bitsPerComponent > 8
        } else if let vector = NSImage(data: data), vector.size.width > 0, vector.size.height > 0 {
            // SVG and other vector art: rasterized at 2×.
            let rect = CGRect(x: 0, y: 0, width: ceil(vector.size.width * 2), height: ceil(vector.size.height * 2))
            guard let ctx = CGContext(data: nil, width: Int(rect.width), height: Int(rect.height), bitsPerComponent: 8,
                                      bytesPerRow: 0, space: Self.sRGB,
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { throw MediaEditError.unreadable }
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
            vector.draw(in: rect)
            NSGraphicsContext.current = previous
            guard let cg = ctx.makeImage() else { throw MediaEditError.unreadable }
            source = nil
            first = CIImage(cgImage: cg)
            pixelSize = first.extent.size
            frameCount = 1
            format = nil
            colorSpace = Self.sRGB
            isOpaque = false
            isDeep = false
        } else {
            throw MediaEditError.unreadable
        }
    }

    private static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    private static func upright(_ cg: CGImage, source: CGImageSource, index: Int) -> CIImage {
        let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any]
        let raw = (props?[kCGImagePropertyOrientation] as? NSNumber)?.uint32Value ?? 1
        let image = CIImage(cgImage: cg).oriented(CGImagePropertyOrientation(rawValue: raw) ?? .up)
        return image.transformed(by: CGAffineTransform(translationX: -image.extent.minX, y: -image.extent.minY))
    }

    // MARK: Rendering

    /// The edited picture for the canvas, no larger than `maxDimension` pixels on its source's long side.
    public func preview(_ edits: MediaEdits, maxDimension: CGFloat = 2400) -> CGImage? {
        let scale = min(1, maxDimension / max(pixelSize.width, pixelSize.height))
        let small = CGSize(width: max((pixelSize.width * scale).rounded(), 1), height: max((pixelSize.height * scale).rounded(), 1))
        let compiled = CompiledMediaEdits(edits, sourceSize: pixelSize, scale: scale)
        let image = compiled.apply(to: MediaRenderer.resized(first, from: pixelSize, to: small))
        return MediaRenderer.context.createCGImage(image, from: CGRect(origin: .zero, size: compiled.size),
                                                   format: .RGBA8, colorSpace: colorSpace)
    }

    /// Encodes the edited image. Full resolution, original colour profile; metadata is kept unless stripped.
    public func encode(_ edits: MediaEdits, options: ImageExportOptions) throws -> Data {
        guard ImageFormat.writable.contains(options.format) else { throw MediaEditError.unsupportedFormat }
        let compiled = CompiledMediaEdits(edits, sourceSize: pixelSize)
        let frames = options.format == .gif ? frameCount : 1
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, options.format.type.identifier as CFString, frames, nil) else {
            throw MediaEditError.unsupportedFormat
        }
        if options.format == .gif, let source,
           let gif = (CGImageSourceCopyProperties(source, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] {
            CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: gif] as CFDictionary)
        }
        for index in 0..<frames {
            try Task.checkCancellation()
            try autoreleasepool {
                var frame = first
                if index > 0 {
                    guard let source, let cg = CGImageSourceCreateImageAtIndex(source, index, nil) else { throw MediaEditError.unreadable }
                    frame = Self.upright(cg, source: source, index: index)
                }
                guard let image = render(frame, compiled, options) else { throw MediaEditError.encodingFailed(nil) }
                CGImageDestinationAddImage(dest, image, properties(index, options) as CFDictionary)
            }
        }
        guard CGImageDestinationFinalize(dest) else { throw MediaEditError.encodingFailed(nil) }
        return data as Data
    }

    private func render(_ frame: CIImage, _ compiled: CompiledMediaEdits, _ options: ImageExportOptions) -> CGImage? {
        let size = options.size.map { CGSize(width: max($0.width.rounded(), 1), height: max($0.height.rounded(), 1)) } ?? compiled.size
        var image = MediaRenderer.resized(compiled.apply(to: frame), from: compiled.size, to: size)
        let rect = CGRect(origin: .zero, size: size)
        let opaque = isOpaque || !options.format.hasAlpha
        // Formats without transparency get a white background instead of black.
        if opaque { image = image.composited(over: CIImage(color: .white).cropped(to: rect)) }
        let deep = isDeep && (options.format == .png || options.format == .tiff)
        guard let cg = MediaRenderer.context.createCGImage(image, from: rect, format: deep ? .RGBA16 : .RGBA8,
                                                           colorSpace: colorSpace) else { return nil }
        guard opaque, let provider = cg.dataProvider else { return cg }
        // Same pixels without the unused alpha channel.
        let info = CGBitmapInfo(rawValue: (cg.bitmapInfo.rawValue & ~CGBitmapInfo.alphaInfoMask.rawValue)
                                | CGImageAlphaInfo.noneSkipLast.rawValue)
        return CGImage(width: cg.width, height: cg.height, bitsPerComponent: cg.bitsPerComponent, bitsPerPixel: cg.bitsPerPixel,
                       bytesPerRow: cg.bytesPerRow, space: colorSpace, bitmapInfo: info, provider: provider,
                       decode: nil, shouldInterpolate: true, intent: .defaultIntent) ?? cg
    }

    private func properties(_ index: Int, _ options: ImageExportOptions) -> [CFString: Any] {
        var out: [CFString: Any] = [:]
        let props = source.flatMap { CGImageSourceCopyPropertiesAtIndex($0, index, nil) as? [CFString: Any] } ?? [:]
        if !options.stripsMetadata {
            for key in [kCGImagePropertyExifDictionary, kCGImagePropertyTIFFDictionary, kCGImagePropertyGPSDictionary,
                        kCGImagePropertyIPTCDictionary, kCGImagePropertyDPIWidth, kCGImagePropertyDPIHeight] {
                out[key] = props[key]
            }
            // These describe the old pixels.
            if var exif = out[kCGImagePropertyExifDictionary] as? [CFString: Any] {
                exif[kCGImagePropertyExifPixelXDimension] = nil
                exif[kCGImagePropertyExifPixelYDimension] = nil
                out[kCGImagePropertyExifDictionary] = exif
            }
            if var tiff = out[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
                tiff[kCGImagePropertyTIFFOrientation] = nil
                tiff[kCGImagePropertyTIFFCompression] = nil
                out[kCGImagePropertyTIFFDictionary] = tiff
            }
        }
        if options.format == .gif { out[kCGImagePropertyGIFDictionary] = props[kCGImagePropertyGIFDictionary] }
        if options.format.hasQuality { out[kCGImageDestinationLossyCompressionQuality] = options.quality }
        if options.format == .tiff { out[kCGImagePropertyTIFFDictionary] = ((out[kCGImagePropertyTIFFDictionary] as? [CFString: Any]) ?? [:])
            .merging([kCGImagePropertyTIFFCompression: 5]) { $1 } }   // LZW
        out[kCGImagePropertyOrientation] = 1   // the pixels are already upright
        return out
    }
}
