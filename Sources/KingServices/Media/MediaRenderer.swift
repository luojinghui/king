import AppKit
import CoreImage

/// Edits prepared for rendering: overlays are drawn once, so a video can apply them to every frame.
public struct CompiledMediaEdits: @unchecked Sendable {
    private enum Operation {
        case transform(CGAffineTransform)
        /// Core Image coordinates (origin bottom left).
        case crop(CGRect)
        case overlay(CIImage)
        case mosaic(CGRect, block: CGFloat)
    }

    private var operations: [Operation] = []
    private let adjustments: MediaAdjustments
    /// Pixel size of the result.
    public let size: CGSize

    /// `scale` is the size of the picture passed to `apply` relative to `sourceSize` (previews use a smaller one).
    public init(_ edits: MediaEdits, sourceSize: CGSize, scale: CGFloat = 1) {
        adjustments = edits.adjustments
        var full = sourceSize
        var size = CGSize(width: (sourceSize.width * scale).rounded(), height: (sourceSize.height * scale).rounded())
        var pending: [MediaAnnotation] = []

        func flush(_ operations: inout [Operation]) {
            guard !pending.isEmpty else { return }
            if let image = MediaRenderer.overlay(pending, size: size, scale: scale) { operations.append(.overlay(image)) }
            pending = []
        }

        for step in edits.steps {
            if case .annotate(let a) = step, a.shape != .mosaic { pending.append(a); continue }
            flush(&operations)
            let (w, h) = (size.width, size.height)
            switch step {
            case .rotateRight:
                operations.append(.transform(CGAffineTransform(a: 0, b: -1, c: 1, d: 0, tx: 0, ty: w)))
                size = CGSize(width: h, height: w)
                full = CGSize(width: full.height, height: full.width)
            case .rotateLeft:
                operations.append(.transform(CGAffineTransform(a: 0, b: 1, c: -1, d: 0, tx: h, ty: 0)))
                size = CGSize(width: h, height: w)
                full = CGSize(width: full.height, height: full.width)
            case .flipHorizontal:
                operations.append(.transform(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: w, ty: 0)))
            case .flipVertical:
                operations.append(.transform(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: h)))
            case .crop(let rect):
                let r = MediaEdits.clampedCrop(rect, in: full)
                full = r.size
                let s = MediaEdits.clampedCrop(Self.scaled(r, scale), in: size)
                operations.append(.crop(CGRect(x: s.minX, y: h - s.maxY, width: s.width, height: s.height)))
                size = s.size
            case .annotate(let a):
                let r = Self.scaled(a.frame, scale).integral.intersection(CGRect(origin: .zero, size: size))
                guard !r.isEmpty else { continue }
                operations.append(.mosaic(CGRect(x: r.minX, y: h - r.maxY, width: r.width, height: r.height),
                                          block: max(max(full.width, full.height) / 50, 8) * scale))
            }
        }
        flush(&operations)
        self.size = size
    }

    private static func scaled(_ r: CGRect, _ s: CGFloat) -> CGRect {
        CGRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s)
    }

    /// Applies the edits to a picture whose extent starts at the origin.
    public func apply(to source: CIImage) -> CIImage {
        var image = source
        if !adjustments.isNeutral {
            image = image.applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: adjustments.brightness * 0.5,
                kCIInputContrastKey: adjustments.contrast,
                kCIInputSaturationKey: adjustments.saturation,
            ])
        }
        for operation in operations {
            switch operation {
            case .transform(let t):
                image = image.transformed(by: t)
            case .crop(let r):
                image = image.cropped(to: r).transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY))
            case .overlay(let overlay):
                image = overlay.composited(over: image)
            case .mosaic(let r, let block):
                let blocks = image.clampedToExtent().applyingFilter("CIPixellate", parameters: [
                    kCIInputScaleKey: block, kCIInputCenterKey: CIVector(x: r.minX, y: r.minY),
                ])
                image = blocks.cropped(to: r).composited(over: image)
            }
        }
        return image
    }
}

public enum MediaRenderer {
    public static let context = CIContext(options: [.cacheIntermediates: false])

