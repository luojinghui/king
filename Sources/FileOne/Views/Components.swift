import SwiftUI
import AppKit

/// Shows a short label in a floating panel shortly after the pointer rests on a control.
/// The panel sits above every view, so it is never clipped by rows or covered by web content.
@MainActor
final class HoverTip {
    static let shared = HoverTip()
    private var panel: NSPanel?
    private var pending: Task<Void, Never>?
    private var owner: UUID?
    /// True while a menu (pull-down, context menu, popup) is tracking; tips would cover it.
    private var menuOpen = false

    private init() {
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.menuOpen = true
                self?.hide()
            }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.menuOpen = false }
        }
    }

    func schedule(_ text: String, owner id: UUID) {
        pending?.cancel()
        owner = id
        pending = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(450))
            guard !Task.isCancelled, let self, self.owner == id, !self.menuOpen,
                  NSEvent.pressedMouseButtons == 0 else { return }
            self.show(text)
        }
    }

    func hide(owner id: UUID? = nil) {
        if let id, id != owner { return }
        pending?.cancel()
        pending = nil
        owner = nil
        panel?.orderOut(nil)
    }

    private func show(_ text: String) {
        let host = NSHostingView(rootView:
            Text(text)
                .font(.ui(size: 11.5, weight: .medium))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .fixedSize()
        )
        let size = host.fittingSize
        let panel = self.panel ?? {
            let p = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.level = .popUpMenu
            p.ignoresMouseEvents = true
            p.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
            self.panel = p
            return p
        }()
        panel.contentView = host
        // Below and slightly right of the pointer; flip above when near the bottom of the screen.
        let mouse = NSEvent.mouseLocation
        var origin = NSPoint(x: mouse.x - size.width / 2, y: mouse.y - size.height - 22)
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(mouse) }) {
            let f = screen.visibleFrame
            if origin.y < f.minY { origin.y = mouse.y + 16 }
            origin.x = min(max(origin.x, f.minX + 4), f.maxX - size.width - 4)
        }
        panel.setFrame(NSRect(origin: origin, size: size), display: true)
        panel.orderFront(nil)
    }
}

private struct HoverTipModifier: ViewModifier {
    let text: String
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .onHover { inside in
                if inside { HoverTip.shared.schedule(text, owner: id) } else { HoverTip.shared.hide(owner: id) }
            }
            .simultaneousGesture(TapGesture().onEnded { HoverTip.shared.hide(owner: id) })
            .onContinuousHover { phase in
                // Any click (including right-click for context menus) dismisses the tip.
                if case .active = phase, NSEvent.pressedMouseButtons != 0 { HoverTip.shared.hide(owner: id) }
            }
            .onDisappear { HoverTip.shared.hide(owner: id) }
    }
}

extension View {
    /// Quick tooltip explaining an icon-only control.
    func hoverTip(_ text: String) -> some View { modifier(HoverTipModifier(text: text)) }
}

/// Fixed-size icon-only button with hover feedback, a tooltip and an accessibility label.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 30
    /// Glyph point size; defaults to half the button size. Lets visually small symbols be nudged up.
    var symbolSize: CGFloat? = nil
    var weight: Font.Weight = .regular
    var isOn = false
    var prominent = false
    var disabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size: symbolSize ?? size * 0.5, weight: weight))
                .foregroundStyle(foreground)
                .frame(width: size, height: size * 0.92)
                .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .hoverTip(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    private var foreground: Color {
        if disabled { return Color.secondary.opacity(0.45) }
        if prominent { return .white }
        if isOn { return .accentColor }
        return Color.primary.opacity(0.78)
    }

    private var background: Color {
        if prominent { return .accentColor.opacity(hovering ? 0.88 : 1) }
        if disabled { return .clear }
        if isOn { return .accentColor.opacity(hovering ? 0.18 : 0.12) }
        return hovering ? Color.primary.opacity(0.07) : .clear
    }
}

/// Shared "finish editing" control: an accent-filled checkmark, used in the toolbar and in full-screen reading.
struct DoneEditingButton: View {
    var size: CGFloat = 32
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: "checkmark")
                .font(.ui(size: size * 0.44, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Color.accentColor.opacity(hovering ? 0.88 : 1),
                            in: RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip("Done Editing (⌘E)")
        .accessibilityLabel("Done Editing")
        .accessibilityHint("Saves and returns to viewing")
    }
}

