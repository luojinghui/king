import SwiftUI
import AppKit

/// Fixed-size icon-only button with hover feedback and an accessibility label.
struct IconButton: View {
    let symbol: String
    let label: String
    var size: CGFloat = 30
    var isOn = false
    var prominent = false
    var disabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.5, weight: .regular))
                .foregroundStyle(foreground)
                .frame(width: size, height: size * 0.92)
                .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .help(label)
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
