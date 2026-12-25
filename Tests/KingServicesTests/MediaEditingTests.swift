import AVFoundation
import CoreImage
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import KingServices

/// Left half red, right half blue, with a green top-left corner block (a quarter of the height).
private func sampleImage(_ w: Int = 80, _ h: Int = 40) -> CGImage {
    let ctx = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(CGColor(srgbRed: 1, green: 0, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
    ctx.setFillColor(CGColor(srgbRed: 0, green: 0, blue: 1, alpha: 1))
    ctx.fill(CGRect(x: w / 2, y: 0, width: w / 2, height: h))
    ctx.setFillColor(CGColor(srgbRed: 0, green: 1, blue: 0, alpha: 1))
    ctx.fill(CGRect(x: 0, y: h - h / 4, width: h / 4, height: h / 4))
    return ctx.makeImage()!
}

private func write(_ images: [CGImage], _ type: UTType, to url: URL, properties: [CFString: Any] = [:]) {
    let dest = CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, images.count, nil)!
    for i in images { CGImageDestinationAddImage(dest, i, properties as CFDictionary) }
    #expect(CGImageDestinationFinalize(dest))
}

private func decode(_ data: Data) -> CGImage {
    CGImageSourceCreateImageAtIndex(CGImageSourceCreateWithData(data as CFData, nil)!, 0, nil)!
}

/// Dominant channel at a pixel, origin top left: "r", "g", "b", "w" (all high) or "k" (all low).
private func color(_ image: CGImage, _ x: Int, _ y: Int) -> String {
    var p = [UInt8](repeating: 0, count: 4)
    let ctx = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(image, in: CGRect(x: -x, y: y - image.height + 1, width: image.width, height: image.height))
    switch (p[0] > 140, p[1] > 140, p[2] > 140) {
    case (true, false, false): return "r"
    case (false, true, false): return "g"
    case (false, false, true): return "b"
    case (true, true, true): return "w"
    case (false, false, false): return "k"
    default: return "?"
    }
}

private func edits(_ steps: MediaEditStep...) -> MediaEdits {
    var e = MediaEdits()
    steps.forEach { e.append($0) }
    return e
}

@Suite struct MediaEditsTests {
    @Test func oppositeStepsCancel() {
        #expect(edits(.rotateLeft, .rotateRight).isEmpty)
        #expect(edits(.flipVertical, .flipVertical).isEmpty)
        #expect(edits(.rotateRight, .rotateRight, .rotateRight, .rotateRight).isEmpty)
        #expect(edits(.rotateRight, .rotateRight).steps.count == 2)
    }

    @Test func canvasSizeFollowsSteps() {
        let e = edits(.rotateRight, .crop(CGRect(x: 10, y: 10, width: 500, height: 20)))
        #expect(e.canvasSize(from: CGSize(width: 80, height: 40)) == CGSize(width: 30, height: 20))
    }

    @Test func onlyTrailingMarksStayLive() {
        let mark = MediaAnnotation(shape: .pen, points: [.zero], color: .palette[0], size: 2)
        var mosaic = mark
        mosaic.shape = .mosaic
        let e = edits(.annotate(mark), .rotateLeft, .annotate(mosaic), .annotate(mark), .annotate(mark))
        #expect(e.overlayAnnotations.count == 2)
        #expect(e.baked.steps.count == 3)
        // A mosaic added later goes below the marks.
        var later = e
        later.append(.annotate(mosaic))
        #expect(later.overlayAnnotations.count == 2)
        #expect(later.steps[3] == .annotate(mosaic))
    }
}

@Suite struct ImageEditingTests {
    let dir = TempDir("media")

    private func open(_ name: String = "a.png", _ type: UTType = .png, properties: [CFString: Any] = [:]) throws -> EditableImage {
        let url = dir.path(name)
        write([sampleImage()], type, to: url, properties: properties)
        return try EditableImage(url: url)
    }

    private func result(_ e: MediaEdits, _ options: ImageExportOptions = .init(format: .png)) throws -> CGImage {
        decode(try open().encode(e, options: options))
    }

    @Test func rotationAndFlipsMoveTheCorner() throws {
        let right = try result(edits(.rotateRight))
        #expect((right.width, right.height) == (40, 80))
        #expect(color(right, 37, 2) == "g")
        #expect(color(right, 5, 5) == "r")
        #expect(color(right, 20, 70) == "b")
        let left = try result(edits(.rotateLeft))
        #expect(color(left, 2, 77) == "g")
        #expect(color(left, 20, 5) == "b")
        #expect(color(try result(edits(.flipHorizontal)), 77, 2) == "g")
        #expect(color(try result(edits(.flipVertical)), 2, 37) == "g")
    }

    @Test func cropUsesTopLeftOrigin() throws {
        let c = try result(edits(.crop(CGRect(x: 0, y: 0, width: 10, height: 10))))
        #expect((c.width, c.height) == (10, 10))
        #expect(color(c, 1, 1) == "g")
        #expect(color(c, 8, 8) == "g")
    }

    @Test func annotationsAreBurnedInAndTurnWithThePicture() throws {
        let line = MediaAnnotation(shape: .line, points: [CGPoint(x: 50, y: 30), CGPoint(x: 70, y: 30)],
                                   color: MediaColor(1, 1, 1), size: 6)
        #expect(color(try result(edits(.annotate(line))), 60, 30) == "w")
        #expect(color(try result(edits(.annotate(line))), 60, 10) == "b")
        // (60, 30) turned right lands on (40 - 30, 60).
        #expect(color(try result(edits(.annotate(line), .rotateRight)), 10, 60) == "w")
        let text = MediaAnnotation(shape: .text, points: [CGPoint(x: 42, y: 2)], color: MediaColor(1, 1, 1), size: 30, text: "■■")
        let marked = try result(edits(.annotate(text)))
        #expect((42..<78).contains { x in (2..<38).contains { color(marked, x, $0) == "w" } })
    }

    @Test func mosaicMixesPixelsOnlyInsideItsBox() throws {
        let box = MediaAnnotation(shape: .mosaic, points: [CGPoint(x: 36, y: 12), CGPoint(x: 44, y: 28)], color: .palette[0], size: 1)
        let m = try result(edits(.annotate(box)))
        #expect(color(m, 39, 20) != "r" || color(m, 41, 20) != "b")
        #expect(color(m, 30, 20) == "r")
        #expect(color(m, 50, 20) == "b")
    }

    @Test func resizesAndConverts() throws {
        for format in ImageFormat.writable {
            let image = try open()
            let data = try image.encode(MediaEdits(), options: .init(format: format, size: CGSize(width: 160, height: 80)))
            let source = try #require(CGImageSourceCreateWithData(data as CFData, nil))
            #expect(CGImageSourceGetType(source) as String? == format.type.identifier)
            let out = decode(data)
            #expect((out.width, out.height) == (160, 80), "\(format)")
            #expect(color(out, 40, 60) == "r", "\(format)")
        }
    }

    @Test func lowerQualityIsSmaller() throws {
        let image = try open()
        let big = CGSize(width: 800, height: 400)
        let high = try image.encode(MediaEdits(), options: .init(format: .jpeg, quality: 0.95, size: big))
        let low = try image.encode(MediaEdits(), options: .init(format: .jpeg, quality: 0.2, size: big))
        #expect(low.count < high.count)
    }

    @Test func transparencyBecomesWhiteInJPEG() throws {
        let ctx = CGContext(data: nil, width: 20, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        let url = dir.path("clear.png")
        write([ctx.makeImage()!], .png, to: url)
        let out = decode(try EditableImage(url: url).encode(MediaEdits(), options: .init(format: .jpeg)))
        #expect(color(out, 10, 10) == "w")
    }

    @Test func orientationIsAppliedOnceAndMetadataKept() throws {
        let image = try open("o.jpg", .jpeg, properties: [
            kCGImagePropertyOrientation: 6,
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 31.0, kCGImagePropertyGPSLatitudeRef: "N"],
        ])
        #expect(image.pixelSize == CGSize(width: 40, height: 80))
        func props(_ d: Data) -> [CFString: Any] {
            CGImageSourceCopyPropertiesAtIndex(CGImageSourceCreateWithData(d as CFData, nil)!, 0, nil) as! [CFString: Any]
        }
        let kept = try image.encode(MediaEdits(), options: .init(format: .jpeg))
        #expect((decode(kept).width, decode(kept).height) == (40, 80))
        #expect(props(kept)[kCGImagePropertyOrientation] as? Int ?? 1 == 1)
        #expect(props(kept)[kCGImagePropertyGPSDictionary] != nil)
        #expect(color(decode(kept), 36, 3) == "g")
        let stripped = try image.encode(MediaEdits(), options: .init(format: .jpeg, stripsMetadata: true))
        #expect(props(stripped)[kCGImagePropertyGPSDictionary] == nil)
    }

    @Test func animatedGIFKeepsFrames() throws {
        let url = dir.path("a.gif")
        write([sampleImage(), sampleImage(), sampleImage()], .gif, to: url,
              properties: [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.2]])
        let image = try EditableImage(url: url)
        #expect(image.frameCount == 3)
        #expect(image.canOverwrite)
        let out = CGImageSourceCreateWithData(try image.encode(edits(.rotateRight), options: .init(format: .gif)) as CFData, nil)!
        #expect(CGImageSourceGetCount(out) == 3)
        let gif = (CGImageSourceCopyPropertiesAtIndex(out, 2, nil) as? [CFString: Any])?[kCGImagePropertyGIFDictionary] as? [CFString: Any]
        #expect(gif?[kCGImagePropertyGIFDelayTime] as? Double == 0.2)
    }

    @Test func overwriteNeedsAMatchingSinglePageFile() throws {
        #expect(try open().canOverwrite)
        #expect(try !open("fake.jpg", .png).canOverwrite)
        let pages = dir.path("pages.tiff")
        write([sampleImage(), sampleImage()], .tiff, to: pages)
        #expect(try !EditableImage(url: pages).canOverwrite)
        let svg = dir.write("v.svg", "<svg xmlns='http://www.w3.org/2000/svg' width='20' height='10'><rect width='20' height='10' fill='red'/></svg>")
        let vector = try EditableImage(url: svg)
        #expect(!vector.canOverwrite)
        #expect(vector.pixelSize == CGSize(width: 40, height: 20))
        #expect(throws: MediaEditError.unreadable) { try EditableImage(url: dir.write("bad.png", "nope")) }
    }

    @Test func installReplacesAndCreates() throws {
        let target = dir.write("t.txt", "old")
        for (dest, text) in [(target, "new"), (dir.path("fresh.txt"), "one")] {
            let temp = try MediaFile.temporaryURL(for: dest, ext: "txt")
            try Data(text.utf8).write(to: temp)
            try MediaFile.install(temp, at: dest)
            #expect(try String(contentsOf: dest, encoding: .utf8) == text)
        }
    }
}

