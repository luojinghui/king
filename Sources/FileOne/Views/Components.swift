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
                .font(.system(size: 11.5, weight: .medium))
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
                .font(.system(size: symbolSize ?? size * 0.5, weight: weight))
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
                .font(.system(size: size * 0.44, weight: .semibold))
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

extension Color {
    /// Slightly tinted background used by the Files panel and sidebar.
    static let panelBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.13, alpha: 1) : NSColor(red: 0.965, green: 0.968, blue: 0.976, alpha: 1)
    })
    static let sidebarBackground = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(white: 0.115, alpha: 1) : NSColor(red: 0.953, green: 0.957, blue: 0.965, alpha: 1)
    })
    static let contentBackground = Color(nsColor: .textBackgroundColor)
    static let selectionFill = Color.accentColor.opacity(0.13)
}
