import AVFoundation
import AppKit
import Observation
import KingServices
import FileOneCore

/// Editing state of one image or video (spec 04 §7). Edits stay separate from the file until it is saved.
@MainActor @Observable
final class MediaEditor {
    enum Content {
        case image(EditableImage)
        case video(AVURLAsset, VideoInfo)
    }

    enum Tool: Hashable {
        case select, crop
        case draw(MediaAnnotation.Shape)
    }

    /// What the canvas shows. The picture renders in the background, so size and marks change with it.
    struct Display {
        var baked = MediaEdits()
        var size = CGSize.zero
        /// Images only; videos play in `player`.
        var picture: CGImage?
        var annotations: [MediaAnnotation] = []
    }

    private struct Snapshot: Equatable {
        var edits: MediaEdits
        var range: ClosedRange<Double>?
        var isMuted: Bool
    }

    private(set) var content: Content?
    private(set) var loadError: String?
    private(set) var display = Display()

    private(set) var edits = MediaEdits()
    /// Kept part of a video in seconds; nil keeps everything.
    private(set) var range: ClosedRange<Double>?
    private(set) var isMuted = false

    private(set) var tool = Tool.select
    var color = MediaColor.palette[0]
    /// Stroke width relative to the canvas's long side.
    var stroke = 0.004
    var selectedID: UUID?
    /// Pending crop in canvas pixels while the crop tool is active.
    var cropRect: CGRect?
    /// Width / height the crop is locked to.
    private(set) var cropAspect: CGFloat?
    var showsExport = false

    private(set) var canUndo = false
    private(set) var canRedo = false
    @ObservationIgnored let undoManager = UndoManager()
    /// Finishes text being typed on the canvas.
    @ObservationIgnored var commitText: (() -> Void)?

    // Video playback.
    @ObservationIgnored let player = AVPlayer()
    private(set) var isPlaying = false
    private(set) var currentTime = 0.0
    @ObservationIgnored private var timeObserver: Any?

    @ObservationIgnored private var rendering = false
    @ObservationIgnored private var needsRender = false
    @ObservationIgnored private var changeStart: Snapshot?

    var sourceSize: CGSize {
        switch content {
        case .image(let image): return image.pixelSize
        case .video(_, let info): return info.size
        case nil: return .zero
        }
    }

    var canvasSize: CGSize { edits.canvasSize(from: sourceSize) }
    var hasChanges: Bool { !edits.isEmpty || range != nil || isMuted }
    var strokeWidth: CGFloat { max(max(canvasSize.width, canvasSize.height) * stroke, 1) }

    var videoInfo: VideoInfo? {
        if case .video(_, let info) = content { return info }
        return nil
    }

    // MARK: Loading

    /// Loads (or reloads) the file; edits already made are kept.
    func load(_ url: URL, isVideo: Bool) async {
        do {
            if isVideo {
                let asset = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
                let info = try await VideoInfo.load(asset)
                guard !Task.isCancelled else { return }
                content = .video(asset, info)
                let time = currentTime
                player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
                player.isMuted = isMuted
                observePlayback()
                if time > 0 { seek(to: min(time, info.duration)) }
            } else {
                let image = try await Task.detached(priority: .userInitiated) { try EditableImage(url: url) }.value
                guard !Task.isCancelled else { return }
                content = .image(image)
            }
            loadError = nil
            render()
        } catch {
            guard !Task.isCancelled else { return }
            loadError = error.localizedDescription
        }
    }

    /// Stops playback and releases the file.
    func close() {
        player.pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
        player.replaceCurrentItem(with: nil)
        undoManager.removeAllActions()
    }

    // MARK: Changes and undo

    private var snapshot: Snapshot {
        get { Snapshot(edits: edits, range: range, isMuted: isMuted) }
        set {
            edits = newValue.edits
            range = newValue.range
            isMuted = newValue.isMuted
            player.isMuted = isMuted
            if let id = selectedID, !edits.overlayAnnotations.contains(where: { $0.id == id }) { selectedID = nil }
            if tool == .crop { cropRect = CGRect(origin: .zero, size: canvasSize) }
            render()
        }
    }

