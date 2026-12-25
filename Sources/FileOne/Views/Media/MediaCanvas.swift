import AVFoundation
import AppKit
import SwiftUI
import KingServices
import FileOneCore

/// Plays the edited video under the canvas.
struct PlayerLayerView: NSViewRepresentable {
    let player: AVPlayer

    final class LayerView: NSView {
        let playerLayer = AVPlayerLayer()

        override init(frame: NSRect) {
            super.init(frame: frame)
            layer = playerLayer
            wantsLayer = true
            playerLayer.videoGravity = .resize   // the canvas already has the right shape
        }

        required init?(coder: NSCoder) { nil }
    }

    func makeNSView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        return view
    }

    func updateNSView(_ view: LayerView, context: Context) {}
    static func dismantleNSView(_ view: LayerView, coordinator: ()) { view.playerLayer.player = nil }
}

/// Transparent layer above the picture: draws live marks and handles drawing, selecting, text and cropping.
struct MediaCanvas: NSViewRepresentable {
    let editor: MediaEditor

    func makeNSView(context: Context) -> MediaCanvasView {
        let view = MediaCanvasView(editor: editor)
        editor.commitText = { [weak view] in view?.commitText() }
        return view
    }

    /// Reads everything the canvas draws, so a change to any of it redraws.
    func updateNSView(_ view: MediaCanvasView, context: Context) {
        view.annotations = editor.display.annotations
        view.canvasSize = editor.display.size
        view.cropRect = editor.cropRect
        view.selectedID = editor.selectedID
        view.tool = editor.tool
        view.needsDisplay = true
    }

    static func dismantleNSView(_ view: MediaCanvasView, coordinator: ()) { view.editor.commitText = nil }
}

final class MediaCanvasView: NSView, NSTextFieldDelegate, NSMenuItemValidation {
    let editor: MediaEditor
    var annotations: [MediaAnnotation] = []
    var canvasSize = CGSize.zero
    var cropRect: CGRect?
    var selectedID: UUID?
    var tool = MediaEditor.Tool.select {
        didSet { if tool != oldValue { window?.invalidateCursorRects(for: self) } }
    }

    private var draft: MediaAnnotation?
    private var dragStart = CGPoint.zero
    /// Mark being moved, as it was when the drag began.
    private var moving: MediaAnnotation?
    private var cropDrag: (handle: CropHandle, rect: CGRect)?
    private var textField: NSTextField?
    /// The mark the text field writes: a new one, or an existing one being changed.
    private var textMark: (mark: MediaAnnotation, isNew: Bool)?

    private enum CropHandle: CaseIterable {
        case topLeft, top, topRight, right, bottomRight, bottom, bottomLeft, left, inside

        /// Position in the unit square.
        var unit: CGPoint {
            switch self {
            case .topLeft: return CGPoint(x: 0, y: 0)
            case .top: return CGPoint(x: 0.5, y: 0)
            case .topRight: return CGPoint(x: 1, y: 0)
            case .right: return CGPoint(x: 1, y: 0.5)
            case .bottomRight: return CGPoint(x: 1, y: 1)
            case .bottom: return CGPoint(x: 0.5, y: 1)
            case .bottomLeft: return CGPoint(x: 0, y: 1)
            case .left: return CGPoint(x: 0, y: 0.5)
            case .inside: return CGPoint(x: 0.5, y: 0.5)
            }
        }

        var isCorner: Bool { unit.x != 0.5 && unit.y != 0.5 }
    }