@Suite struct VideoEditingTests {
    let dir = TempDir("video")

    /// 160 × 120, 10 fps, 2 s: the sample picture on every frame.
    private func makeVideo() async throws -> URL {
        let url = dir.path("\(UUID().uuidString).mov")
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 120])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 120])
        writer.add(input)
        #expect(writer.startWriting())
        writer.startSession(atSourceTime: .zero)
        let picture = CIImage(cgImage: sampleImage(160, 120))
        for i in 0..<20 {
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &buffer)
            MediaRenderer.context.render(picture, to: buffer!)
            #expect(adaptor.append(buffer!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 10)))
        }
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: 20, timescale: 10))
        await writer.finishWriting()
        return url
    }

    private func export(_ e: MediaEdits, _ options: VideoExportOptions) async throws -> (URL, VideoInfo) {
        let asset = AVURLAsset(url: try await makeVideo())
        let info = try await VideoInfo.load(asset)
        let out = dir.path("\(UUID().uuidString).\(options.format.rawValue)")
        try await VideoEditing.export(asset, info: info, edits: e, options: options, to: out) { _ in }
        return (out, info)
    }

    @Test(arguments: [(VideoCodec.h264, CGSize(width: 60, height: 81), 1.0), (.hevc, CGSize(width: 480, height: 640), 8.0)])
    func transcodesWithEditsTrimAndSize(codec: VideoCodec, size: CGSize, unit: Double) async throws {
        let line = MediaAnnotation(shape: .line, points: [CGPoint(x: 100, y: 90), CGPoint(x: 140, y: 90)],
                                   color: MediaColor(1, 1, 1), size: 20)
        let (url, _) = try await export(edits(.annotate(line), .rotateRight), VideoExportOptions(
            format: .mp4, codec: codec, quality: .high, size: size, range: 0.5...1.5))
        let asset = AVURLAsset(url: url)
        let info = try await VideoInfo.load(asset)
        #expect(info.size.width == size.width && abs(info.size.height - size.height) <= 1)
        #expect(Int(info.size.height) % 2 == 0)
        #expect(abs(info.duration - 1) < 0.15)
        #expect(info.codec == codec)
        let frame = try await VideoEditing.frame(of: asset, info: info, edits: MediaEdits(), at: 0.5)
        #expect(color(frame, Int(55 * unit), Int(5 * unit)) == "g")
        #expect(color(frame, Int(8 * unit), Int(10 * unit)) == "r")
        #expect(color(frame, Int(15 * unit), Int(60 * unit)) == "w")
        #expect(color(frame, Int(45 * unit), Int(60 * unit)) == "b")
    }

    @Test func untouchedVideoIsCopied() async throws {
        let options = VideoExportOptions(format: .mp4, codec: .h264, range: 0...1)
        let (url, source) = try await export(MediaEdits(), options)
        #expect(VideoEditing.copiesSamples(source, MediaEdits(), options))
        let info = try await VideoInfo.load(AVURLAsset(url: url))
        #expect(info.size == source.size)
        #expect(abs(info.duration - 1) < 0.15)
    }

    @Test func exportsGIFAndRejectsMissingAudio() async throws {
        let (url, _) = try await export(edits(.rotateLeft), VideoExportOptions(format: .gif, range: 0...1))
        let source = try #require(CGImageSourceCreateWithURL(url as CFURL, nil))
        #expect(CGImageSourceGetCount(source) == 10)
        let image = try #require(CGImageSourceCreateImageAtIndex(source, 3, nil))
        #expect((image.width, image.height) == (120, 160))
        await #expect(throws: MediaEditError.noAudioTrack) { try await export(MediaEdits(), VideoExportOptions(format: .m4a)) }
    }

    @Test func smallerQualityMeansLowerBitrate() {
        let info = VideoInfo(size: CGSize(width: 1920, height: 1080), duration: 10, frameRate: 30, bitrate: 8_000_000,
                             hasAudio: true, codec: .h264)
        let rates = VideoQuality.allCases.map {
            VideoEditing.videoBitrate(info, MediaEdits(), VideoExportOptions(format: .mp4, quality: $0))
        }
        #expect(rates == rates.sorted(by: >))
        #expect(rates[0] == 8_000_000)
    }
}
