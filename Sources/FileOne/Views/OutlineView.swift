import SwiftUI
import FileOneCore

/// Markdown headings (H1–H3 indented); clicking scrolls to the heading. Used by the inspector's
/// 「大纲」 page and the focus-mode outline panel.
struct OutlineList: View {
    @Bindable var session: DocumentSession

    var body: some View {
        let minLevel = session.outline.map(\.level).min() ?? 1
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(session.outline) { item in
                        OutlineRow(title: item.title, level: item.level, indent: CGFloat(item.level - minLevel) * 12,
                                   isTopLevel: item.level == minLevel,
                                   isActive: item.anchor == session.activeAnchor) {
                            jump(to: item)
                        }
                        .id(item.anchor)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: session.activeAnchor) { _, anchor in
                if let anchor { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(anchor, anchor: .center) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Outline", zh: "大纲"))
    }

    private func jump(to item: OutlineItem) {
        session.activeAnchor = item.anchor
        if session.isEditing {
            session.editorJumpLine = item.line
        } else {
            session.pendingLocation = .anchor(item.anchor)
        }
    }
}

/// One outline line (documents and browser pages).
struct OutlineRow: View {
    let title: String
    let level: Int
    let indent: CGFloat
    let isTopLevel: Bool
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Text(title)
                    .font(.ui(size: 13, weight: isTopLevel || isActive ? .medium : .regular))
                    .foregroundStyle(isActive ? Color.accentColor : (hovering ? .primary : Color.primary.opacity(0.75)))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, indent)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(isActive ? Color.selectionFill : (hovering ? Color.hoverFill : .clear),
                        in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(title), heading level \(level)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
