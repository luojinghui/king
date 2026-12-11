import SwiftUI
import AppKit
import FileOneCore

enum TabMetrics {
    static let height: CGFloat = 24
    static let spacing: CGFloat = 3
    static let horizontalPadding: CGFloat = 6
    static let iconWidth: CGFloat = 16
    static let closeWidth: CGFloat = 16
    static let maxTitleWidth: CGFloat = 160
    static let overflowWidth: CGFloat = 26
    static let font = NSFont.systemFont(ofSize: 12.5)

    static func titleWidth(_ name: String) -> CGFloat {
        min(ceil((name as NSString).size(withAttributes: [.font: font]).width) + 1, maxTitleWidth)
    }

    static func width(for name: String) -> CGFloat {
        horizontalPadding * 2 + iconWidth + 5 + titleWidth(name) + 3 + closeWidth
    }
}

/// Compact tabs in open order with a trailing overflow menu for tabs that don't fit.
struct TabBarView: View {
    let workspace: Workspace

    var body: some View {
        GeometryReader { geo in
            let tabs = workspace.tabs
            let widths = tabs.map { Double(TabMetrics.width(for: $0.displayName)) }
            let activeIndex = tabs.firstIndex { $0.id == workspace.activeID }
            let layout = TabLayout.visibleTabs(widths: widths, activeIndex: activeIndex, available: Double(geo.size.width),
                                               spacing: Double(TabMetrics.spacing),
                                               overflowButtonWidth: Double(TabMetrics.overflowWidth))
            HStack(spacing: TabMetrics.spacing) {
                ForEach(layout.visible, id: \.self) { i in
                    TabItem(session: tabs[i], isActive: tabs[i].id == workspace.activeID,
                            select: {
                                // Double-clicking a preview tab keeps it open.
                                if (NSApp.currentEvent?.clickCount ?? 1) >= 2 { workspace.keepOpen(tabs[i]) }
                                workspace.activate(tabs[i])
                            },
                            close: { workspace.close(tabs[i]) })
                }
                if !layout.hidden.isEmpty {
                    OverflowMenu(sessions: layout.hidden.map { tabs[$0] }, workspace: workspace)
                }
                Spacer(minLength: 0)
            }
            .frame(height: geo.size.height)
        }
        .frame(height: TabMetrics.height)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Open files")
    }
}

private struct TabItem: View {
    let session: DocumentSession
    let isActive: Bool
    let select: () -> Void
    let close: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    private var fillColor: Color {
        if isActive { return Color.selectionFill }
        return Color.primary.opacity(hovering ? 0.06 : 0.025)
    }

    private var borderColor: Color {
        if focused { return Color.accentColor.opacity(0.7) }
        return isActive ? .clear : Color.primary.opacity(0.08)
    }

    private var borderWidth: CGFloat { focused ? 1.5 : 0.5 }

    var body: some View {
        let showClose = hovering || focused || isActive
        HStack(spacing: 0) {
            Image(systemName: session.kind.symbolName)
                .font(.system(size: 11.5))
                .frame(width: TabMetrics.iconWidth)
                .foregroundStyle(isActive ? Color.accentColor : .secondary)
            Text(session.displayName)
                .font(Font(TabMetrics.font))
                .italic(session.isPreview)
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: TabMetrics.titleWidth(session.displayName), alignment: .leading)
                .padding(.leading, 5)
                .foregroundStyle(isActive ? Color.accentColor : .primary)
            ZStack {
                if session.isDirty && !hovering && !focused {
                    Circle().fill(Color.primary.opacity(0.55)).frame(width: 6, height: 6)
                        .accessibilityLabel("Unsaved changes")
                } else if showClose {
                    Button(action: close) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8.5, weight: .bold))
                            .frame(width: TabMetrics.closeWidth, height: TabMetrics.closeWidth)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(isActive ? Color.accentColor : .secondary)
                    .hoverTip("Close \(session.displayName)")
                    .accessibilityLabel("Close \(session.displayName)")
                }
            }
            .frame(width: TabMetrics.closeWidth)
            .padding(.leading, 3)
        }
        .padding(.horizontal, TabMetrics.horizontalPadding)
        .frame(height: TabMetrics.height)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(fillColor))
        .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(borderColor, lineWidth: borderWidth))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.space) { select(); return .handled }
        .onKeyPress(.return) { select(); return .handled }
        .hoverTip(session.isPreview ? "Preview · double-click to keep open\n\(session.url.path)" : session.url.path)
        .contextMenu {
            if session.isPreview {
                Button("Keep Open") { Workspace.shared.keepOpen(session) }
            }
            Button("Close Tab", action: close)
            Button("Close Other Tabs") { Workspace.shared.closeOthers(keeping: session) }
                .disabled(Workspace.shared.tabs.count < 2)
            Divider()
            Button("Copy Path") { FileService.copyPath(session.url) }
            Button("Show in Finder") { FileService.revealInFinder(session.url) }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(session.displayName + (session.isPreview ? ", preview" : "") + (session.isDirty ? ", edited" : ""))
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction(named: "Close") { close() }
    }
}

private struct OverflowMenu: View {
    let sessions: [DocumentSession]
    let workspace: Workspace

    var body: some View {
        Menu {
            ForEach(sessions) { s in
                Button {
                    workspace.activate(s)
                } label: {
                    Label(s.displayName + (s.isDirty ? " •" : ""), systemImage: s.kind.symbolName)
                }
            }
        } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 11, weight: .semibold))
                .frame(width: TabMetrics.overflowWidth, height: TabMetrics.height)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 6))
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverTip("\(sessions.count) more open files")
        .accessibilityLabel("\(sessions.count) more open files")
    }
}
