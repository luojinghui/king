import SwiftUI
import FileOneCore

/// Folder-only library tree. The arrow only expands; the name navigates. The current folder
/// (or the current document's folder) is highlighted; hovering swaps the count for ＋ and ⋯.
struct LibraryTree: View {
    @Bindable var workspace: Workspace
    let library: any LibraryProviding

    var body: some View {
        let _ = library.version
        let rows = rows
        // A flat tree (no folder has subfolders) drops the disclosure column so folder icons
        // line up with the 项目 rows below.
        let flat = rows.allSatisfy { $0.depth == 0 && library.subfolders(of: $0.url).isEmpty }
        ForEach(rows, id: \.url.path) { row in
            FolderRow(workspace: workspace, library: library, url: row.url, depth: row.depth,
                      isActive: row.url.path == activeFolder?.path, showsDisclosure: !flat)
        }
    }

    /// The folder to highlight: the gallery's folder or the open document's folder.
    private var activeFolder: URL? {
        switch workspace.location {
        case .folder(let url): return url
        case .document(let url) where library.contains(url): return url.deletingLastPathComponent()
        default: return nil
        }
    }

    private var rows: [(url: URL, depth: Int)] {
        var out: [(URL, Int)] = []
        func walk(_ folder: URL, depth: Int) {
            for sub in library.subfolders(of: folder) {
                out.append((sub, depth))
                if workspace.treeExpanded.contains(sub.path) { walk(sub, depth: depth + 1) }
            }
        }
        walk(library.rootURL, depth: 0)
        return out
    }
}

private struct FolderRow: View {
    let workspace: Workspace
    let library: any LibraryProviding
    let url: URL
    let depth: Int
    let isActive: Bool
    let showsDisclosure: Bool

    var body: some View {
        let expanded = workspace.treeExpanded.contains(url.path)
        let hasSubfolders = !library.subfolders(of: url).isEmpty
        SidebarRow(isSelected: isActive, leadingPadding: showsDisclosure ? 2 + CGFloat(depth) * 10 : 8) {
            workspace.go(.folder(url))
        } content: { hovering in
            if showsDisclosure { disclosure(expanded: expanded, hasSubfolders: hasSubfolders) }
            Image(systemName: "folder.fill")
                .font(.ui(size: 13))
                .foregroundStyle(folderColor)
                .frame(width: 18)
            Text(url.lastPathComponent)
                .font(.ui(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if hovering {
                HStack(spacing: 1) {
                    SidebarRowMenu(symbol: "plus", help: L("New Here", zh: "在此新建")) {
                        NewItemMenuItems(workspace: workspace, folder: url)
                    }
                    SidebarRowMenu(symbol: "ellipsis", help: L("More", zh: "更多")) { FolderActions(workspace: workspace, url: url) }
                }
            } else {
                SidebarCount(library.children(of: url).count)
            }
        }
        .hoverTip(url.lastPathComponent)
        .contextMenu { FolderActions(workspace: workspace, url: url) }
        .modifier(FolderRowDropTarget(workspace: workspace, library: library, folder: url, depth: depth,
                                      hasSubfolders: hasSubfolders, isExpanded: expanded))
        .onDrag { SidebarDrag.begin(.folder(url)) }
    }

    private func disclosure(expanded: Bool, hasSubfolders: Bool) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.12)) {
                if expanded { workspace.treeExpanded.remove(url.path) } else { workspace.treeExpanded.insert(url.path) }
            }
        } label: {
            Image(systemName: "chevron.right")
                .font(.ui(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 12, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.trailing, -4)
        .opacity(hasSubfolders ? 1 : 0)
        .disabled(!hasSubfolders)
        .accessibilityLabel(expanded ? L("Collapse", zh: "折叠") : L("Expand", zh: "展开"))
    }

    private var folderColor: Color {
        (workspace.libraryRoot.item(at: url)?.accent.color ?? Color.accentColor).opacity(0.85)
    }
}

/// Drop target for the 空间 row: moves library items into the root, imports Finder files.
struct SidebarDropTarget: ViewModifier {
    let workspace: Workspace
    let folder: URL
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted { SidebarDropHighlight() }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                loadDroppedURLs(providers) { urls in workspace.handleDrop(urls, into: folder) }
            }
    }
}

/// Folder context menu (subset of the card menu in spec 02).
struct FolderActions: View {
    let workspace: Workspace
    let url: URL

    var body: some View {
        Button(L("Open", zh: "打开")) { workspace.go(.folder(url)) }
        Menu(L("New", zh: "新建")) { NewItemMenuItems(workspace: workspace, folder: url) }
        Divider()
        Button(L("Rename…", zh: "重命名…")) { workspace.renameTarget = url }
        Button(L("Copy Path", zh: "复制路径")) { FileService.copyPath(url) }
        Button(L("Show in Finder", zh: "在 Finder 中显示")) { FileService.revealInFinder(url) }
        let parent = url.deletingLastPathComponent()
        if workspace.libraryRoot.store.hasFolderOrder(in: parent) {
            Button(L("Restore Default Sort", zh: "恢复默认排序")) {
                withAnimation(.easeOut(duration: 0.15)) { workspace.libraryRoot.store.resetFolderOrder(in: parent) }
            }
        }
        Divider()
        Button(L("Move to Trash", zh: "移到回收站"), role: .destructive) { workspace.moveToTrash(url) }
    }
}
