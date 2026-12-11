import SwiftUI
import FileOneCore

/// Left column: FileOne, New, Projects and Recents.
struct SidebarView: View {
    @Bindable var workspace: Workspace
    @State private var projectsExpanded = true
    @State private var recentsExpanded = true

    var body: some View {
        let library = workspace.library
        VStack(alignment: .leading, spacing: 0) {
            Text("FileOne")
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
                        if library.projects.isEmpty {
                            Text("Add a folder to browse it in Files.")
                                .font(.callout).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 4)
                        }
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
                        if library.recents.isEmpty {
                            Text("Files you open appear here.")
                                .font(.callout).foregroundStyle(.secondary)
                                .padding(.horizontal, 12).padding(.vertical, 4)
                        }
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
            HStack(spacing: 10) {
                Image(systemName: symbol).font(.system(size: 14)).frame(width: 20)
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
        .help("New File (⌘N)")
        .accessibilityLabel("New File")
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
                    .foregroundStyle(missing ? Color.orange : (isSelected ? Color.accentColor : .secondary))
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
        .help(missing ? "Can't find \(project.ref.path)" : project.ref.path)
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
    @FocusState private var focused: Bool

    var body: some View {
        let url = record.ref.url
        let missing = !record.ref.exists
        let showActions = (hovering || focused) && !missing
        HStack(spacing: 8) {
            Image(systemName: missing ? "exclamationmark.triangle" : FileKind.forURL(url).symbolName)
                .font(.system(size: 14))
                .foregroundStyle(missing ? Color.orange : .secondary)
                .frame(width: 20)
            VStack(alignment: .leading, spacing: 1) {
                Text(url.lastPathComponent)
                    .font(.system(size: 13.5))
                    .foregroundStyle(missing ? .secondary : .primary)
                    .lineLimit(1)
                Text(record.ref.path)
                    .font(.system(size: 10.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 0)
            if showActions {
                HStack(spacing: 0) {
                    IconButton(symbol: "folder", label: "Show in Finder", size: 22) { FileService.revealInFinder(url) }
                    IconButton(symbol: "pencil", label: "Rename", size: 22) { workspace.renameTarget = url }
                    IconButton(symbol: "trash", label: "Move to Trash", size: 22) { workspace.moveToTrash(url) }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .background(isActive ? Color.selectionFill : (hovering ? Color.primary.opacity(0.05) : .clear),
                    in: RoundedRectangle(cornerRadius: 7))
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(focused ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture { workspace.openRecent(record) }
        .onHover { hovering = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.return) { workspace.openRecent(record); return .handled }
        .onKeyPress(.space) { workspace.openRecent(record); return .handled }
        .help(record.ref.path)
        .contextMenu {
            Button("Open") { workspace.openRecent(record) }
            Button("Show in Finder") { FileService.revealInFinder(url) }.disabled(missing)
            Button("Copy Path") { FileService.copyPath(url) }
            Button("Rename…") { workspace.renameTarget = url }.disabled(missing)
            Divider()
            Button("Move to Trash") { workspace.moveToTrash(url) }.disabled(missing)
            Button("Remove from Recents") { workspace.library.removeRecent(url) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(url.lastPathComponent), \(record.ref.path)" + (missing ? ", missing" : ""))
        .accessibilityAction(named: "Show in Finder") { FileService.revealInFinder(url) }
        .accessibilityAction(named: "Rename") { workspace.renameTarget = url }
        .accessibilityAction(named: "Move to Trash") { workspace.moveToTrash(url) }
    }
}
