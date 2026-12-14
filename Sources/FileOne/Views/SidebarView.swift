import SwiftUI
import FileOneCore

/// Left column: King, New, Projects and Recents, with Settings and appearance pinned to the bottom.
struct SidebarView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    @State private var projectsExpanded = true
    @State private var recentsExpanded = true

    var body: some View {
        let library = workspace.library
        VStack(alignment: .leading, spacing: 0) {
            Text("King")
                .font(.system(size: 22, weight: .bold))
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 10)
                .accessibilityAddTraits(.isHeader)

            SidebarActionRow(symbol: "plus", title: "New") { workspace.showNewFile = true }
                .padding(.horizontal, 8)
                .padding(.bottom, 8)

            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 2) {
                    SectionHeader(title: "Projects", expanded: $projectsExpanded) {
                        IconButton(symbol: "plus", label: "Add Project", size: 22) { workspace.addProjectWithPanel() }
                    }
                    if projectsExpanded {
                        ForEach(library.projects) { project in
                            ProjectRow(project: project,
                                       isSelected: library.selectedProjectID == project.id
                                           && workspace.fileTree.rootURL?.path == project.ref.path,
                                       workspace: workspace)
                        }
                    }
                    SectionHeader(title: "Recents", expanded: $recentsExpanded) { EmptyView() }
                        .padding(.top, 10)
                    if recentsExpanded {
                        ForEach(library.recents) { record in
                            RecentRow(record: record, isActive: workspace.active?.url.path == record.ref.path,
                                      workspace: workspace)
                        }
                    }
                }
                .padding(.horizontal, 8)
                .padding(.bottom, 16)
            }
            .scrollIndicators(.automatic)
            .frame(maxHeight: .infinity, alignment: .top)

            SidebarFooter(settings: settings)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
}

private struct SidebarActionRow: View {
    let symbol: String
    let title: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            // Same icon column and spacing as SectionHeader so the glyphs and titles line up.
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 12, weight: .semibold)).frame(width: 14)
                Text(title).font(.system(size: 14))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 30)
            .background(hovering ? Color.primary.opacity(0.06) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip("New File (⌘N)")
        .accessibilityLabel("New File")
    }
}

/// Bottom bar: Settings icon on the left, the appearance switch on the right.
private struct SidebarFooter: View {
    @Bindable var settings: AppSettings

    var body: some View {
        VStack(spacing: 0) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
            HStack(spacing: 4) {
                SettingsButton()
                Spacer(minLength: 8)
                AppearancePicker(settings: settings)
            }
            .padding(.horizontal, 8)
            .frame(height: 46)
        }
    }
}

private struct SettingsButton: View {
    @State private var hovering = false

    var body: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 14))
                .foregroundStyle(Color.primary.opacity(0.78))
                .frame(width: 28, height: 26)
                .background(hovering ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }
}

/// System / Light / Dark as a compact segmented pill.
private struct AppearancePicker: View {
    @Bindable var settings: AppSettings

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AppearanceMode.allCases) { mode in
                Segment(mode: mode, isOn: settings.appearance == mode) { settings.appearance = mode }
            }
        }
        .padding(2)
        .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Appearance")
    }

    private struct Segment: View {
        let mode: AppearanceMode
        let isOn: Bool
        let action: () -> Void
        @State private var hovering = false

        var body: some View {
            Button(action: action) {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(isOn ? Color.primary : Color.primary.opacity(hovering ? 0.75 : 0.5))
                    .frame(width: 26, height: 22)
                    .background {
                        if isOn {
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.contentBackground)
                                .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                        }
                    }
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .hoverTip(mode.title)
            .accessibilityLabel(mode.title)
            .accessibilityAddTraits(isOn ? .isSelected : [])
        }

        private var symbol: String {
            switch mode {
            case .system: return "circle.lefthalf.filled"
            case .light: return "sun.max"
            case .dark: return "moon"
            }
        }
    }
}