    init(editor: MediaEditor) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel(L("Edit canvas", zh: "编辑画布"))
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override var undoManager: UndoManager? { editor.undoManager }
    override var mouseDownCanMoveWindow: Bool { false }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.window?.makeFirstResponder(self)
        }
    }

    override func resetCursorRects() {
        if tool != .select { addCursorRect(bounds, cursor: tool == .draw(.text) ? .iBeam : .crosshair) }
    }

    // MARK: Coordinates

    /// View points per canvas pixel.
    private var scale: CGFloat { canvasSize.width > 0 ? bounds.width / canvasSize.width : 1 }

    private func canvasPoint(_ event: NSEvent) -> CGPoint {
        let p = convert(event.locationInWindow, from: nil)
        return CGPoint(x: min(max(p.x / scale, 0), canvasSize.width), y: min(max(p.y / scale, 0), canvasSize.height))
    }

    private func viewRect(_ r: CGRect) -> CGRect {
        CGRect(x: r.minX * scale, y: r.minY * scale, width: r.width * scale, height: r.height * scale)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext, canvasSize.width > 0 else { return }
        ctx.saveGState()
        ctx.clip(to: bounds)
        ctx.scaleBy(x: scale, y: scale)
        for a in annotations where a.id != textMark?.mark.id { MediaRenderer.draw(a, in: ctx) }
        if let draft, draft.shape != .mosaic { MediaRenderer.draw(draft, in: ctx) }
        ctx.restoreGState()

        if let draft, draft.shape == .mosaic {
            NSColor.gray.withAlphaComponent(0.45).setFill()
            viewRect(draft.frame).fill()
            outline(viewRect(draft.frame), dashed: true)
        }
        if let id = selectedID, let a = annotations.first(where: { $0.id == id }) {
            outline(viewRect(MediaRenderer.bounds(a)).insetBy(dx: -3, dy: -3), dashed: true)
        }
        if let cropRect { drawCrop(viewRect(cropRect)) }
    }

    private func outline(_ rect: CGRect, dashed: Bool) {
        let path = NSBezierPath(rect: rect)
        path.lineWidth = 1.5
        if dashed { path.setLineDash([5, 3], count: 2, phase: 0) }
        NSColor.controlAccentColor.setStroke()
        path.stroke()
    }

    private func drawCrop(_ rect: CGRect) {
        let shade = NSBezierPath(rect: bounds)
        shade.append(NSBezierPath(rect: rect).reversed)
        NSColor.black.withAlphaComponent(0.5).setFill()
        shade.fill()
        // Thirds.
        let grid = NSBezierPath()
        for i in 1...2 {
            let f = CGFloat(i) / 3
            grid.move(to: CGPoint(x: rect.minX + rect.width * f, y: rect.minY))
            grid.line(to: CGPoint(x: rect.minX + rect.width * f, y: rect.maxY))
            grid.move(to: CGPoint(x: rect.minX, y: rect.minY + rect.height * f))
            grid.line(to: CGPoint(x: rect.maxX, y: rect.minY + rect.height * f))
        }
        NSColor.white.withAlphaComponent(0.4).setStroke()
        grid.lineWidth = 0.5
        grid.stroke()
        let border = NSBezierPath(rect: rect.insetBy(dx: 0.75, dy: 0.75))
        border.lineWidth = 1.5
        NSColor.white.setStroke()
        border.stroke()
        for handle in handles {
            // Kept inside the canvas so handles at its edge stay visible.
            let c = position(handle, in: rect)
            let box = CGRect(x: min(max(c.x - 4.5, 0), bounds.width - 9), y: min(max(c.y - 4.5, 0), bounds.height - 9), width: 9, height: 9)
            let knob = NSBezierPath(ovalIn: box)
            NSColor.white.setFill()
            knob.fill()
            NSColor.black.withAlphaComponent(0.35).setStroke()
            knob.lineWidth = 0.5
            knob.stroke()
        }
    }

    private var handles: [CropHandle] {
        CropHandle.allCases.filter { $0 != .inside && (editor.cropAspect == nil || $0.isCorner) }
    }

    private func position(_ handle: CropHandle, in rect: CGRect) -> CGPoint {
        CGPoint(x: rect.minX + rect.width * handle.unit.x, y: rect.minY + rect.height * handle.unit.y)
    }

    // MARK: Mouse

    override func mouseDown(with event: NSEvent) {
        let hadText = textField != nil
        commitText()
        window?.makeFirstResponder(self)
        let p = canvasPoint(event)
        dragStart = p
        switch tool {
        case .crop:
            guard let cropRect else { return }
            let v = CGPoint(x: p.x * scale, y: p.y * scale)
            let r = viewRect(cropRect)
            let hit = handles.first { hypot(position($0, in: r).x - v.x, position($0, in: r).y - v.y) < 14 }
            if let handle = hit ?? (cropRect.contains(p) ? .inside : nil) { cropDrag = (handle, cropRect) }
        case .select:
            let slop = 6 / scale
            let hit = annotations.last { MediaRenderer.bounds($0).insetBy(dx: -slop, dy: -slop).contains(p) }
            editor.selectedID = hit?.id
            if let hit, event.clickCount == 2, hit.shape == .text {
                beginText(hit, isNew: false)
            } else if let hit {
                moving = hit
                editor.beginChange()
            }
        case .draw(.text):
            // The click that ends typing doesn't start another text.
            if !hadText {
                beginText(MediaAnnotation(shape: .text, points: [p], color: editor.color, size: editor.strokeWidth * 8), isNew: true)
            }
        case .draw(let shape):
            draft = MediaAnnotation(shape: shape, points: [p], color: editor.color, size: editor.strokeWidth)
            needsDisplay = true
        }
    }

    override func mouseDragged(with event: NSEvent) {
        let p = canvasPoint(event)
        if let (handle, start) = cropDrag {
            editor.cropRect = resized(start, handle, to: p)
        } else if let moving {
            editor.update(moving.moved(by: CGSize(width: p.x - dragStart.x, height: p.y - dragStart.y)))
        } else if var mark = draft {
            if mark.shape == .pen || mark.shape == .highlighter {
                mark.points.append(p)
            } else {
                mark.points = [dragStart, event.modifierFlags.contains(.shift) ? constrained(p, mark.shape) : p]
            }
            draft = mark
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        if moving != nil {
            moving = nil
            editor.endChange(L("Move annotation", zh: "移动标注"))
        }
        cropDrag = nil
        if let mark = draft {
            draft = nil
            needsDisplay = true
            let isStroke = mark.shape == .pen || mark.shape == .highlighter
            // A click without a drag draws a dot with the pens and nothing with the shapes.
            if isStroke || max(mark.frame.width, mark.frame.height) * scale >= 4 { editor.add(mark) }
        }
    }

    /// ⇧: squares and circles; lines at multiples of 45°.
    private func constrained(_ p: CGPoint, _ shape: MediaAnnotation.Shape) -> CGPoint {
        let dx = p.x - dragStart.x, dy = p.y - dragStart.y
        if shape == .line || shape == .arrow {
            let angle = (atan2(dy, dx) / (.pi / 4)).rounded() * .pi / 4
            let length = hypot(dx, dy)
            return CGPoint(x: dragStart.x + cos(angle) * length, y: dragStart.y + sin(angle) * length)
        }
        let side = min(abs(dx), abs(dy))
        return CGPoint(x: dragStart.x + (dx < 0 ? -side : side), y: dragStart.y + (dy < 0 ? -side : side))
    }

    private func resized(_ r: CGRect, _ handle: CropHandle, to p: CGPoint) -> CGRect {
        if handle == .inside {
            return CGRect(x: min(max(r.minX + p.x - dragStart.x, 0), canvasSize.width - r.width),
                          y: min(max(r.minY + p.y - dragStart.y, 0), canvasSize.height - r.height),
                          width: r.width, height: r.height)
        }
        let least = min(16 / scale, canvasSize.width, canvasSize.height)
        var (x0, y0, x1, y1) = (r.minX, r.minY, r.maxX, r.maxY)
        if handle.unit.x == 0 { x0 = max(min(p.x, x1 - least), 0) }
        if handle.unit.x == 1 { x1 = min(max(p.x, x0 + least), canvasSize.width) }
        if handle.unit.y == 0 { y0 = max(min(p.y, y1 - least), 0) }
        if handle.unit.y == 1 { y1 = min(max(p.y, y0 + least), canvasSize.height) }
        if let aspect = editor.cropAspect {
            // Shrink the longer side towards the fixed corner.
            let w = min(x1 - x0, (y1 - y0) * aspect), h = w / aspect
            if handle.unit.x == 0 { x0 = x1 - w } else { x1 = x0 + w }
            if handle.unit.y == 0 { y0 = y1 - h } else { y1 = y0 + h }
        }
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }

    // MARK: Keyboard

    @objc func undo(_ sender: Any?) { editor.undo() }
    @objc func redo(_ sender: Any?) { editor.redo() }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        switch item.action {
        case #selector(undo(_:)): return editor.canUndo
        case #selector(redo(_:)): return editor.canRedo
        default: return true
        }
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 51 where editor.selectedID != nil, 117 where editor.selectedID != nil: editor.deleteSelected()
        case 36 where tool == .crop, 76 where tool == .crop: editor.applyCrop()
        case 49 where editor.videoInfo != nil: editor.togglePlayback()
        case 53: cancelOperation(nil)
        default: super.keyDown(with: event)
        }
    }

    override func cancelOperation(_ sender: Any?) {
        if tool == .crop { editor.cancelCrop() } else if editor.selectedID != nil { editor.selectedID = nil } else { editor.select(.select) }
    }

    // MARK: Text

    private func beginText(_ mark: MediaAnnotation, isNew: Bool) {
        let origin = mark.points[0]
        let field = NSTextField(string: mark.text)
        field.font = .systemFont(ofSize: mark.size * scale, weight: .semibold)
        field.textColor = NSColor(cgColor: mark.color.cgColor)
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.placeholderString = L("Enter text", zh: "输入文字")
        field.delegate = self
        field.cell?.isScrollable = true
        field.cell?.wraps = false
        // The field's cell insets its text by 2 pt.
        field.frame = CGRect(x: origin.x * scale - 2, y: origin.y * scale, width: max(bounds.width - origin.x * scale, 80),
                             height: field.intrinsicContentSize.height)
        addSubview(field)
        textField = field
        textMark = (mark, isNew)
        window?.makeFirstResponder(field)
        needsDisplay = true
    }

    /// Turns the typed text into a mark. Emptying an existing text deletes it.
    func commitText() {
        guard let field = textField, let (original, isNew) = textMark else { return }
        textField = nil
        textMark = nil
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        field.delegate = nil
        field.removeFromSuperview()
        var mark = original
        mark.text = text
        if isNew {
            if !text.isEmpty { editor.add(mark) }
        } else if text.isEmpty {
            editor.selectedID = mark.id
            editor.deleteSelected()
        } else if mark != original {
            editor.update(mark)
        }
        needsDisplay = true
    }

    func controlTextDidEndEditing(_ note: Notification) { commitText() }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy selector: Selector) -> Bool {
        switch selector {
        case #selector(NSResponder.insertNewline(_:)):
            commitText()
        case #selector(NSResponder.cancelOperation(_:)):
            textField?.stringValue = textMark?.mark.text ?? ""
            commitText()
        default:
            return false
        }
        window?.makeFirstResponder(self)
        return true
    }
}
