import SwiftUI
import KingServices
import FileOneCore

/// Shared frame of the save panels: options, then 「覆盖原文件」 or 「另存为…」.
private struct ExportSheet<Options: View>: View {
    let session: DocumentSession
    let editor: MediaEditor
    /// Why the original can't be replaced with the chosen options; nil when it can.
    let overwriteIssue: String?
    let isValid: Bool
    let export: () -> Workspace.MediaExport
    @ViewBuilder var options: Options

    @State private var progress = 0.0
    @State private var error: String?
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(L("Save “\(session.displayName)”", zh: "保存“\(session.displayName)”"))
                .font(.ui(size: 15, weight: .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 12) { options }
                .disabled(task != nil)
            if let error {
                Label(error, systemImage: "xmark.octagon.fill").foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            } else if let overwriteIssue {
                Label(overwriteIssue, systemImage: "info.circle").foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if task != nil {
                    if editor.videoInfo != nil { ProgressView(value: progress).frame(width: 160) } else { ProgressView().controlSize(.small) }
                }
                Spacer()
                Button(L("Cancel", zh: "取消")) {
                    if let task { task.cancel() } else { editor.showsExport = false }
                }
                .keyboardShortcut(.cancelAction)
                Button(L("Overwrite original", zh: "覆盖原文件")) { if Workspace.shared.confirmOverwrite(session) { run(export(), to: session.url) } }
                    .disabled(task != nil || overwriteIssue != nil || !isValid)
                Button(L("Save As…", zh: "另存为…")) {
                    let export = export()
                    if let url = Workspace.shared.askMediaDestination(session, export) { run(export, to: url) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(task != nil || !isValid)
            }
        }
        .font(.ui(size: 12.5))
        .padding(20)
        .frame(width: 460)
        .interactiveDismissDisabled(task != nil)
    }

    private func run(_ export: Workspace.MediaExport, to url: URL) {
        error = nil
        progress = 0
        task = Task {
            do {
                try await Workspace.shared.exportMedia(export, to: url) { value in
                    Task { @MainActor in progress = value }
                }
                editor.showsExport = false
                Workspace.shared.mediaDidSave(session, to: url)
            } catch is CancellationError {
            } catch {
                if !Task.isCancelled { self.error = error.localizedDescription }
            }
            task = nil
        }
    }
}

/// Width and height in pixels. Changing one keeps the picture's shape unless the lock is off.
private struct SizeFields: View {
    let original: CGSize
    @Binding var width: Int
    @Binding var height: Int
    @State private var locked = true

    var body: some View {
        HStack(spacing: 6) {
            field(L("W", zh: "宽"), Binding(get: { width }, set: { w in
                width = w
                if locked { height = max(Int((Double(w) * original.height / original.width).rounded()), 1) }
            }))
            Text("×").foregroundStyle(.secondary).fixedSize()
            field(L("High", zh: "高"), Binding(get: { height }, set: { h in
                height = h
                if locked { width = max(Int((Double(h) * original.width / original.height).rounded()), 1) }
            }))
            IconButton(symbol: locked ? "lock" : "lock.open", label: locked ? L("Aspect ratio locked", zh: "已锁定宽高比") : L("Aspect ratio unlocked", zh: "未锁定宽高比"), size: 24, isOn: locked) {
                locked.toggle()
                if locked { height = max(Int((Double(width) * original.height / original.width).rounded()), 1) }
            }
            Menu(L("Scale", zh: "比例")) {
                ForEach([100, 75, 50, 25], id: \.self) { percent in
                    Button("\(percent)%") {
                        width = max(Int((original.width * Double(percent) / 100).rounded()), 1)
                        height = max(Int((original.height * Double(percent) / 100).rounded()), 1)
                    }
                }
            }
            .fixedSize()
        }
    }

    private func field(_ label: String, _ value: Binding<Int>) -> some View {
        TextField(label, value: value, format: .number.grouping(.never))
            .textFieldStyle(.roundedBorder)
            .multilineTextAlignment(.trailing)
            .frame(width: 70)
            .accessibilityLabel(label)
    }

    static func isValid(_ width: Int, _ height: Int) -> Bool { (1...16384).contains(width) && (1...16384).contains(height) }
}

private func byteText(_ bytes: Int64) -> String { ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) }