private struct SectionHeader<Trailing: View>: View {
    let title: String
    @Binding var expanded: Bool
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 0 : -90))
                        .frame(width: 14)
                    Text(title).font(.system(size: 14, weight: .regular))
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(title), \(expanded ? "expanded" : "collapsed")")
            trailing
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
    }
}

private struct ProjectRow: View {
    let project: ProjectRecord
    let isSelected: Bool
    let workspace: Workspace
    @State private var hovering = false

    var body: some View {
        let missing = !project.ref.exists
        Button { workspace.selectProject(project) } label: {
            HStack(spacing: 10) {
                Image(systemName: missing ? "exclamationmark.triangle" : "folder")
                    .font(.system(size: 14))
                    .foregroundStyle(missing ? Color.orange : .secondary)
                    .frame(width: 20)
                Text(project.name)
                    .font(.system(size: 14))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(missing ? .secondary : .primary)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .frame(height: 32)
            .background(isSelected ? Color.selectionFill : (hovering ? Color.primary.opacity(0.05) : .clear),
                        in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(missing ? "Can't find \(project.ref.path)" : project.ref.path)
        .contextMenu {
            Button("Show in Finder") { NSWorkspace.shared.open(project.ref.url) }.disabled(missing)
            Button("Locate…") { workspace.relocateProject(project) }
            Divider()
            Button("Remove Project") { workspace.library.removeProject(project.id) }
        }
        .accessibilityLabel("Project \(project.name)" + (missing ? ", missing" : ""))
    }
}

private struct RecentRow: View {
    let record: RecentRecord
    let isActive: Bool
    let workspace: Workspace
    @State private var hovering = false
    @State private var menuHovering = false
    @FocusState private var focused: Bool

    var body: some View {
        let url = record.ref.url
        let missing = !record.ref.exists
        HStack(spacing: 8) {
            Image(systemName: missing ? "exclamationmark.triangle" : FileKind.forURL(url).symbolName)
                .font(.system(size: 13.5))
                .foregroundStyle(missing ? Color.orange : .secondary)
                .frame(width: 20)
            Text(url.lastPathComponent)
                .font(.system(size: 13.5))
                .foregroundStyle(missing ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            // The "more" menu keeps its slot so showing it on hover doesn't shift the name.
            Menu {
                actions(url: url, missing: missing)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 22, height: 20)
                    .background(menuHovering ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .opacity(hovering || focused ? 1 : 0)
            .onHover { menuHovering = $0 }
            .hoverTip("More")
            .accessibilityLabel("More actions for \(url.lastPathComponent)")
        }
        .padding(.horizontal, 8)
        .frame(height: 30)
        .background(isActive ? Color.selectionFill : (hovering ? Color.primary.opacity(0.05) : .clear),
                    in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { workspace.openRecent(record) }
        .onHover { hovering = $0 }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.return) { workspace.openRecent(record, keep: true); return .handled }
        .onKeyPress(.space) { workspace.openRecent(record, keep: false); return .handled }
        .hoverTip(record.ref.path)
        .contextMenu { actions(url: url, missing: missing) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(url.lastPathComponent + (missing ? ", missing" : ""))
        .accessibilityHint(record.ref.path)
        .accessibilityAction(named: "Show in Finder") { FileService.revealInFinder(url) }
        .accessibilityAction(named: "Rename") { workspace.renameTarget = url }
        .accessibilityAction(named: "Remove from Recents") { workspace.library.removeRecent(url) }
    }

    /// Row actions. Removing only drops the entry from the list; the file on disk is untouched.
    @ViewBuilder
    private func actions(url: URL, missing: Bool) -> some View {
        Button("Open") { workspace.openRecent(record, keep: true) }
        Divider()
        Button("Show in Finder") { FileService.revealInFinder(url) }.disabled(missing)
        Button("Rename…") { workspace.renameTarget = url }.disabled(missing)
        Button("Copy Path") { FileService.copyPath(url) }
        Divider()
        Button("Remove from Recents") { workspace.library.removeRecent(url) }
    }
}