    private func change(_ name: String, _ body: (inout Snapshot) -> Void) {
        let before = snapshot
        var after = before
        body(&after)
        guard after != before else { return }
        snapshot = after
        registerUndo(before, name)
    }

    private func registerUndo(_ previous: Snapshot, _ name: String) {
        undoManager.registerUndo(withTarget: self) { editor in
            MainActor.assumeIsolated {
                let current = editor.snapshot
                editor.snapshot = previous
                editor.registerUndo(current, name)
            }
        }
        undoManager.setActionName(name)
        // During undo and redo the stacks settle after this call returns.
        DispatchQueue.main.async { [weak self] in self?.refreshUndoState() }
    }

    private func refreshUndoState() {
        canUndo = undoManager.canUndo
        canRedo = undoManager.canRedo
    }

    func undo() { undoManager.undo(); refreshUndoState() }
    func redo() { undoManager.redo(); refreshUndoState() }

    /// Brackets a continuous change (slider, trim handle, dragging a mark) into one undo step.
    func beginChange() { if changeStart == nil { changeStart = snapshot } }

    func endChange(_ name: String) {
        guard let start = changeStart else { return }
        changeStart = nil
        if start != snapshot { registerUndo(start, name) }
    }

    func apply(_ step: MediaEditStep, name: String) {
        finishPending()
        change(name) { $0.edits.append(step) }
        if tool == .crop { cropRect = CGRect(origin: .zero, size: canvasSize) }
    }

    func revertAll() {
        commitText?()
        change(L("Revert", zh: "还原")) { $0 = Snapshot(edits: MediaEdits(), range: nil, isMuted: false) }
    }

    func setAdjustment(_ key: WritableKeyPath<MediaAdjustments, Double>, _ value: Double) {
        edits.adjustments[keyPath: key] = value
        render()
    }

    func resetAdjustments() { change(L("Reset Adjustments", zh: "还原调整")) { $0.edits.adjustments = MediaAdjustments() } }

    // MARK: Tools

    func select(_ next: Tool) {
        finishPending()
        tool = next
        selectedID = nil
        cropAspect = nil
        cropRect = next == .crop ? CGRect(origin: .zero, size: canvasSize) : nil
    }

    /// Commits text being typed and a crop that was drawn but not applied yet.
    func finishPending() {
        commitText?()
        if tool == .crop { applyCrop() }
    }

    func applyCrop() {
        guard let rect = cropRect else { return }
        let size = canvasSize
        let r = MediaEdits.clampedCrop(rect, in: size)
        cropRect = nil
        tool = .select
        if r.size != size { change(L("Crop", zh: "裁剪")) { $0.edits.append(.crop(r)) } }
    }

    func cancelCrop() {
        cropRect = nil
        tool = .select
    }

    /// Locks the crop to a ratio, using the largest centered box of that shape.
    func setCropAspect(_ aspect: CGFloat?) {
        cropAspect = aspect
        guard let aspect else { return }
        let size = canvasSize
        let w = min(size.width, size.height * aspect)
        let box = CGSize(width: w, height: w / aspect)
        cropRect = CGRect(x: (size.width - box.width) / 2, y: (size.height - box.height) / 2, width: box.width, height: box.height)
    }

    func add(_ annotation: MediaAnnotation) {
        change(L("Add Annotation", zh: "添加标注")) { $0.edits.append(.annotate(annotation)) }
    }

    /// Replaces a mark in place. Between `beginChange` and `endChange` it records no undo step of its own.
    func update(_ annotation: MediaAnnotation) {
        let body: (inout Snapshot) -> Void = { s in
            guard let i = Self.index(of: annotation.id, in: s.edits) else { return }
            s.edits.steps[i] = .annotate(annotation)
        }
        if changeStart != nil { var s = snapshot; body(&s); snapshot = s } else { change(L("Edit Annotation", zh: "修改标注"), body) }
    }