/// Lets the user drag the window from empty chrome; double-click zooms like a title bar.
struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 {
                let action = UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") ?? "Maximize"
                if action == "Minimize" { window?.performMiniaturize(nil) } else if action != "None" { window?.performZoom(nil) }
            } else {
                window?.performDrag(with: event)
            }
        }
    }
}

/// Shell geometry (spec 01 §1).
enum LayoutMetrics {
    static let toolbarHeight: CGFloat = 52
    static let trafficLightsWidth: CGFloat = 78
    static let inspectorWidth: CGFloat = 280
    /// Smallest content width considered readable before side columns give way.
    static let minContentWidth: CGFloat = 440
    static let dividerHitWidth: CGFloat = 6
    static let focusOutlineWidth: CGFloat = 220
    /// Page width of Markdown and PDF at 100% zoom. Zoom scales it; narrower viewports reflow into it.
    static let pageWidth: CGFloat = 1208
}

extension Color {
    private static func dynamic(light: NSColor, dark: NSColor) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light })
    }

    private static func hex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    // Default 「纸墨」 palette from the prototype; the theme service (spec 08) will supply these.
    static let toolbarBackground = dynamic(light: hex(0xf5f3ef), dark: hex(0x232325))
    static let sidebarBackground = dynamic(light: hex(0xf1eee8), dark: hex(0x1f1f21))
    static let inspectorBackground = dynamic(light: hex(0xf5f3ef), dark: hex(0x212123))
    /// Low-contrast 1 px separators between chrome areas.
    static let chromeLine = Color.primary.opacity(0.09)
    static let contentBackground = Color(nsColor: .textBackgroundColor)
    static let selectionFill = Color.accentColor.opacity(0.13)
    static let hoverFill = Color.primary.opacity(0.06)
}

/// Visual of a toolbar control (prototype `.tb`): 28 pt high, 7 pt corners, hover fill.
struct ToolbarLabel: View {
    enum Kind { case plain, primary, soft, text }

    var symbol: String?
    var title: String?
    var trailingSymbol: String?
    var kind: Kind = .plain
    var isOn = false
    var disabled = false
    var height: CGFloat = 28
    /// Fills the offered width (inspector action rows); the background follows the full width.
    var expands = false
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 5) {
            if let symbol {
                if symbol == EditPencilIcon.symbol {
                    EditPencilIcon().frame(width: 18, height: 18)
                } else if let fold = FoldChevronsIcon(symbol: symbol) {
                    fold.frame(width: 18, height: 18)
                } else {
                    // Same 18 pt box for every glyph, so a row of icons shares one center line.
                    Image(systemName: symbol).font(.ui(size: Self.opticalSize(symbol), weight: .regular))
                        .frame(width: 18, height: 18, alignment: .center)
                }
            }
            if let title { Text(title).font(.ui(size: 13, weight: kind == .primary ? .medium : .regular)) }
            if let trailingSymbol { Image(systemName: trailingSymbol).font(.ui(size: 9, weight: .semibold)) }
        }
        .foregroundStyle(foreground)
        .padding(.horizontal, title == nil ? 0 : (kind == .plain ? 6 : 10))
        .frame(minWidth: height, maxWidth: expands ? .infinity : nil, minHeight: height, maxHeight: height)
        .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .opacity(disabled ? 0.35 : 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    /// Some SF Symbols draw a smaller glyph inside the same point size (the pencil only fills
    /// the lower-left square); bump those so a row of toolbar icons reads as one size.
    static func opticalSize(_ symbol: String) -> CGFloat {
        switch symbol {
        case "square.and.pencil": return 15.5
        default: return 14
        }
    }

    private var foreground: Color {
        switch kind {
        case .primary: return .white
        case .soft, .text: return .primary
        case .plain: return isOn ? .accentColor : (hovering ? .primary : Color.primary.opacity(0.68))
        }
    }

    private var background: Color {
        switch kind {
        case .primary: return Color.accentColor.opacity(hovering ? 0.9 : 1)
        case .soft: return Color.primary.opacity(hovering ? 0.1 : 0.06)
        case .text, .plain:
            if isOn { return Color.accentColor.opacity(0.13) }
            return hovering && !disabled ? .hoverFill : .clear
        }
    }
}

