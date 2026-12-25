import AVFoundation
import SwiftUI
import KingServices
import FileOneCore

/// Image and video editor (spec 04 §7): a tool row, the canvas, and a timeline for videos.
struct MediaEditorView: View {
    let session: DocumentSession
    @Bindable var editor: MediaEditor

    var body: some View {
        VStack(spacing: 0) {
            MediaToolRow(editor: editor)
                .disabled(editor.content == nil)
            Rectangle().fill(Color.chromeLine).frame(height: 1)
            if let error = editor.loadError {
                MessageView(symbol: "exclamationmark.triangle", title: L("Can’t edit “\(session.displayName)”", zh: "无法编辑“\(session.displayName)”"), message: error) {
                    Button(L("Back to viewing", zh: "返回查看")) { Workspace.shared.endMediaEditing(session) }
                }
            } else {
                canvas
                if let info = editor.videoInfo { VideoTimeline(session: session, editor: editor, info: info) }
            }
        }
        .task(id: "\(session.url.path)|\(session.contentVersion)") {
            await editor.load(session.url, isVideo: session.isVideo)
        }
        .onChange(of: editor.canvasSize) { _, size in
            session.viewerInfo = "\(Int(size.width)) × \(Int(size.height))"
        }
        .onDisappear { editor.pause() }
        .sheet(isPresented: $editor.showsExport) {
            switch editor.content {
            case .image(let image): ImageExportSheet(session: session, editor: editor, image: image)
            case .video(_, let info): VideoExportSheet(session: session, editor: editor, info: info)
            case nil: EmptyView()
            }
        }
    }