private func label(_ text: String) -> some View {
    Text(text).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
}

// MARK: Images

struct ImageExportSheet: View {
    let session: DocumentSession
    let editor: MediaEditor
    let image: EditableImage
    @State private var format: ImageFormat
    @State private var quality = 0.85
    @State private var width: Int
    @State private var height: Int
    @State private var stripsMetadata = false
    @State private var estimate: Int?

    init(session: DocumentSession, editor: MediaEditor, image: EditableImage) {
        self.session = session
        self.editor = editor
        self.image = image
        _format = State(initialValue: image.format ?? .png)
        _width = State(initialValue: Int(editor.canvasSize.width))
        _height = State(initialValue: Int(editor.canvasSize.height))
    }

    private var options: ImageExportOptions {
        let size = CGSize(width: width, height: height)
        return ImageExportOptions(format: format, quality: quality, size: size == editor.canvasSize ? nil : size, stripsMetadata: stripsMetadata)
    }

    private var isValid: Bool { SizeFields.isValid(width, height) }

    private var overwriteIssue: String? {
        if image.format == nil { return L("King can’t write this file type. Save as a new file.", zh: "King 不能写回这种文件，请另存为新文件。") }
        if !image.canOverwrite { return L("This file has \(image.frameCount) frames or pages. Only the first page can be saved as a new file.", zh: "文件包含 \(image.frameCount) 帧或多页，只能把第一页另存为新文件。") }
        if format != image.format { return L("After converting format, save as a new file. The original is kept.", zh: "转换格式后请另存为新文件，原文件会保留。") }
        return nil
    }

    var body: some View {
        ExportSheet(session: session, editor: editor, overwriteIssue: overwriteIssue, isValid: isValid,
                    export: { .image(image, editor.edits, options) }) {
            GridRow {
                label(L("Format", zh: "格式"))
                HStack {
                    Picker(L("Format", zh: "格式"), selection: $format) { ForEach(ImageFormat.writable) { Text($0.title).tag($0) } }
                        .labelsHidden()
                        .fixedSize()
                    if image.frameCount > 1, format != .gif, image.format == .gif {
                        Text(L("Keep only the first frame of the animation", zh: "只保留动图的第一帧")).foregroundStyle(.orange)
                    }
                }
            }
            GridRow {
                label(L("Resolution", zh: "分辨率"))
                SizeFields(original: editor.canvasSize, width: $width, height: $height)
            }
            if format.hasQuality {
                GridRow {
                    label(L("Compression quality", zh: "压缩质量"))
                    HStack {
                        Slider(value: $quality, in: 0.1...1) { Text(L("Compression quality", zh: "压缩质量")) }.labelsHidden()
                        Text("\(Int((quality * 100).rounded()))%").monospacedDigit().frame(width: 40, alignment: .trailing)
                    }
                }
            }
            GridRow {
                label(L("Privacy", zh: "隐私"))
                Toggle(L("Remove capture info and location", zh: "移除拍摄信息和位置"), isOn: $stripsMetadata)
            }
            GridRow {
                label(L("File size", zh: "文件大小"))
                HStack(spacing: 4) {
                    Text(byteText(session.fileSize))
                    Image(systemName: "arrow.right").font(.ui(size: 10)).foregroundStyle(.tertiary)
                    if let estimate { Text(byteText(Int64(estimate))).fontWeight(.medium) } else { Text(L("Calculating…", zh: "计算中…")).foregroundStyle(.tertiary) }
                }
                .monospacedDigit()
            }
        }
        .task(id: options) {
            estimate = nil
            guard isValid else { return }
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let (image, edits, options) = (image, editor.edits, options)
            let work = Task.detached(priority: .utility) { try image.encode(edits, options: options).count }
            let count = await withTaskCancellationHandler { try? await work.value } onCancel: { work.cancel() }
            if !Task.isCancelled { estimate = count }
        }
    }
}

// MARK: Videos

struct VideoExportSheet: View {
    let session: DocumentSession
    let editor: MediaEditor
    let info: VideoInfo
    @State private var format: VideoFormat
    @State private var codec: VideoCodec
    @State private var quality = VideoQuality.original
    @State private var width: Int
    @State private var height: Int