/// 编辑: a sharp-tipped pencil over a baseline, drawn on a 16 pt grid with the same stroke
/// weight as the 14 pt regular SF Symbols beside it.
struct EditPencilIcon: View {
    static let symbol = "king.pencil.line"

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 16
            ctx.scaleBy(x: s, y: s)
            let style = StrokeStyle(lineWidth: 1.3, lineCap: .round, lineJoin: .miter, miterLimit: 6)
            // Pencil along the 45° diagonal: tip at (2.5, 13.5), cone 2.4 long, body 3 wide.
            var pencil = Path()
            pencil.move(to: CGPoint(x: 2.5, y: 13.5))
            pencil.addLine(to: CGPoint(x: 5.26, y: 12.86))
            pencil.addLine(to: CGPoint(x: 13.46, y: 4.66))
            pencil.addLine(to: CGPoint(x: 11.34, y: 2.54))
            pencil.addLine(to: CGPoint(x: 3.14, y: 10.74))
            pencil.closeSubpath()
            // Cone joint.
            pencil.move(to: CGPoint(x: 3.14, y: 10.74))
            pencil.addLine(to: CGPoint(x: 5.26, y: 12.86))
            ctx.stroke(pencil, with: .foreground, style: style)
            var line = Path()
            line.move(to: CGPoint(x: 8.5, y: 13.5))
            line.addLine(to: CGPoint(x: 14, y: 13.5))
            ctx.stroke(line, with: .foreground, style: style)
        }
        .accessibilityHidden(true)
    }
}

/// 全部折叠 / 全部展开 (design/v7/git): two chevrons pointing together (collapse) or apart (expand),
/// drawn like the prototype's 20-unit SVG paths `M6 4l4 4 4-4M6 16l4-4 4 4` and its mirror.
struct FoldChevronsIcon: View {
    static let collapse = "king.chevrons.collapse"
    static let expand = "king.chevrons.expand"

    let inward: Bool

    init(inward: Bool) { self.inward = inward }

    init?(symbol: String) {
        switch symbol {
        case Self.collapse: inward = true
        case Self.expand: inward = false
        default: return nil
        }
    }

    var body: some View {
        Canvas { ctx, size in
            let s = min(size.width, size.height) / 20
            ctx.scaleBy(x: s, y: s)
            var p = Path()
            if inward {
                p.move(to: CGPoint(x: 6, y: 4)); p.addLine(to: CGPoint(x: 10, y: 8)); p.addLine(to: CGPoint(x: 14, y: 4))
                p.move(to: CGPoint(x: 6, y: 16)); p.addLine(to: CGPoint(x: 10, y: 12)); p.addLine(to: CGPoint(x: 14, y: 16))
            } else {
                p.move(to: CGPoint(x: 6, y: 8)); p.addLine(to: CGPoint(x: 10, y: 4)); p.addLine(to: CGPoint(x: 14, y: 8))
                p.move(to: CGPoint(x: 6, y: 12)); p.addLine(to: CGPoint(x: 10, y: 16)); p.addLine(to: CGPoint(x: 14, y: 12))
            }
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

/// Toolbar button with a tooltip and an accessibility label.
struct ToolbarButton: View {
    var symbol: String?
    var title: String?
    let help: String
    var kind: ToolbarLabel.Kind = .plain
    var isOn = false
    var disabled = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ToolbarLabel(symbol: symbol, title: title, kind: kind, isOn: isOn, disabled: disabled)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .hoverTip(help)
        .accessibilityLabel(title ?? help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

/// Toolbar pull-down menu with a custom label.
struct ToolbarMenu<Content: View>: View {
    var symbol: String?
    var title: String?
    var trailingSymbol: String?
    let help: String
    var kind: ToolbarLabel.Kind = .plain
    @ViewBuilder var content: Content

    var body: some View {
        Menu {
            content
        } label: {
            ToolbarLabel(symbol: symbol, title: title, trailingSymbol: trailingSymbol, kind: kind)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverTip(help)
        .accessibilityLabel(title ?? help)
    }
}
