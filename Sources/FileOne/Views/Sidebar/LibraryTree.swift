import SwiftUI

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
                    SidebarRowMenu(symbol: "plus", help: "在此新建") {
                        NewItemMenuItems(workspace: workspace, folder: url)
                    }
                    SidebarRowMenu(symbol: "ellipsis", help: "更多") { FolderActions(workspace: workspace, url: url) }
                }
            } else {
                SidebarCount(library.children(of: url).count)
            }
        }
        .hoverTip(url.lastPathComponent)
        .contextMenu { FolderActions(workspace: workspace, url: url) }
        .modifier(SidebarDropTarget(workspace: workspace, folder: url, expandOnHover: hasSubfolders))
        .onDrag { NSItemProvider(object: url as NSURL) }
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
        .accessibilityLabel(expanded ? "折叠" : "展开")
    }

    private var folderColor: Color {
        (workspace.libraryRoot.item(at: url)?.accent.color ?? Color.accentColor).opacity(0.85)
    }
}

/// Drop target for sidebar folders and the 文库 title: moves library items, imports Finder files.
/// Hovering 0.6 s expands the folder (spec 02 §6).
struct SidebarDropTarget: ViewModifier {
    let workspace: Workspace
    let folder: URL
    var expandOnHover = false
    @State private var targeted = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .background(Color.selectionFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .allowsHitTesting(false)
                }
            }
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                loadDroppedURLs(providers) { urls in workspace.handleDrop(urls, into: folder) }
            }
            .task(id: targeted) {
                guard targeted, expandOnHover else { return }
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled, targeted else { return }
                withAnimation(.easeOut(duration: 0.12)) { _ = workspace.treeExpanded.insert(folder.path) }
            }
    }
}

/// Folder context menu (subset of the card menu in spec 02).
struct FolderActions: View {
    let workspace: Workspace
    let url: URL

    var body: some View {
        Button("打开") { workspace.go(.folder(url)) }
        Menu("新建") { NewItemMenuItems(workspace: workspace, folder: url) }
        Divider()
        Button("重命名…") { workspace.renameTarget = url }
        Button("复制路径") { FileService.copyPath(url) }
        Button("在 Finder 中显示") { FileService.revealInFinder(url) }
        Divider()
        Button("移到回收站", role: .destructive) { workspace.moveToTrash(url) }
    }
}
