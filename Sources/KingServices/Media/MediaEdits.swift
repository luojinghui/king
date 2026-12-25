import Foundation
import CoreGraphics
import FileOneCore

/// An sRGB colour used by annotations.
public struct MediaColor: Hashable, Sendable {
    public var red: Double, green: Double, blue: Double

    public init(_ red: Double, _ green: Double, _ blue: Double) {
        self.red = red; self.green = green; self.blue = blue
    }

    public var cgColor: CGColor { CGColor(srgbRed: red, green: green, blue: blue, alpha: 1) }

    public static let palette: [MediaColor] = [
        MediaColor(0.93, 0.23, 0.21), MediaColor(0.98, 0.58, 0.10), MediaColor(0.99, 0.82, 0.18),
        MediaColor(0.20, 0.72, 0.38), MediaColor(0.16, 0.48, 0.96), MediaColor(0, 0, 0), MediaColor(1, 1, 1),
    ]
}

/// One mark on an image or video. Coordinates are pixels of the canvas it was drawn on, origin top left.
public struct MediaAnnotation: Identifiable, Hashable, Sendable {
    public enum Shape: String, CaseIterable, Sendable {
        case pen, highlighter, line, arrow, rectangle, ellipse, text, mosaic
    }

    public var id = UUID()
    public var shape: Shape
    /// Strokes: every point. Line, arrow, boxes: start and end. Text: the top-left corner.
    public var points: [CGPoint]
    public var color: MediaColor
    /// Stroke width in canvas pixels; for text, the font size.
    public var size: CGFloat
    public var text: String

    public init(shape: Shape, points: [CGPoint], color: MediaColor, size: CGFloat, text: String = "") {
        self.shape = shape; self.points = points; self.color = color; self.size = size; self.text = text
    }

    /// The box spanned by all points.
    public var frame: CGRect {
        guard let first = points.first else { return .null }
        return points.dropFirst().reduce(CGRect(origin: first, size: .zero)) {
            $0.union(CGRect(origin: $1, size: .zero))
        }
    }

    public func moved(by delta: CGSize) -> MediaAnnotation {
        var copy = self
        copy.points = points.map { CGPoint(x: $0.x + delta.width, y: $0.y + delta.height) }
        return copy
    }
}

/// One edit. Steps are replayed in order, so an annotation turns and crops with the picture under it.
public enum MediaEditStep: Hashable, Sendable {
    case rotateLeft, rotateRight, flipHorizontal, flipVertical
    /// Canvas pixels, origin top left.
    case crop(CGRect)
    case annotate(MediaAnnotation)

    /// Can be drawn above an already rendered picture (everything else changes the picture itself).
    public var isOverlay: Bool {
        if case .annotate(let a) = self { return a.shape != .mosaic }
        return false
    }
}

public struct MediaAdjustments: Hashable, Sendable {
    /// −1…1, neutral 0.
    public var brightness = 0.0
    /// 0…2, neutral 1.
    public var contrast = 1.0
    /// 0…2, neutral 1.
    public var saturation = 1.0

    public init() {}
    public var isNeutral: Bool { self == MediaAdjustments() }
}

/// Every edit made to a file, kept apart from its pixels until saving.
public struct MediaEdits: Hashable, Sendable {
    public var steps: [MediaEditStep] = []
    public var adjustments = MediaAdjustments()

    public init() {}

    public var isEmpty: Bool { steps.isEmpty && adjustments.isNeutral }

    /// Pixel size after all steps, starting from `source`.
    public func canvasSize(from source: CGSize) -> CGSize {
        steps.reduce(source) { size, step in
            switch step {
            case .rotateLeft, .rotateRight: return CGSize(width: size.height, height: size.width)
            case .crop(let rect): return Self.clampedCrop(rect, in: size).size
            default: return size
            }
        }
    }

    /// Appends a step; a turn or flip that undoes the previous one cancels it. A mosaic hides the picture,
    /// so it goes below the marks drawn since the last change to it, which stay movable.
    public mutating func append(_ step: MediaEditStep) {
        if case .annotate(let a) = step, a.shape == .mosaic {
            steps.insert(step, at: overlayStart)
            return
        }
        switch (steps.last, step) {
        case (.rotateLeft, .rotateRight), (.rotateRight, .rotateLeft),
             (.flipHorizontal, .flipHorizontal), (.flipVertical, .flipVertical):
            steps.removeLast()
        default:
            steps.append(step)
            if steps.suffix(4) == Array(repeating: MediaEditStep.rotateLeft, count: 4)
                || steps.suffix(4) == Array(repeating: MediaEditStep.rotateRight, count: 4) {
                steps.removeLast(4)
            }
        }
    }

    /// Steps that can stay live above the rendered picture: the trailing run of annotations.
    public var overlayStart: Int {
        (steps.lastIndex { !$0.isOverlay } ?? -1) + 1
    }

    /// The edits without the trailing annotations (what the canvas renders as the picture).
    public var baked: MediaEdits {
        var copy = self
        copy.steps.removeSubrange(overlayStart...)
        return copy
    }

    public var overlayAnnotations: [MediaAnnotation] {
        steps[overlayStart...].compactMap { if case .annotate(let a) = $0 { return a } else { return nil } }
    }

    /// Whole pixels, inside the canvas, at least 1 × 1.
    public static func clampedCrop(_ rect: CGRect, in size: CGSize) -> CGRect {
        let r = rect.standardized
        let x = min(max(r.minX.rounded(), 0), max(size.width - 1, 0))
        let y = min(max(r.minY.rounded(), 0), max(size.height - 1, 0))
        return CGRect(x: x, y: y, width: max(1, min(r.maxX.rounded(), size.width) - x),
                      height: max(1, min(r.maxY.rounded(), size.height) - y))
    }
}

public enum MediaEditError: Error, LocalizedError, Equatable {
    case unreadable
    case unsupportedFormat
    case noVideoTrack
    case noAudioTrack
    case gifTooLong
    case encodingFailed(String?)

    public var errorDescription: String? {
        switch self {
        case .unreadable: return L("Couldn’t read this file. It may be damaged or in an unsupported format.", zh: "无法读取这个文件，文件可能已损坏或格式不受支持。")
        case .unsupportedFormat: return L("This Mac can’t write the selected format.", zh: "这台 Mac 不支持写入所选格式。")
        case .noVideoTrack: return L("The file has no video frames.", zh: "文件中没有视频画面。")
        case .noAudioTrack: return L("The video has no audio.", zh: "视频中没有声音。")
        case .gifTooLong: return L("GIF can be at most 60 seconds. Shorten the clip first.", zh: "GIF 最长 60 秒，请先缩短视频片段。")
        case .encodingFailed(let reason): return reason.map { L("Export failed: \($0)", zh: "导出失败：\($0)") } ?? L("Export failed.", zh: "导出失败。")
        }
    }
}
