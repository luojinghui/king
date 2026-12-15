import SwiftUI

/// Window focus mode chrome (spec 01 §5): a translucent button group at the top right
/// (0.5 opacity, 1 on hover) and the optional floating outline below it.
struct FocusModeOverlay: View {
    let workspace: Workspace
    @Bindable var session: DocumentSession
    @State private var hovering = false
    private var ai: AIAssistant { AIAssistant.shared }

    static let buttonSize: CGFloat = 30

    static func showsOutlineButton(_ s: DocumentSession) -> Bool { s.hasOutline }
    static func showsEditButton(_ s: DocumentSession) -> Bool { s.canEdit && !s.isLive }

    static let groupSpacing: CGFloat = 8

    /// Total width of the button groups, so the find bar can sit to their left.
    static func groupWidth(for s: DocumentSession) -> CGFloat {
        let mainCount = 2 + (showsOutlineButton(s) ? 1 : 0)
        var width = pillWidth(count: mainCount)
        if showsEditButton(s) { width += pillWidth(count: 1) + groupSpacing }
        return width
    }

    private static func pillWidth(count: Int) -> CGFloat {
        CGFloat(count) * buttonSize + CGFloat(count - 1) * 2 + 8
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            buttons
            if session.hasOutline && workspace.focusOutlineVisible {
                outlinePanel
            }
        }
        .padding(.top, 14)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }

    private var buttons: some View {
        HStack(spacing: Self.groupSpacing) {
            if Self.showsEditButton(session) {
                pill {
                    if session.isManualEditing {
                        ToolbarButton(symbol: "checkmark", help: "完成 ⌘↩", kind: .primary) { workspace.completeEditing(session) }
                    } else {
                        ToolbarButton(symbol: EditPencilIcon.symbol, help: "编辑 ⌘E") { workspace.beginEditing(session) }
                    }
                }
            }
            pill {
                // Plain icon rather than the toolbar's gradient capsule, to stay quiet in full screen.
                ToolbarButton(symbol: "sparkle", help: ai.isOpen ? "收起 AI ⌘J" : "AI 助手 ⌘J", isOn: ai.isOpen) {
                    ai.toggle()
                }
                if Self.showsOutlineButton(session) {
                    ToolbarButton(symbol: "list.bullet.indent", help: "大纲", isOn: workspace.focusOutlineVisible) {
                        workspace.focusOutlineVisible.toggle()
                    }
                }
                ToolbarButton(symbol: "arrow.down.right.and.arrow.up.left",
                              help: workspace.isNativeFullScreen ? "退出全屏 esc" : "退出聚焦 esc") {
                    workspace.exitFocusMode()
                }
            }
        }
        .opacity(hovering ? 1 : 0.5)
        .animation(.easeOut(duration: 0.2), value: hovering)
        .onHover { hovering = $0 }
    }

    private func pill<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 2, content: content)
            .padding(4)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.1), radius: 12, y: 6)
    }

    private var outlinePanel: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("大纲")
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 8)
            OutlineList(session: session)
        }
        .padding(.vertical, 10)
        .padding(.horizontal, 8)
        .frame(width: LayoutMetrics.focusOutlineWidth)
        .frame(maxHeight: 460)
        .fixedSize(horizontal: false, vertical: true)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.08), radius: 12, y: 6)
    }
}
