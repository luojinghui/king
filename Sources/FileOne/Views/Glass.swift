import SwiftUI
import AppKit

/// Blurs whatever is behind the window (desktop, other windows). SwiftUI glass only samples content
/// inside its own window, so the window chrome needs the AppKit view.
private struct BehindWindowBlur: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = PassthroughEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .followsWindowActiveState
        return v
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}

    private final class PassthroughEffectView: NSVisualEffectView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Bottom layer of a window: solid, or desktop blur that the tinted chrome areas let through.
struct WindowBackdrop: View {
    let solid: Color

    var body: some View {
        Group {
            if ThemeService.shared.isGlass { BehindWindowBlur() } else { solid }
        }
        .ignoresSafeArea()
    }
}

extension Color {
    /// Fill of a chrome area (sidebar, inspector, toolbar) above `WindowBackdrop`. In glass mode enough of
    /// the theme color remains to keep text readable over busy wallpapers.
    @MainActor func chromeSurface() -> Color {
        ThemeService.shared.isGlass ? opacity(0.6) : self
    }
}

extension View {
    /// Background, border and shadow of a panel floating over content: Liquid Glass or regular material.
    func floatingSurface<S: InsettableShape>(_ shape: S, stroke: Double = 0.12, lineWidth: CGFloat = 0.5,
                                             shadow: Double, radius: CGFloat, y: CGFloat) -> some View {
        modifier(FloatingSurface(shape: shape, stroke: stroke, lineWidth: lineWidth,
                                 shadow: shadow, radius: radius, y: y))
    }
}

private struct FloatingSurface<S: InsettableShape>: ViewModifier {
    let shape: S
    let stroke: Double
    let lineWidth: CGFloat
    let shadow: Double
    let radius: CGFloat
    let y: CGFloat

    func body(content: Content) -> some View {
        let theme = ThemeService.shared
        if theme.isGlass {
            // Glass draws its own edge and shadow; the tint keeps text legible over documents.
            content.glassEffect(.regular.tint(theme.colors.win.opacity(0.55)), in: shape)
        } else {
            content
                .background(.regularMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(stroke), lineWidth: lineWidth))
                .shadow(color: .black.opacity(shadow), radius: radius, y: y)
        }
    }
}
