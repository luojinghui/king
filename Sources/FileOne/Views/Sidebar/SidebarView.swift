import SwiftUI
import FileOneCore

/// Left column (spec 01 §3): King header with search, 新对话, 空间 / 最近 / 置顶, the folder-only library tree, projects,
/// and an icon-only footer (trash, appearance, settings).
struct SidebarView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    let library: any LibraryProviding
    @AppStorage("sidebar.collapsed.space") private var spaceCollapsed = false
    @AppStorage("sidebar.collapsed.projects") private var projectsCollapsed = false
    @AppStorage("sidebar.collapsed.browse") private var browseCollapsed = false
    @AppStorage("sidebar.collapsed.agents") private var agentsCollapsed = false
    private var ai: AIAssistant { AIAssistant.shared }
    @State private var mascot = MascotModel()

    private var hasSpaceFolders: Bool {
        let _ = library.version
        return !library.subfolders(of: library.rootURL).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 1) {
                    BrandHeader(model: mascot, enabled: settings.brandMascot) { workspace.showQuickOpen = true }
                        .padding(.bottom, 6)
                    newChatRow
                    homeRow
                    smartRow(.recent)
                    smartRow(.pinned, count: library.pinnedCount)
                    SidebarSection(title: L("Space", zh: "空间"), collapsed: hasSpaceFolders ? $spaceCollapsed : nil) {
                        SidebarRowMenu(symbol: "plus", help: L("New in Space", zh: "在空间中新建"), tint: SidebarSection<EmptyView>.tint) {
                            NewItemMenuItems(workspace: workspace, folder: library.rootURL)
                        }
                    }
                    if !(spaceCollapsed && hasSpaceFolders) {
                        LibraryTree(workspace: workspace, library: library)
                    }
                    SidebarSection(title: L("Project", zh: "项目"), collapsed: workspace.projects.projects.isEmpty ? nil : $projectsCollapsed) {
                        SidebarRowButton(symbol: "plus", help: L("Add Project", zh: "添加项目"), tint: SidebarSection<EmptyView>.tint) {
                            workspace.addProjectWithPanel()
                        }
                    }
                    if !projectsCollapsed {
                        ForEach(workspace.projects.projects) { project in
                            ProjectSidebarRow(workspace: workspace, project: project)
                                .modifier(SidebarReorderable(kind: .project, id: project.id,
                                                             ids: workspace.projects.projects.map(\.id),
                                                             place: workspace.projects.place))
                        }
                    }
                    agentsSection
                    SidebarSection(title: L("Browse", zh: "浏览"), collapsed: workspace.browser.pages.isEmpty ? nil : $browseCollapsed) {
                        SidebarRowButton(symbol: "plus", help: L("New Browse Page ⌘T", zh: "新建浏览页 ⌘T"), tint: SidebarSection<EmptyView>.tint) {
                            workspace.newBrowsePage()
                        }
                    }
                    if !browseCollapsed {
                        ForEach(workspace.browser.pages) { page in
                            BrowseSidebarRow(workspace: workspace, page: page)
                                .modifier(SidebarReorderable(kind: .page, id: page.id,
                                                             ids: workspace.browser.pages.map(\.id),
                                                             place: workspace.browser.place))
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.top, 10)
                .padding(.bottom, 12)
            }
            .scrollIndicators(.automatic)
            SidebarFooter(workspace: workspace, settings: settings, trashCount: library.trashCount)
        }
        .coordinateSpace(.named(BrandHeader.space))
        .onContinuousHover(coordinateSpace: .named(BrandHeader.space)) { phase in
            switch phase {
            case .active(let p): mascot.mouse = p
            case .ended: mascot.mouse = nil
            }
        }
    }

    /// Agents (spec/v7/14-agents.md §6): running and unread first, then the most recent; at most 5 and 「全部」.
    @ViewBuilder private var agentsSection: some View {
        let all = ai.summaries
        SidebarSection(title: "Agents", collapsed: all.isEmpty ? nil : $agentsCollapsed) {
            SidebarRowButton(symbol: "plus", help: L("New Chat ⇧⌘J", zh: "新对话 ⇧⌘J"), tint: SidebarSection<EmptyView>.tint) {
                workspace.go(.agent(nil))
            }
        }
        if !agentsCollapsed && !all.isEmpty {
            let urgent = all.filter { $0.status == .running || $0.unread }
            let rest = all.filter { !($0.status == .running || $0.unread) }
            ForEach(Array((urgent + rest).prefix(5))) { s in
                AgentSidebarRow(workspace: workspace, summary: s)
            }
            let isOn: Bool = { if case .agents = workspace.location { return true }; return false }()
            SidebarRow(isSelected: isOn) {
                workspace.go(.agents)
            } content: { _ in
                Image(systemName: "tray.full")
                    .font(.ui(size: 12))
                    .foregroundStyle(isOn ? Color.accentColor : .secondary)
                    .frame(width: 18)
                Text(L("All", zh: "全部")).font(.ui(size: 13.5)).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                SidebarCount(all.count)
            }
        }
    }

    /// 「新对话」 entry (same as the Agents section's +).
    private var newChatRow: some View {
        let isOn: Bool = { if case .agent(nil) = workspace.location { return true }; return false }()
        return SidebarRow(isSelected: isOn) {
            workspace.go(.agent(nil))
        } content: { _ in
            // square.and.pencil 的方框偏左下（笔尖伸向右上），视觉上比文字低；上移并稍右移让方框与文字居中对齐。
            Image(systemName: "square.and.pencil")
                .font(.ui(size: 12.5))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .offset(x: 0.5, y: -1)
                .frame(width: 18)
            Text(L("New Chat", zh: "新对话")).font(.ui(size: 13.5))
            Spacer(minLength: 0)
        }
        .hoverTip(L("New Chat ⇧⌘J", zh: "新对话 ⇧⌘J"))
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
            Text(L("Space", zh: "空间")).font(.ui(size: 13.5))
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
    /// Title, chevron and ＋ share one colour, a step darker than the old tertiary label.
    static var tint: Color { Color.primary.opacity(0.42) }

    let title: String
    /// Nil when the section has nothing to fold (no chevron, title not clickable).
    let collapsed: Binding<Bool>?
    @ViewBuilder var trailing: Trailing
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 4) {
            titleLabel
            Spacer(minLength: 0)
            trailing
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(height: 28)
        .padding(.top, 14)
    }

    /// Title with its chevron right beside it; both toggle the section.
    @ViewBuilder private var titleLabel: some View {
        let label = HStack(spacing: 3) {
            Text(title)
                .font(.ui(size: 11, weight: .semibold))
                .tracking(0.3)
            if let collapsed {
                Image(systemName: "chevron.right")
                    .font(.ui(size: 9, weight: .bold))
                    .rotationEffect(.degrees(collapsed.wrappedValue ? 0 : 90))
            }
        }
        .foregroundStyle(hovering && collapsed != nil ? Color.primary.opacity(0.7) : Self.tint)
        .frame(height: 22)
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isHeader)
        if let collapsed {
            label
                .onTapGesture {
                    withAnimation(.easeOut(duration: 0.15)) { collapsed.wrappedValue.toggle() }
                }
                .onHover { hovering = $0 }
                .hoverTip(collapsed.wrappedValue ? L("Expand", zh: "展开") : L("Collapse", zh: "收起"))
                .accessibilityAddTraits(.isButton)
                .accessibilityHint(collapsed.wrappedValue ? L("Expand", zh: "展开") : L("Collapse", zh: "收起"))
        } else {
            label
        }
    }
}

