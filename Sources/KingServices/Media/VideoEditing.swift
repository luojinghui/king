import AVFoundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers
import FileOneCore

/// What a video can be saved as.
public enum VideoFormat: String, CaseIterable, Identifiable, Sendable {
    case mp4, mov, gif, m4a

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .mp4: return "MP4"
        case .mov: return "MOV"
        case .gif: return L("Animated GIF", zh: "GIF 动图")
        case .m4a: return L("M4A (audio only)", zh: "M4A（仅声音）")
        }
    }

    public var type: UTType {
        switch self {
        case .mp4: return .mpeg4Movie
        case .mov: return .quickTimeMovie
        case .gif: return .gif
        case .m4a: return .mpeg4Audio
        }
    }

    public var isMovie: Bool { self == .mp4 || self == .mov }

    public static func forURL(_ url: URL) -> VideoFormat? {
        switch url.pathExtension.lowercased() {
        case "mp4", "m4v": return .mp4
        case "mov", "qt": return .mov
        default: return nil
        }
    }
}

public enum VideoCodec: String, CaseIterable, Identifiable, Sendable {
    case h264, hevc
    public var id: String { rawValue }
    public var title: String { self == .h264 ? L("H.264 (more compatible)", zh: "H.264（兼容性好）") : L("HEVC (smaller size)", zh: "HEVC（体积更小）") }
}

public enum VideoQuality: String, CaseIterable, Identifiable, Sendable {
    case original, high, medium, small
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .original: return L("Original quality", zh: "原画质")
        case .high: return L("High", zh: "高")
        case .medium: return L("Medium", zh: "中")
        case .small: return L("Small size", zh: "小体积")
        }
    }
}

public struct VideoInfo: Hashable, Sendable {
    /// Upright pixel size.
    public var size: CGSize
    /// Seconds.
    public var duration: Double
    public var frameRate: Double
    /// Video bits per second.
    public var bitrate: Double
    public var hasAudio: Bool
    /// nil for codecs King doesn't write (ProRes, AV1, …).
    public var codec: VideoCodec?

    public init(size: CGSize, duration: Double, frameRate: Double, bitrate: Double, hasAudio: Bool, codec: VideoCodec?) {
        self.size = size; self.duration = duration; self.frameRate = frameRate
        self.bitrate = bitrate; self.hasAudio = hasAudio; self.codec = codec
    }

    public static func load(_ asset: AVAsset) async throws -> VideoInfo {
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw MediaEditError.noVideoTrack }
        let (natural, transform, fps, rate, formats) = try await track.load(
            .naturalSize, .preferredTransform, .nominalFrameRate, .estimatedDataRate, .formatDescriptions)
        let box = CGRect(origin: .zero, size: natural).applying(transform)
        let codec: VideoCodec? = switch formats.first.map(CMFormatDescriptionGetMediaSubType) {
        case kCMVideoCodecType_H264?: .h264
        case kCMVideoCodecType_HEVC?: .hevc
        default: nil
        }
        return VideoInfo(size: CGSize(width: abs(box.width).rounded(), height: abs(box.height).rounded()),
                         duration: try await asset.load(.duration).seconds,
                         frameRate: fps > 0 ? Double(fps) : 30, bitrate: Double(rate),
                         hasAudio: try await !asset.loadTracks(withMediaType: .audio).isEmpty, codec: codec)
    }
}

public struct VideoExportOptions: Hashable, Sendable {
    public var format: VideoFormat
    public var codec: VideoCodec
    public var quality: VideoQuality
    /// Final pixel size; nil keeps the edited size.
    public var size: CGSize?
    /// Kept part, in seconds; nil keeps everything.
    public var range: ClosedRange<Double>?
    public var isMuted: Bool

    public init(format: VideoFormat, codec: VideoCodec = .h264, quality: VideoQuality = .original, size: CGSize? = nil,
                range: ClosedRange<Double>? = nil, isMuted: Bool = false) {
        self.format = format; self.codec = codec; self.quality = quality
        self.size = size; self.range = range; self.isMuted = isMuted
    }
}

public enum VideoEditing {
    public static let maxGIFDuration = 60.0
    private static let audioBitrate = 128_000.0

    // MARK: Planning

