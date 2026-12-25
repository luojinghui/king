import SwiftUI
import FileOneCore

/// 「全部 / 最近 / 置顶」 under the Space title (spec/v7/17-space-nav.md §3).
struct SpaceTabs: View {
    let workspace: Workspace
    /// Nil is 「全部」: the root folder's own gallery.
    let current: SmartView?
    @FocusState private var focused: Bool
    @State private var token = UUID()

    var body: some View {
        let lib = workspace.libraryRoot
        HStack(spacing: 2) {
            ForEach(SmartView.spaceTabs, id: \.self) { tab in
                TabButton(title: tab?.title ?? L("All", zh: "全部"), count: tab == .pinned ? lib.pinnedCount : 0,
                          isOn: tab == current) { workspace.showSpaceTab(tab) }
            }
        }
        .padding(3)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .focusable(interactions: .activate)
        .focused($focused)
        .onAppear {
            // Switching with ← → rebuilds the page; keep the keyboard on the control.
            guard lib.spaceTabsFocus != nil else { return }
            lib.spaceTabsFocus = token
            focused = true
        }
        .onChange(of: focused) { _, on in
            if on { lib.spaceTabsFocus = token } else if lib.spaceTabsFocus == token { lib.spaceTabsFocus = nil }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Space View", zh: "空间视图"))
    }

    private struct TabButton: View {
        let title: String
        let count: Int
        let isOn: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                HStack(spacing: 5) {
                    Text(title).font(.ui(size: 12.5, weight: isOn ? .semibold : .regular))
                    if count > 0 { SidebarCount(count) }
                }
                .foregroundStyle(isOn || hovering ? Color.primary : Color.secondary)
                .padding(.horizontal, 13)
                .frame(height: 26)
                .background {
                    if isOn {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(LibraryStyle.card)
                            .shadow(color: .black.opacity(0.1), radius: 1.5, y: 1)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }
    }
}