/// Small 20 pt icon button used inside rows and section titles.
struct SidebarRowButton: View {
    let symbol: String
    let help: String
    /// Resting colour (default `.secondary`); hover always goes to `.primary`.
    var tint: Color? = nil
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? Color.primary : (tint ?? Color.secondary))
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
    var tint: Color? = nil
    @ViewBuilder var content: Content
    @State private var hovering = false

    var body: some View {
        Menu { content } label: {
            Image(systemName: symbol)
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(hovering ? Color.primary : (tint ?? Color.secondary))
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

/// Icon-only footer: trash (count badge), appearance switch, settings.
private struct SidebarFooter: View {
    let workspace: Workspace
    @Bindable var settings: AppSettings
    let trashCount: Int
    private let updater = AppUpdater.shared

    var body: some View {
        let inTrash: Bool = { if case .smart(.trash) = workspace.location { return true }; return false }()
        let dark = settings.isEffectivelyDark
        HStack(spacing: 2) {
            ToolbarButton(symbol: "trash", help: L("Trash", zh: "回收站"), isOn: inTrash) { workspace.go(.smart(.trash)) }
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
            if updater.phase != .idle {
                UpdateBadge()
                    .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
            ToolbarButton(symbol: dark ? "sun.max" : "moon", help: dark ? L("Switch to Light", zh: "切换到浅色") : L("Switch to Dark", zh: "切换到深色")) {
                settings.toggleLightDark()
            }
            SettingsLink {
                ToolbarLabel(symbol: "gearshape")
            }
            .buttonStyle(.plain)
            .hoverTip(L("Settings ⌘,", zh: "设置 ⌘,"))
            .accessibilityLabel(L("Settings", zh: "设置"))
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
        .animation(.easeOut(duration: 0.2), value: updater.phase == .idle)
        .onAppear { updater.badgeHosts += 1 }
        .onDisappear { updater.badgeHosts -= 1 }
    }
}