    init(session: DocumentSession, editor: MediaEditor, info: VideoInfo) {
        self.session = session
        self.editor = editor
        self.info = info
        _format = State(initialValue: VideoFormat.forURL(session.url) ?? .mp4)
        _codec = State(initialValue: info.codec ?? .h264)
        _width = State(initialValue: Int(editor.canvasSize.width))
        _height = State(initialValue: Int(editor.canvasSize.height))
    }

    private var options: VideoExportOptions {
        let size = CGSize(width: width, height: height)
        return VideoExportOptions(format: format, codec: codec, quality: quality, size: size == editor.canvasSize ? nil : size,
                                  range: editor.range, isMuted: editor.isMuted)
    }

    private var overwriteIssue: String? {
        guard let own = VideoFormat.forURL(session.url) else { return L("King can’t write this file type. Save as a new file.", zh: "King 不能写回这种文件，请另存为新文件。") }
        return own == format ? nil : L("After converting format, save as a new file. The original is kept.", zh: "转换格式后请另存为新文件，原文件会保留。")
    }

    private var gifTooLong: Bool {
        format == .gif && editor.trim.upperBound - editor.trim.lowerBound > VideoEditing.maxGIFDuration
    }

    private var formats: [VideoFormat] { VideoFormat.allCases.filter { $0 != .m4a || (info.hasAudio && !editor.isMuted) } }

    var body: some View {
        ExportSheet(session: session, editor: editor, overwriteIssue: overwriteIssue,
                    isValid: SizeFields.isValid(width, height) && !gifTooLong,
                    export: { .video(url: session.url, info, editor.edits, options) }) {
            GridRow {
                label(L("Format", zh: "格式"))
                HStack {
                    Picker(L("Format", zh: "格式"), selection: $format) { ForEach(formats) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                    if gifTooLong { Text(L("GIF can be at most 60 seconds. Trim the duration first.", zh: "GIF 最长 60 秒，请先裁剪时长")).foregroundStyle(.orange) }
                }
            }
            if format != .m4a {
                GridRow {
                    label(L("Resolution", zh: "分辨率"))
                    HStack(spacing: 6) {
                        SizeFields(original: editor.canvasSize, width: $width, height: $height)
                        Menu(L("Presets", zh: "常用")) {
                            ForEach([2160, 1080, 720, 480], id: \.self) { side in
                                Button("\(side)p") { setShortSide(side) }
                                    .disabled(CGFloat(side) > min(editor.canvasSize.width, editor.canvasSize.height))
                            }
                        }
                        .fixedSize()
                    }
                }
            }
            if format.isMovie {
                GridRow {
                    label(L("Compression", zh: "压缩"))
                    Picker(L("Compression", zh: "压缩"), selection: $quality) { ForEach(VideoQuality.allCases) { Text($0.title).tag($0) } }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .fixedSize()
                }
                GridRow {
                    label(L("Encoding", zh: "编码"))
                    Picker(L("Encoding", zh: "编码"), selection: $codec) { ForEach(VideoCodec.allCases) { Text($0.title).tag($0) } }.labelsHidden().fixedSize()
                }
            }
            GridRow {
                label(L("File size", zh: "文件大小"))
                HStack(spacing: 4) {
                    Text(byteText(session.fileSize))
                    if let bytes = VideoEditing.estimatedBytes(info, editor.edits, options) {
                        Image(systemName: "arrow.right").font(.ui(size: 10)).foregroundStyle(.tertiary)
                        Text(L("About \(byteText(bytes))", zh: "约 \(byteText(bytes))")).fontWeight(.medium)
                    }
                    if VideoEditing.copiesSamples(info, editor.edits, options) {
                        Text(L("· Video is copied without re-encoding, lossless", zh: "· 画面不重新编码，无损")).foregroundStyle(.secondary)
                    }
                }
                .monospacedDigit()
            }
        }
        .onChange(of: format) { old, format in
            // Full-size GIFs are huge; start from a sensible width.
            if format == .gif, width > 640 { setSize(640 / editor.canvasSize.width) } else if old == .gif { setSize(1) }
        }
    }

    private func setShortSide(_ side: Int) { setSize(CGFloat(side) / min(editor.canvasSize.width, editor.canvasSize.height)) }

    private func setSize(_ scale: CGFloat) {
        width = max(Int((editor.canvasSize.width * scale).rounded()), 1)
        height = max(Int((editor.canvasSize.height * scale).rounded()), 1)
    }
}