    func deleteSelected() {
        guard let id = selectedID else { return }
        selectedID = nil
        change(L("Delete Annotation", zh: "删除标注")) { s in
            if let i = Self.index(of: id, in: s.edits) { s.edits.steps.remove(at: i) }
        }
    }

    private static func index(of id: UUID, in edits: MediaEdits) -> Int? {
        edits.steps.firstIndex { if case .annotate(let a) = $0 { return a.id == id } else { return false } }
    }

    // MARK: Rendering

    private func render() {
        guard let content else { return }
        let baked = edits.baked
        if !rendering, baked == display.baked, display.size != .zero, content.isVideo || display.picture != nil, !needsReload {
            display.annotations = edits.overlayAnnotations
            return
        }
        // One render at a time; the latest edits follow when it finishes, so sliders stay live.
        guard !rendering else { needsRender = true; return }
        rendering = true
        renderedContentID = contentID
        Task {
            switch content {
            case .image(let image):
                let picture = await Task.detached(priority: .userInitiated) { image.preview(baked) }.value
                show(baked, picture: picture)
            case .video(let asset, let info):
                let composition = baked.isEmpty ? nil
                    : try? await VideoEditing.composition(for: asset, info: info, edits: baked)
                if let item = player.currentItem, item.asset === asset {
                    item.videoComposition = composition
                    // A paused player redraws its frame only after a seek.
                    if !isPlaying { await player.seek(to: player.currentTime(), toleranceBefore: .zero, toleranceAfter: .zero) }
                }
                show(baked, picture: nil)
            }
            rendering = false
            if needsRender { needsRender = false; render() }
        }
    }

    private func show(_ baked: MediaEdits, picture: CGImage?) {
        display = Display(baked: baked, size: baked.canvasSize(from: sourceSize), picture: picture,
                          annotations: edits.baked == baked ? edits.overlayAnnotations : [])
    }

    /// Reloading the file must render again even when the edits are the same.
    @ObservationIgnored private var renderedContentID: ObjectIdentifier?
    private var needsReload: Bool { renderedContentID != contentID }
    private var contentID: ObjectIdentifier? {
        switch content {
        case .image(let image): return ObjectIdentifier(image.identity)
        case .video(let asset, _): return ObjectIdentifier(asset)
        case nil: return nil
        }
    }

    // MARK: Video

    var trim: ClosedRange<Double> { range ?? 0...(videoInfo?.duration ?? 0) }

    /// Moves a trim end; call between `beginChange` and `endChange`.
    func setTrim(start: Double? = nil, end: Double? = nil) {
        guard let duration = videoInfo?.duration, duration > 0 else { return }
        let gap = min(0.2, duration)
        var lower = trim.lowerBound
        var upper = trim.upperBound
        if let start { lower = min(max(start, 0), upper - gap) }
        if let end { upper = max(min(end, duration), lower + gap) }
        lower = max(lower, 0)
        range = lower <= 0.01 && upper >= duration - 0.01 ? nil : lower...max(upper, lower)
        seek(to: start != nil ? lower : upper)
    }

    func toggleMuted() { change(isMuted ? L("Unmute", zh: "恢复声音") : L("Mute", zh: "静音")) { $0.isMuted.toggle() } }

    func togglePlayback() {
        if isPlaying { player.pause(); isPlaying = false; return }
        if currentTime < trim.lowerBound - 0.05 || currentTime >= trim.upperBound - 0.05 { seek(to: trim.lowerBound) }
        player.play()
        isPlaying = true
    }

    func pause() { if isPlaying { togglePlayback() } }

    func seek(to seconds: Double) {
        currentTime = seconds
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 60_000), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    private func observePlayback() {
        guard timeObserver == nil else { return }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying else { return }
                self.currentTime = time.seconds
                if time.seconds >= self.trim.upperBound - 0.02 {
                    self.player.pause()
                    self.isPlaying = false
                }
            }
        }
    }
}

private extension MediaEditor.Content {
    var isVideo: Bool { if case .video = self { return true } else { return false } }
}