    /// High-quality resize to exactly `size`.
    public static func resized(_ image: CIImage, from: CGSize, to size: CGSize) -> CIImage {
        guard from != size, from.width > 0, from.height > 0 else { return image }
        let sy = size.height / from.height
        return image.clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [
                kCIInputScaleKey: sy, kCIInputAspectRatioKey: (size.width / from.width) / sy,
            ])
            .cropped(to: CGRect(origin: .zero, size: size))
    }

    /// Draws annotations on a transparent canvas of `size` pixels.
    static func overlay(_ annotations: [MediaAnnotation], size: CGSize, scale: CGFloat) -> CIImage? {
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: scale, y: -scale)
        for a in annotations { draw(a, in: ctx) }
        return ctx.makeImage().map { CIImage(cgImage: $0) }
    }

    /// Draws one annotation into a context with a top-left origin and canvas-pixel units.
    /// Mosaics need the picture below them and are rendered by `CompiledMediaEdits`.
    public static func draw(_ a: MediaAnnotation, in ctx: CGContext) {
        guard let first = a.points.first, let last = a.points.last else { return }
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setStrokeColor(a.color.cgColor)
        ctx.setFillColor(a.color.cgColor)
        ctx.setLineWidth(a.size)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)
        switch a.shape {
        case .pen, .highlighter:
            if a.shape == .highlighter {
                ctx.setAlpha(0.4)
                ctx.setLineWidth(a.size * 4)
            }
            ctx.move(to: first)
            if a.points.count == 1 { ctx.addLine(to: first) }
            // Curves through the midpoints smooth out the sampled pointer positions.
            for (p, q) in zip(a.points.dropFirst(), a.points.dropFirst(2)) {
                ctx.addQuadCurve(to: CGPoint(x: (p.x + q.x) / 2, y: (p.y + q.y) / 2), control: p)
            }
            if a.points.count > 1 { ctx.addLine(to: last) }
            ctx.strokePath()
        case .line:
            ctx.move(to: first)
            ctx.addLine(to: last)
            ctx.strokePath()
        case .arrow:
            let length = hypot(last.x - first.x, last.y - first.y)
            guard length > 0 else { return }
            let head = min(max(a.size * 4, 8), length)
            let angle = atan2(last.y - first.y, last.x - first.x)
            let neck = CGPoint(x: last.x - cos(angle) * head * 0.7, y: last.y - sin(angle) * head * 0.7)
            ctx.move(to: first)
            ctx.addLine(to: neck)
            ctx.strokePath()
            ctx.move(to: last)
            for side in [CGFloat.pi / 7, -CGFloat.pi / 7] {
                ctx.addLine(to: CGPoint(x: last.x - cos(angle + side) * head, y: last.y - sin(angle + side) * head))
            }
            ctx.closePath()
            ctx.fillPath()
        case .rectangle:
            ctx.stroke(a.frame)
        case .ellipse:
            ctx.strokeEllipse(in: a.frame)
        case .text:
            let previous = NSGraphicsContext.current
            NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
            attributed(a).draw(with: textFrame(a), options: [.usesLineFragmentOrigin])
            NSGraphicsContext.current = previous
        case .mosaic:
            break
        }
    }

    public static func attributed(_ a: MediaAnnotation) -> NSAttributedString {
        NSAttributedString(string: a.text, attributes: [
            .font: NSFont.systemFont(ofSize: a.size, weight: .semibold),
            .foregroundColor: NSColor(cgColor: a.color.cgColor) ?? .black,
        ])
    }

    private static func textFrame(_ a: MediaAnnotation) -> CGRect {
        let size = attributed(a).boundingRect(with: CGSize(width: 1e6, height: 1e6), options: [.usesLineFragmentOrigin]).size
        return CGRect(origin: a.points.first ?? .zero, size: CGSize(width: ceil(size.width), height: ceil(size.height)))
    }

    /// The area an annotation covers, including its stroke; used for selecting it.
    public static func bounds(_ a: MediaAnnotation) -> CGRect {
        switch a.shape {
        case .text: return textFrame(a)
        case .mosaic: return a.frame
        case .highlighter: return a.frame.insetBy(dx: -a.size * 2, dy: -a.size * 2)
        case .arrow: return a.frame.insetBy(dx: -a.size * 2, dy: -a.size * 2)
        default: return a.frame.insetBy(dx: -a.size / 2, dy: -a.size / 2)
        }
    }
}

/// Puts finished exports in place without ever leaving a half-written file.
public enum MediaFile {
    /// A path in a fresh directory on the same volume as `destination`; remove its directory when done.
    public static func temporaryURL(for destination: URL, ext: String) throws -> URL {
        try FileManager.default.url(for: .itemReplacementDirectory, in: .userDomainMask,
                                    appropriateFor: destination, create: true)
            .appendingPathComponent("export.\(ext)")
    }

    /// Moves `temporary` to `destination`, replacing a file there (its creation date and tags are kept).
    public static func install(_ temporary: URL, at destination: URL) throws {
        let target = destination.resolvingSymlinksInPath()
        if FileManager.default.fileExists(atPath: target.path) {
            _ = try FileManager.default.replaceItemAt(target, withItemAt: temporary)
        } else {
            try FileManager.default.moveItem(at: temporary, to: target)
        }
    }
}
