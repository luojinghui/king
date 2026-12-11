import SwiftUI
import FileOneCore

/// "On This Page" outline for Markdown documents.
struct OutlineColumn: View {
    @Bindable var session: DocumentSession
    let onCollapse: () -> Void

    var body: some View {
        let minLevel = session.outline.map(\.level).min() ?? 1
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("ON THIS PAGE")
                    .font(.system(size: 11, weight: .semibold))
                    .tracking(0.4)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
                IconButton(symbol: "list.bullet", label: "Hide Outline", size: 24, action: onCollapse)
            }
            .padding(.bottom, 10)
            ScrollViewReader { proxy in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(session.outline) { item in
                            OutlineRow(item: item, indent: CGFloat(item.level - minLevel) * 12,
                                       isTopLevel: item.level == minLevel,
                                       isActive: item.anchor == session.activeAnchor) {
                                jump(to: item)
                            }
                            .id(item.anchor)
                        }
                    }
                    .padding(.bottom, 24)
                }
                .scrollIndicators(.never)
                .onChange(of: session.activeAnchor) { _, anchor in
                    if let anchor { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(anchor, anchor: .center) } }
                }
            }
        }
        .padding(.top, 16)
        .padding(.trailing, 14)
        .padding(.leading, 6)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("On This Page")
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

private struct OutlineRow: View {
    let item: OutlineItem
    let indent: CGFloat
    let isTopLevel: Bool
    let isActive: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                RoundedRectangle(cornerRadius: 1)
                    .fill(isActive ? Color.accentColor : .clear)
                    .frame(width: 2.5, height: 18)
                    .padding(.trailing, 9)
                Text(item.title)
                    .font(.system(size: 13, weight: isTopLevel ? .medium : .regular))
                    .foregroundStyle(isActive ? Color.accentColor : (hovering ? .primary : Color.primary.opacity(0.82)))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .padding(.leading, indent)
                Spacer(minLength: 0)
            }
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("\(item.title), heading level \(item.level)")
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }
}