    /// Output pixel size; video encoders need even dimensions.
    public static func outputSize(_ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions) -> CGSize {
        let size = options.size ?? edits.canvasSize(from: info.size)
        guard options.format.isMovie else { return CGSize(width: max(size.width.rounded(), 1), height: max(size.height.rounded(), 1)) }
        func even(_ v: CGFloat) -> CGFloat { max((v / 2).rounded() * 2, 2) }
        return CGSize(width: even(size.width), height: even(size.height))
    }

    /// Whether the existing samples can be copied as they are: nothing touches the picture.
    public static func copiesSamples(_ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions) -> Bool {
        options.format.isMovie && edits.isEmpty && options.quality == .original && options.codec == info.codec
            && (options.size == nil || options.size == info.size)
    }

    public static func videoBitrate(_ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions) -> Double {
        let size = outputSize(info, edits, options)
        let pixels = size.width * size.height
        let codecFactor = options.codec == .hevc ? 0.6 : 1.0
        // The source's own rate for this many pixels, converted between codecs.
        let share = min(pixels / max(info.size.width * info.size.height, 1), 1)
        let sourceFactor = info.codec == .hevc ? 0.6 : 1.0
        let source = info.bitrate > 0 ? info.bitrate * share * codecFactor / sourceFactor : .infinity
        let ideal = pixels * min(info.frameRate, 60) * codecFactor
        let rate: Double = switch options.quality {
        case .original: source.isFinite ? source : ideal * 0.15
        case .high: min(ideal * 0.12, source * 0.9)
        case .medium: min(ideal * 0.07, source * 0.6)
        case .small: min(ideal * 0.035, source * 0.35)
        }
        return max(rate, 60_000)
    }

    /// Rough size in bytes; nil when it can't be predicted (GIF).
    public static func estimatedBytes(_ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions) -> Int64? {
        let seconds = options.range.map { $0.upperBound - $0.lowerBound } ?? info.duration
        let audio = info.hasAudio && !options.isMuted ? audioBitrate : 0
        switch options.format {
        case .gif: return nil
        case .m4a: return Int64(audioBitrate * 2 * seconds / 8)
        case .mp4, .mov:
            let video = copiesSamples(info, edits, options) ? info.bitrate : videoBitrate(info, edits, options)
            return Int64((video + audio) * seconds / 8)
        }
    }

    // MARK: Composition

    /// Applies the edits to every frame; used for playback and export alike.
    public static func composition(for asset: AVAsset, info: VideoInfo, edits: MediaEdits,
                                   outputSize: CGSize? = nil) async throws -> AVVideoComposition {
        let compiled = CompiledMediaEdits(edits, sourceSize: info.size)
        let target = outputSize ?? compiled.size
        let filtered = try await AVVideoComposition(applyingFiltersTo: asset) { request in
            let source = request.sourceImage
            let origin = source.extent.origin
            let upright = source.transformed(by: CGAffineTransform(translationX: -origin.x, y: -origin.y))
            let image = MediaRenderer.resized(compiled.apply(to: upright), from: compiled.size, to: target)
            return AVCIImageFilteringResult(resultImage: image)
        }
        // Keep the Core Image filter instructions and timing, and render in SDR.
        let configuration = AVVideoComposition.Configuration(
            colorPrimaries: AVVideoColorPrimaries_ITU_R_709_2,
            colorTransferFunction: AVVideoTransferFunction_ITU_R_709_2,
            colorYCbCrMatrix: AVVideoYCbCrMatrix_ITU_R_709_2,
            customVideoCompositorClass: filtered.customVideoCompositorClass,
            frameDuration: filtered.frameDuration,
            instructions: filtered.instructions,
            renderSize: target,
            sourceTrackIDForFrameTiming: filtered.sourceTrackIDForFrameTiming
        )
        return AVVideoComposition(configuration: configuration)
    }

    /// The edited frame at `seconds`.
    public static func frame(of asset: AVAsset, info: VideoInfo, edits: MediaEdits, at seconds: Double) async throws -> CGImage {
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = try await composition(for: asset, info: info, edits: edits)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = CMTime(seconds: 0.1, preferredTimescale: 600)
        return try await generator.image(at: time(min(seconds, max(info.duration - 0.05, 0)))).image
    }

    // MARK: Export

