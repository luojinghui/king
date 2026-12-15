import SwiftUI

/// Left column (spec 01 §3): quick open, 最近 / 置顶, the folder-only library tree, projects,
/// and an icon-only footer (trash, appearance, settings).
struct SidebarView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    let library: any LibraryProviding

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 1) {
                    QuickOpenButton { workspace.showQuickOpen = true }
                        .padding(.bottom, 8)
                    homeRow
                    smartRow(.recent)
                    smartRow(.pinned, count: library.pinnedCount)
                    SidebarSection(title: "空间", help: "新建", action: { workspace.go(.folder(library.rootURL)) }) {
                        SidebarRowMenu(symbol: "plus", help: "在空间中新建") {
                            NewItemMenuItems(workspace: workspace, folder: library.rootURL)
                        }
                    }
                    LibraryTree(workspace: workspace, library: library)
                    SidebarSection(title: "项目", help: "添加项目", action: nil) {
                        SidebarRowButton(symbol: "plus", help: "添加项目") { workspace.addProjectWithPanel() }
                    }
                    ForEach(workspace.projects.projects) { project in
                        ProjectSidebarRow(workspace: workspace, project: project)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
            SidebarFooter(workspace: workspace, settings: settings, trashCount: library.trashCount)
        }
    }

    /// Entry to the library root gallery (空间). Also the drop target for the root folder.
    private var homeRow: some View {
        let root = library.rootURL
        let isOn: Bool = {
            if case .folder(let url) = workspace.location { return url.path == root.path }
            return false
        }()
        return SidebarRow(isSelected: isOn) {
            workspace.go(.folder(root))
        } content: { _ in
            Image(systemName: "square.grid.2x2")
                .font(.ui(size: 13))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 18)
            Text("空间").font(.ui(size: 13.5))
            Spacer(minLength: 0)
            SidebarCount(library.children(of: root).count)
        }
        .contextMenu { NewItemMenuItems(workspace: workspace, folder: root) }
        .modifier(SidebarDropTarget(workspace: workspace, folder: root))
    }

    private func smartRow(_ view: SmartView, count: Int = 0) -> some View {
        let isOn: Bool = { if case .smart(view) = workspace.location { return true }; return false }()
        return SidebarRow(isSelected: isOn) {
            workspace.go(.smart(view))
        } content: { hovering in
            Image(systemName: view.symbolName)
                .font(.ui(size: 13))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 18)
            Text(view.title).font(.ui(size: 13.5))
            Spacer(minLength: 0)
            if count > 0 { SidebarCount(count) }
        }
    }
}

/// 28 pt sidebar row with hover and selection fills. The content closure gets the hover state.
struct SidebarRow<Content: View>: View {
    var isSelected = false
    var leadingPadding: CGFloat = 8
    let action: () -> Void
    @ViewBuilder let content: (Bool) -> Content
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 7) { content(hovering) }
            .padding(.leading, leadingPadding)
            .padding(.trailing, 8)
            .frame(height: 28)
            .background(isSelected ? Color.selectionFill : (hovering ? Color.hoverFill : .clear),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture(perform: action)
            .onHover { hovering = $0 }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction(.default, action)
    }
}

struct SidebarCount: View {
    let value: Int
    init(_ value: Int) { self.value = value }

    var body: some View {
        Text("\(value)").font(.ui(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
    }
}

/// Section title (文库 / 项目). The title is clickable when it has an action.
private struct SidebarSection<Trailing: View>: View {
    let title: String
    let help: String
    let action: (() -> Void)?
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            Text(title)
                .font(.ui(size: 11, weight: .semibold))
                .tracking(0.3)
                .foregroundStyle(hovering && action != nil ? .secondary : .tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { action?() }
                .accessibilityAddTraits(.isHeader)
            trailing
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 28)
        .padding(.top, 14)
        .onHover { hovering = $0 }
    }
}

/// Small 20 pt icon button used inside rows and section titles.
struct SidebarRowButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 20, height: 20)
                .background(hovering ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}

/// Same look as `SidebarRowButton`, opening a menu.
struct SidebarRowMenu<Content: View>: View {
    let symbol: String
    let help: String
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Menu { content } label: {
            Image(systemName: symbol)
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? .primary : .secondary)
                .frame(width: 20, height: 20)
                .background(hovering ? Color.primary.opacity(0.1) : .clear, in: RoundedRectangle(cornerRadius: 5))
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}

private struct QuickOpenButton: View {
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.ui(size: 12))
                Text("快速打开").font(.ui(size: 13))
                Spacer(minLength: 0)
                Text("⌘K")
                    .font(.ui(size: 10.5))
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
            }
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(Color.primary.opacity(hovering ? 0.09 : 0.055), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .padding(.horizontal, 2)
        .accessibilityLabel("快速打开")
        .accessibilityHint("⌘K")
    }
}

/// Icon-only footer: trash (count badge), appearance switch, settings.
private struct SidebarFooter: View {
    let workspace: Workspace
    @Bindable var settings: AppSettings
    let trashCount: Int

    var body: some View {
        let inTrash: Bool = { if case .smart(.trash) = workspace.location { return true }; return false }()
        let dark = settings.isEffectivelyDark
        HStack(spacing: 2) {
            ToolbarButton(symbol: "trash", help: "回收站", isOn: inTrash) { workspace.go(.smart(.trash)) }
                .overlay(alignment: .topTrailing) {
                    if trashCount > 0 {
                        Text("\(trashCount)")
                            .font(.ui(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color.contentBackground)
                            .padding(.horizontal, 4)
                            .frame(minWidth: 15, minHeight: 15)
                            .background(Color.secondary, in: Capsule())
                            .offset(x: 4, y: -3)
                            .allowsHitTesting(false)
                    }
                }
            Spacer(minLength: 8)
            ToolbarButton(symbol: dark ? "sun.max" : "moon", help: dark ? "切换到浅色" : "切换到深色") {
                settings.toggleLightDark()
            }
            SettingsLink {
                ToolbarLabel(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .hoverTip("设置 ⌘,")
            .accessibilityLabel("设置")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
    }
}