    private var canvas: some View {
        GeometryReader { geo in
            let size = fitted(editor.display.size, in: CGSize(width: geo.size.width - 48, height: geo.size.height - 48))
            ZStack {
                if editor.display.size == .zero {
                    ProgressView().controlSize(.small)
                } else {
                    Group {
                        if editor.videoInfo != nil {
                            PlayerLayerView(player: editor.player)
                        } else if let picture = editor.display.picture {
                            Image(decorative: picture, scale: 1).resizable().interpolation(.high)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .shadow(color: .black.opacity(0.15), radius: 6, y: 2)
                    MediaCanvas(editor: editor)
                        .frame(width: size.width, height: size.height)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .background(Color.primary.opacity(0.03))
    }

    /// Fits the viewport. Small pictures are enlarged a little so there is room to draw on them.
    private func fitted(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0, box.width > 0, box.height > 0 else { return .zero }
        let fit = min(box.width / size.width, box.height / size.height)
        let scale = min(fit, max(1, 320 / max(size.width, size.height)))
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

// MARK: Tools

private struct MediaToolRow: View {
    @Bindable var editor: MediaEditor
    @State private var showsAdjustments = false

    private static let shapes: [(MediaAnnotation.Shape, String, String)] = [
        (.pen, "pencil.tip", L("Brush", zh: "画笔")), (.highlighter, "highlighter", L("Highlighter", zh: "荧光笔")), (.line, "line.diagonal", L("Straight", zh: "直线")),
        (.arrow, "arrow.up.right", L("Arrow", zh: "箭头")), (.rectangle, "rectangle", L("Rectangle", zh: "矩形")), (.ellipse, "circle", L("Ellipse", zh: "椭圆")),
        (.text, "textformat", L("Text", zh: "文字")), (.mosaic, "checkerboard.rectangle", L("Mosaic", zh: "马赛克")),
    ]

    var body: some View {
        Group {
            if editor.tool == .crop {
                cropRow
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { transforms; separator; marks; separator; style; Spacer(minLength: 8); history }
                    VStack(spacing: 4) {
                        HStack(spacing: 6) { transforms; Spacer(minLength: 8); history }
                        HStack(spacing: 6) { marks; separator; style; Spacer(minLength: 0) }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    @ViewBuilder private var transforms: some View {
        button("rotate.left", L("Rotate left 90°", zh: "向左旋转 90°")) { editor.apply(.rotateLeft, name: L("Rotate", zh: "旋转")) }
        button("rotate.right", L("Rotate right 90°", zh: "向右旋转 90°")) { editor.apply(.rotateRight, name: L("Rotate", zh: "旋转")) }
        button("arrow.left.and.right.righttriangle.left.righttriangle.right", L("Flip horizontal", zh: "水平翻转")) { editor.apply(.flipHorizontal, name: L("Flip", zh: "翻转")) }
        button("arrow.up.and.down.righttriangle.up.righttriangle.down", L("Flip vertical", zh: "垂直翻转")) { editor.apply(.flipVertical, name: L("Flip", zh: "翻转")) }
        button("crop", L("Crop", zh: "裁剪")) { editor.select(.crop) }
        ToolbarButton(symbol: "slider.horizontal.3", help: L("Brightness, contrast, saturation", zh: "亮度、对比度、饱和度"), isOn: !editor.edits.adjustments.isNeutral) {
            showsAdjustments.toggle()
        }
        .popover(isPresented: $showsAdjustments, arrowEdge: .bottom) { adjustments }
        ToolbarButton(title: L("Size & format", zh: "尺寸与格式"), help: L("Change resolution, convert format, compress", zh: "调整分辨率、转换格式、压缩"), kind: .soft) {
            editor.finishPending()
            editor.pause()
            editor.showsExport = true
        }
        .fixedSize()
    }

    @ViewBuilder private var marks: some View {
        ToolbarButton(symbol: "cursorarrow", help: L("Select and move annotations, ⌫ to delete", zh: "选择、移动标注，⌫ 删除"), isOn: editor.tool == .select) { editor.select(.select) }
        ForEach(Self.shapes, id: \.0) { shape, symbol, title in
            let help = editor.videoInfo == nil ? title : L("\(title) (shown for the whole video)", zh: "\(title)（显示在整段视频中）")
            ToolbarButton(symbol: symbol, help: help, isOn: editor.tool == .draw(shape)) { editor.select(.draw(shape)) }
        }
    }

    @ViewBuilder private var style: some View {
        ForEach(MediaColor.palette, id: \.self) { color in
            Button { editor.color = color } label: {
                Circle()
                    .fill(Color(cgColor: color.cgColor))
                    .overlay(Circle().strokeBorder(Color.primary.opacity(0.25), lineWidth: 0.5))
                    .frame(width: 14, height: 14)
                    .padding(3)
                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: editor.color == color ? 2 : 0))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Color \((MediaColor.palette.firstIndex(of: color) ?? 0) + 1)", zh: "颜色 \((MediaColor.palette.firstIndex(of: color) ?? 0) + 1)"))
            .accessibilityAddTraits(editor.color == color ? .isSelected : [])
        }
        ToolbarMenu(symbol: "lineweight", help: L("Line thickness and text size", zh: "线条粗细和文字大小")) {
            Picker(L("Thickness", zh: "粗细"), selection: $editor.stroke) {
                Text(L("Thin", zh: "细")).tag(0.002)
                Text(L("Medium", zh: "中")).tag(0.004)
                Text(L("Thick", zh: "粗")).tag(0.008)
                Text(L("Extra thick", zh: "特粗")).tag(0.016)
            }
            .pickerStyle(.inline)
            .labelsHidden()
        }
    }

    @ViewBuilder private var history: some View {
        button("arrow.uturn.backward", L("Undo ⌘Z", zh: "撤销 ⌘Z"), disabled: !editor.canUndo) { editor.undo() }
        button("arrow.uturn.forward", L("Redo ⇧⌘Z", zh: "重做 ⇧⌘Z"), disabled: !editor.canRedo) { editor.redo() }
        ToolbarButton(title: L("Revert", zh: "还原"), help: L("Remove all edits (can be undone)", zh: "去掉全部修改（可撤销）"), kind: .text, disabled: !editor.hasChanges) { editor.revertAll() }
            .fixedSize()
    }

    private var cropRow: some View {
        HStack(spacing: 6) {
            ForEach([(L("Free", zh: "自由"), nil), ("1:1", 1), ("4:3", 4 / 3), ("3:4", 3 / 4), ("16:9", 16 / 9), ("9:16", 9 / 16)] as [(String, CGFloat?)],
                    id: \.0) { title, aspect in
                ToolbarButton(title: title, help: L("Crop ratio \(title)", zh: "裁剪比例 \(title)"), kind: .text, isOn: editor.cropAspect == aspect) {
                    editor.setCropAspect(aspect)
                }
            }
            Spacer(minLength: 8)
            if let r = editor.cropRect {
                Text(verbatim: "\(Int(r.width.rounded())) × \(Int(r.height.rounded()))")
                    .font(.ui(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            ToolbarButton(title: L("Cancel crop", zh: "取消裁剪"), help: L("Cancel crop", zh: "取消裁剪"), kind: .text) { editor.cancelCrop() }
            ToolbarButton(title: L("Apply crop", zh: "应用裁剪"), help: L("Apply crop ↩", zh: "应用裁剪 ↩"), kind: .primary) { editor.applyCrop() }
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private var adjustments: some View {
        VStack(alignment: .leading, spacing: 10) {
            slider(L("Brightness", zh: "亮度"), \.brightness, -1...1)
            slider(L("Contrast", zh: "对比度"), \.contrast, 0.25...1.75)
            slider(L("Saturation", zh: "饱和度"), \.saturation, 0...2)
            Button(L("Reset Adjustments", zh: "还原调整")) { editor.resetAdjustments() }
                .disabled(editor.edits.adjustments.isNeutral)
                .frame(maxWidth: .infinity, alignment: .trailing)
        }
        .font(.ui(size: 12))
        .padding(14)
        .frame(width: 280)
    }

    private func slider(_ title: String, _ key: WritableKeyPath<MediaAdjustments, Double>, _ range: ClosedRange<Double>) -> some View {
        HStack {
            Text(title).frame(width: 44, alignment: .leading)
            Slider(value: Binding(get: { editor.edits.adjustments[keyPath: key] }, set: { editor.setAdjustment(key, $0) }), in: range) {
                Text(title)
            } onEditingChanged: { editing in
                if editing { editor.beginChange() } else { editor.endChange(L("Adjust \(title)", zh: "调整\(title)")) }
            }
            .labelsHidden()
        }
    }

    private func button(_ symbol: String, _ help: String, disabled: Bool = false, action: @escaping () -> Void) -> some View {
        ToolbarButton(symbol: symbol, help: help, disabled: disabled, action: action)
    }

    private var separator: some View {
        Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 1, height: 18).padding(.horizontal, 2).accessibilityHidden(true)
    }
}

// MARK: Timeline

/// Playback, trimming and frame capture under a video.
private struct VideoTimeline: View {
    let session: DocumentSession
    let editor: MediaEditor
    let info: VideoInfo
    @State private var thumbnails: [CGImage] = []

    private static let height: CGFloat = 40
    private static let handleWidth: CGFloat = 10

    var body: some View {
        HStack(spacing: 10) {
            ToolbarButton(symbol: editor.isPlaying ? "pause.fill" : "play.fill", help: editor.isPlaying ? L("Pause Space", zh: "暂停 空格") : L("Play Space", zh: "播放 空格")) {
                editor.togglePlayback()
            }
            Text("\(Self.format(editor.currentTime)) / \(Self.format(editor.trim.upperBound - editor.trim.lowerBound))")
                .font(.ui(size: 11.5).monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize()
                .hoverTip(L("Current position / kept duration", zh: "当前位置 / 保留的时长"))
            strip.frame(height: Self.height)
            if info.hasAudio {
                ToolbarButton(symbol: editor.isMuted ? "speaker.slash" : "speaker.wave.2",
                              help: editor.isMuted ? L("Unmute", zh: "恢复声音") : L("Remove audio", zh: "去掉声音"), isOn: editor.isMuted) { editor.toggleMuted() }
            }
            ToolbarButton(symbol: "camera", help: L("Save current frame as image", zh: "把当前画面存为图片")) { captureFrame() }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
        .task(id: "\(session.url.path)|\(session.contentVersion)") { await loadThumbnails() }
    }

    private var strip: some View {
        GeometryReader { geo in
            let inner = max(geo.size.width - Self.handleWidth * 2, 1)
            let duration = max(info.duration, 0.01)
            let x0 = inner * editor.trim.lowerBound / duration
            let x1 = inner * editor.trim.upperBound / duration
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(thumbnails.indices, id: \.self) { i in
                        Image(decorative: thumbnails[i], scale: 1).resizable().aspectRatio(contentMode: .fill)
                            .frame(width: inner / CGFloat(max(thumbnails.count, 1)), height: Self.height)
                            .clipped()
                    }
                }
                .frame(width: inner, height: Self.height, alignment: .leading)
                .background(Color.primary.opacity(0.08))
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                    editor.pause()
                    editor.seek(to: min(max(v.location.x / inner * duration, editor.trim.lowerBound), editor.trim.upperBound))
                })
                .offset(x: Self.handleWidth)
                Group {
                    Color.black.opacity(0.5).frame(width: max(x0, 0)).offset(x: Self.handleWidth)
                    Color.black.opacity(0.5).frame(width: max(inner - x1, 0)).offset(x: Self.handleWidth + x1)
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 2)
                        .frame(width: x1 - x0 + Self.handleWidth * 2).offset(x: x0)
                    Rectangle().fill(.white).frame(width: 2).shadow(radius: 1)
                        .offset(x: Self.handleWidth + min(max(editor.currentTime / duration, 0), 1) * inner - 1)
                }
                .allowsHitTesting(false)
                handle(L("Trim start", zh: "裁剪起点"), x: x0, value: editor.trim.lowerBound) { editor.setTrim(start: $0) } position: { $0 / inner * duration }
                handle(L("Trim end", zh: "裁剪终点"), x: x1 + Self.handleWidth, value: editor.trim.upperBound) { editor.setTrim(end: $0) } position: {
                    ($0 - Self.handleWidth) / inner * duration
                }
            }
            .coordinateSpace(name: "strip")
        }
    }

    private func handle(_ label: String, x: CGFloat, value: Double, set: @escaping (Double) -> Void,
                        position: @escaping (CGFloat) -> Double) -> some View {
        RoundedRectangle(cornerRadius: 4)
            .fill(Color.accentColor)
            .overlay(Capsule().fill(.white.opacity(0.9)).frame(width: 2, height: 14))
            .frame(width: Self.handleWidth, height: Self.height)
            .contentShape(Rectangle())
            .offset(x: x)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .named("strip"))
                .onChanged { v in
                    editor.pause()
                    editor.beginChange()
                    set(position(v.location.x))
                }
                .onEnded { _ in editor.endChange(L("Trim duration", zh: "裁剪时长")) })
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(Self.format(value))
            .accessibilityAdjustableAction { direction in
                editor.beginChange()
                set(value + (direction == .increment ? 0.5 : -0.5))
                editor.endChange(L("Trim duration", zh: "裁剪时长"))
            }
    }

    private func loadThumbnails() async {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: session.url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 160, height: 160)
        let count = 12
        var images: [CGImage] = []
        for i in 0..<count {
            let time = CMTime(seconds: info.duration * (Double(i) + 0.5) / Double(count), preferredTimescale: 600)
            guard let image = try? await generator.image(at: time).image else { continue }
            if Task.isCancelled { return }
            images.append(image)
        }
        thumbnails = images
    }

    private func captureFrame() {
        editor.commitText?()
        editor.pause()
        let ws = Workspace.shared
        guard case .video(let asset, let info) = editor.content else { return }
        let folder = session.url.deletingLastPathComponent()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FileService.uniqueName(L("\(session.url.deletingPathExtension().lastPathComponent) screenshot", zh: "\(session.url.deletingPathExtension().lastPathComponent) 截图"), ext: "png", in: folder)
        panel.directoryURL = folder
        panel.allowedContentTypes = [.png]
        guard panel.runModal() == .OK, let dest = panel.url?.standardizedFileURL else { return }
        let (edits, time) = (editor.edits, editor.currentTime)
        Task {
            do {
                let frame = try await VideoEditing.frame(of: asset, info: info, edits: edits, at: time)
                guard let png = NSBitmapImageRep(cgImage: frame).representation(using: .png, properties: [:]) else {
                    throw MediaEditError.encodingFailed(nil)
                }
                try png.write(to: dest, options: .atomic)
                ws.mediaDidWrite(dest)
                ws.offerToOpen(dest)
            } catch {
                ws.errorMessage = L("Couldn’t save screenshot: \(error.localizedDescription)", zh: "无法保存截图：\(error.localizedDescription)")
            }
        }
    }

    static func format(_ seconds: Double) -> String {
        let tenths = Int((max(seconds, 0) * 10).rounded(.down))
        let (m, s) = (tenths / 600, tenths / 10 % 60)
        return m >= 60 ? String(format: "%d:%02d:%02d.%d", m / 60, m % 60, s, tenths % 10) : String(format: "%d:%02d.%d", m, s, tenths % 10)
    }
}
