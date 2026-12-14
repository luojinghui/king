import SwiftUI
import FileOneCore

/// Right column: pinned title, collapse-all and filter, with an independently scrolling tree.
struct FilesPanel: View {
    @Bindable var workspace: Workspace
    @Bindable var tree: FileTreeModel
    /// The panel stays mounted while hidden (so showing it is instant and keeps its scroll position).
    var isVisible = true
    /// Set when a file is revealed; cleared once its row has been scrolled into view.
    @State private var pendingScroll = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Files")
                    .font(.system(size: 20, weight: .bold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                HStack(spacing: 2) {
                    IconButton(symbol: "scope", label: "Reveal Current File", size: 24,
                               disabled: workspace.active == nil) {
                        if let url = workspace.active?.url {
                            tree.filter = ""
                            workspace.reveal(url)
                        }
                    }
                    IconButton(symbol: "folder.badge.minus", label: "Collapse All Folders", size: 24,
                               disabled: tree.root == nil) { tree.collapseAll() }
                }
            }
            .frame(height: 40)
            .padding(.horizontal, 14)

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).font(.system(size: 12))
                TextField("Filter files", text: $tree.filter)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13))
                    .accessibilityLabel("Filter files")
                if tree.isFiltering {
                    ProgressView().controlSize(.mini)
                } else if !tree.filter.isEmpty {
                    Button { tree.filter = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(.secondary)
                        .accessibilityLabel("Clear filter")
                }
            }
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Color.contentBackground.opacity(0.7), in: Capsule())
            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
            .padding(.horizontal, 12)
            .padding(.bottom, 8)

            Group {
                if tree.root == nil {
                    Text("Open a file or select a project to browse its folder.")
                        .font(.callout).foregroundStyle(.secondary)
                        .padding(16)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                } else if !tree.filter.trimmingCharacters(in: .whitespaces).isEmpty {
                    filterResults
                } else {
                    treeList
                }
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.panelBackground)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Files")
    }

    private var treeList: some View {
        ScrollViewReader { proxy in
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 1) {
                ForEach(tree.rows) { row in
                    let url = row.node.url, path = row.id, isDirectory = row.node.isDirectory
                    TreeRowView(url: row.node.url, name: row.node.name, isDirectory: row.node.isDirectory,
                                depth: row.depth, isExpanded: row.node.isExpanded, isLoading: row.node.showsSpinner,
                                isSelected: tree.selectedURL?.path == row.node.url.path) {
                        if isDirectory { tree.toggle(path: path) } else { workspace.openFromList(url) }
                    } rename: {
                        workspace.renameTarget = url
                    } trash: {
                        workspace.moveToTrash(url)
                    } addProject: {
                        workspace.addProject(url)
                    }
                    .equatable()
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
        }
        .onChange(of: tree.revealCount) { _, _ in
            pendingScroll = true
            scrollToSelection(proxy)
        }
        .onChange(of: tree.selectedURL) { _, _ in
            pendingScroll = true
            scrollToSelection(proxy)
        }
        .onChange(of: tree.rows.count) { _, _ in if pendingScroll { scrollToSelection(proxy) } }
        .onAppear { pendingScroll = true; scrollToSelection(proxy, animated: false) }
        }
    }

    /// Keeps the selected file visible once the folders leading to it have opened.
    private func scrollToSelection(_ proxy: ScrollViewProxy, animated: Bool = true) {
        // Also runs while hidden: the panel keeps its real width then, so it is already in place when shown.
        guard let path = tree.selectedURL?.path, tree.rows.contains(where: { $0.id == path }) else { return }
        pendingScroll = false
        DispatchQueue.main.async {
            if animated && isVisible {
                withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(path, anchor: .center) }
            } else {
                proxy.scrollTo(path, anchor: .center)
            }
        }
    }

    private var filterResults: some View {
        ScrollView(.vertical) {
            LazyVStack(alignment: .leading, spacing: 1) {
                if tree.filterRows.isEmpty && !tree.isFiltering {
                    Text("No matching files").font(.callout).foregroundStyle(.secondary).padding(12)
                }
                ForEach(tree.filterRows) { row in
                    TreeRowView(url: row.url, name: row.url.lastPathComponent, isDirectory: row.isDirectory,
                                depth: row.depth, isExpanded: true, isLoading: false,
                                isSelected: tree.selectedURL?.path == row.url.path,
                                highlight: tree.filter) {
                        if row.isDirectory {
                            tree.filter = ""
                            tree.setRoot(row.url)
                        } else {
                            workspace.openFromList(row.url)
                        }
                    } rename: {
                        workspace.renameTarget = row.url
                    } trash: {
                        workspace.moveToTrash(row.url)
                    } addProject: {
                        tree.filter = ""
                        workspace.addProject(row.url)
                    }
                    .equatable()
                }
                if tree.filterTruncated {
                    Text("Showing the first matches only.").font(.caption).foregroundStyle(.secondary).padding(12)
                }
            }
            .padding(.horizontal, 8)
            .padding(.bottom, 16)
        }
    }
}