    /// Writes the edited video to `destination`, which must not exist. Cancelling the task stops the export.
    public static func export(_ asset: AVAsset, info: VideoInfo, edits: MediaEdits, options: VideoExportOptions,
                              to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let start = max(options.range?.lowerBound ?? 0, 0)
        let end = min(options.range?.upperBound ?? info.duration, info.duration)
        let range = CMTimeRange(start: time(start), end: options.range == nil ? try await asset.load(.duration) : time(end))
        switch options.format {
        case .gif:
            guard end - start <= maxGIFDuration + 0.01 else { throw MediaEditError.gifTooLong }
            try await exportGIF(asset, info, edits, options, start...max(end, start), to: destination, progress)
        case .m4a:
            guard info.hasAudio else { throw MediaEditError.noAudioTrack }
            guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetAppleM4A) else {
                throw MediaEditError.unsupportedFormat
            }
            session.timeRange = range
            try await run(session, to: destination, as: .m4a, progress)
        case .mp4, .mov:
            let type: AVFileType = options.format == .mp4 ? .mp4 : .mov
            if copiesSamples(info, edits, options),
               try await copySamples(asset, range: range, muted: options.isMuted, type: type, to: destination, progress) { return }
            try await transcode(asset, info, edits, options, range: range, type: type, to: destination, progress)
        }
    }

    private static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 60_000) }

    private static func run(_ session: AVAssetExportSession, to url: URL, as type: AVFileType,
                            _ progress: @escaping @Sendable (Double) -> Void) async throws {
        nonisolated(unsafe) let session = session
        let watcher = Task {
            for await state in session.states(updateInterval: 0.2) {
                if case .exporting(let p) = state { progress(p.fractionCompleted) }
            }
        }
        defer { watcher.cancel() }
        try await session.export(to: url, as: type)
    }

    /// Lossless: copies the samples into a new container. False when the container can't hold them.
    private static func copySamples(_ asset: AVAsset, range: CMTimeRange, muted: Bool, type: AVFileType, to url: URL,
                                    _ progress: @escaping @Sendable (Double) -> Void) async throws -> Bool {
        let movie = AVMutableComposition()
        for track in try await asset.load(.tracks) {
            guard track.mediaType == .video || (track.mediaType == .audio && !muted) else { continue }
            guard let copy = movie.addMutableTrack(withMediaType: track.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else {
                return false
            }
            let covered = try await track.load(.timeRange).intersection(range)
            guard covered.duration > .zero else { movie.removeTrack(copy); continue }
            try copy.insertTimeRange(covered, of: track, at: covered.start - range.start)
            if track.mediaType == .video { copy.preferredTransform = try await track.load(.preferredTransform) }
        }
        let preset = AVAssetExportPresetPassthrough
        guard await AVAssetExportSession.compatibility(ofExportPreset: preset, with: movie, outputFileType: type),
              let session = AVAssetExportSession(asset: movie, presetName: preset) else { return false }
        session.metadata = try await asset.load(.metadata)
        do {
            try await run(session, to: url, as: type, progress)
            return true
        } catch {
            try Task.checkCancellation()
            try? FileManager.default.removeItem(at: url)
            return false
        }
    }

    private static func exportGIF(_ asset: AVAsset, _ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions,
                                  _ range: ClosedRange<Double>, to url: URL,
                                  _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let fps = min(info.frameRate, 12)
        let count = max(Int((range.upperBound - range.lowerBound) * fps), 1)
        let generator = AVAssetImageGenerator(asset: asset)
        generator.videoComposition = try await composition(for: asset, info: info, edits: edits,
                                                           outputSize: outputSize(info, edits, options))
        let tolerance = time(0.5 / fps)
        generator.requestedTimeToleranceBefore = tolerance
        generator.requestedTimeToleranceAfter = tolerance
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw MediaEditError.unsupportedFormat
        }
        CGImageDestinationSetProperties(dest, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let delay = [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 1 / fps]] as CFDictionary
        for i in 0..<count {
            try Task.checkCancellation()
            let image = try await generator.image(at: time(range.lowerBound + Double(i) / fps)).image
            CGImageDestinationAddImage(dest, image, delay)
            progress(Double(i + 1) / Double(count) * 0.9)
        }
        guard CGImageDestinationFinalize(dest) else { throw MediaEditError.encodingFailed(nil) }
        progress(1)
    }

    private static func transcode(_ asset: AVAsset, _ info: VideoInfo, _ edits: MediaEdits, _ options: VideoExportOptions,
                                  range: CMTimeRange, type: AVFileType, to url: URL,
                                  _ progress: @escaping @Sendable (Double) -> Void) async throws {
        let size = outputSize(info, edits, options)
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let writer = try AVAssetWriter(outputURL: url, fileType: type)
        writer.metadata = try await asset.load(.metadata)
        writer.shouldOptimizeForNetworkUse = true

        let videoOut = AVAssetReaderVideoCompositionOutput(
            videoTracks: try await asset.loadTracks(withMediaType: .video),
            videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange])
        videoOut.videoComposition = try await composition(for: asset, info: info, edits: edits, outputSize: size)
        videoOut.alwaysCopiesSampleData = false
        let videoIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: options.codec == .hevc ? AVVideoCodecType.hevc : AVVideoCodecType.h264,
            AVVideoWidthKey: Int(size.width),
            AVVideoHeightKey: Int(size.height),
            AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: Int(videoBitrate(info, edits, options))],
        ])
        videoIn.expectsMediaDataInRealTime = false
        guard reader.canAdd(videoOut), writer.canAdd(videoIn) else { throw MediaEditError.unsupportedFormat }
        reader.add(videoOut)
        writer.add(videoIn)
        var pumps = [SamplePump(output: videoOut, input: videoIn, label: "video") { t in
            progress(min(max((t - range.start).seconds / max(range.duration.seconds, 0.001), 0), 1))
        }]

        let audioTracks = options.isMuted ? [] : try await asset.loadTracks(withMediaType: .audio)
        if !audioTracks.isEmpty {
            let audioOut = AVAssetReaderAudioMixOutput(audioTracks: audioTracks, audioSettings: [
                AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
            ])
            let audioIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2,
                AVEncoderBitRateKey: Int(audioBitrate),
            ])
            audioIn.expectsMediaDataInRealTime = false
            guard reader.canAdd(audioOut), writer.canAdd(audioIn) else { throw MediaEditError.unsupportedFormat }
            reader.add(audioOut)
            writer.add(audioIn)
            pumps.append(SamplePump(output: audioOut, input: audioIn, label: "audio") { _ in })
        }

        guard writer.startWriting() else { throw writer.error ?? MediaEditError.encodingFailed(nil) }
        guard reader.startReading() else {
            writer.cancelWriting()
            throw reader.error ?? MediaEditError.encodingFailed(nil)
        }
        writer.startSession(atSourceTime: range.start)
        let running = pumps
        await withTaskCancellationHandler {
            await withTaskGroup(of: Void.self) { group in
                for pump in running { group.addTask { await pump.run() } }
            }
        } onCancel: {
            running.forEach { $0.cancel() }
        }
        if Task.isCancelled || reader.status == .failed || writer.status == .failed {
            let error = reader.error ?? writer.error
            reader.cancelReading()
            writer.cancelWriting()
            try Task.checkCancellation()
            throw MediaEditError.encodingFailed(error?.localizedDescription)
        }
        await writer.finishWriting()
        guard writer.status == .completed else { throw MediaEditError.encodingFailed(writer.error?.localizedDescription) }
    }
}

/// Feeds one track from the reader to the writer.
private final class SamplePump: @unchecked Sendable {
    private let output: AVAssetReaderOutput
    private let input: AVAssetWriterInput
    private let queue: DispatchQueue
    private let onSample: @Sendable (CMTime) -> Void
    private let cancelled = Locked(false)
    /// Only touched on `queue`.
    private var finished = false

    init(output: AVAssetReaderOutput, input: AVAssetWriterInput, label: String, onSample: @escaping @Sendable (CMTime) -> Void) {
        self.output = output; self.input = input; self.onSample = onSample
        queue = DispatchQueue(label: "king.video-export.\(label)")
    }

    func cancel() { cancelled.withLock { $0 = true } }

    func run() async {
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            input.requestMediaDataWhenReady(on: queue) { [self] in
                guard !finished else { return }
                while input.isReadyForMoreMediaData {
                    if !cancelled.withLock({ $0 }), let sample = output.copyNextSampleBuffer(), input.append(sample) {
                        onSample(CMSampleBufferGetPresentationTimeStamp(sample))
                        continue
                    }
                    finished = true
                    input.markAsFinished()
                    done.resume()
                    return
                }
            }
        }
    }
}