/// Equatable on its displayed data (the actions only capture the row's URL or node), so toggling a
/// folder re-renders the rows that changed instead of every visible row.
private struct TreeRowView: View, Equatable {
    let url: URL
    let name: String
    let isDirectory: Bool
    let depth: Int
    let isExpanded: Bool
    let isLoading: Bool
    let isSelected: Bool
    var highlight: String = ""
    let activate: () -> Void
    let rename: () -> Void
    let trash: () -> Void
    let addProject: () -> Void
    @State private var hovering = false
    @FocusState private var focused: Bool

    nonisolated static func == (a: Self, b: Self) -> Bool {
        a.url == b.url && a.name == b.name && a.isDirectory == b.isDirectory && a.depth == b.depth
            && a.isExpanded == b.isExpanded && a.isLoading == b.isLoading && a.isSelected == b.isSelected
            && a.highlight == b.highlight
    }

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if isDirectory {
                    Image(systemName: "chevron.down")
                        .font(.system(size: 9.5, weight: .semibold))
                        .rotationEffect(.degrees(isExpanded ? 0 : -90))
                        .foregroundStyle(.secondary)
                } else {
                    Color.clear
                }
            }
            .frame(width: 12)
            Image(systemName: isDirectory ? "folder" : FileKind.forURL(url).symbolName)
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 18)
            Text(name)
                .font(.system(size: 13.5))
                .lineLimit(1)
                .truncationMode(.middle)
            if isLoading { ProgressView().controlSize(.mini) }
            Spacer(minLength: 0)
        }
        .padding(.leading, CGFloat(max(depth, 0)) * 14 + 4)
        .padding(.trailing, 6)
        .frame(height: 28)
        .background(isSelected ? Color.selectionFill : (hovering ? Color.primary.opacity(0.05) : .clear),
                    in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(focused ? Color.accentColor.opacity(0.7) : .clear, lineWidth: 1.5))
        .contentShape(Rectangle())
        .onTapGesture(perform: activate)
        .onHover { hovering = $0 }
        .focusable(interactions: .activate)
        .focusEffectDisabled()
        .focused($focused)
        .onKeyPress(.return) { activate(); return .handled }
        .onKeyPress(.space) { activate(); return .handled }
        .hoverTip(url.path)
        .contextMenu {
            Button(isDirectory ? (isExpanded ? "Collapse" : "Expand") : "Open", action: activate)
            Button("Show in Finder") { FileService.revealInFinder(url) }
            Button("Copy Path") { FileService.copyPath(url) }
            if isDirectory {
                Divider()
                Button("Add as Project", action: addProject)
            }
            Divider()
            Button("Rename…", action: rename)
            Button("Move to Trash", action: trash)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(isDirectory ? "Folder \(name), \(isExpanded ? "expanded" : "collapsed")" : name)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { activate() }
    }
}
