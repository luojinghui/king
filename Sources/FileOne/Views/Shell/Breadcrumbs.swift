import SwiftUI
import FileOneCore

/// One level of the toolbar breadcrumb.
struct Crumb: Identifiable {
    enum Icon { case none, symbol(String) }
    enum Target { case go(Location), selectInProject(URL?), none }

    let id: String
    let title: String
    var icon: Icon = .none
    var target: Target = .none
    /// Disk item the level stands for (path menu, copy path).
    var url: URL?
}

extension Workspace {
    /// Breadcrumb levels for the current location (spec 01 §2).
    var breadcrumbs: [Crumb] {
        switch location {
        case .smart(let view) where view.isSpaceTab:
            return libraryCrumbs(to: libraryRoot.rootURL)   // the page's tabs show which view it is
        case .smart(let view):
            return [Crumb(id: "smart", title: view.title, icon: .symbol(view.symbolName))]
        case .browse:
            return []
        case .agents:
            return [Crumb(id: "agents", title: "Agents", icon: .symbol("sparkle"), target: .go(.agents))]
        case .agent(let id):
            let title = id.flatMap { AIAssistant.shared.store.summary($0)?.title } ?? L("New Chat", zh: "新对话")
            return [Crumb(id: "agents", title: "Agents", icon: .symbol("sparkle"), target: .go(.agents)),
                    Crumb(id: "agent", title: title)]
        case .project(let id, let sel):
            guard let record = project(id) else { return [] }
            return projectCrumbs(record, to: sel, inProjectView: true)
        case .folder(let url), .document(let url):
            if libraryRoot.contains(url) { return libraryCrumbs(to: url) }
            if let record = projectContaining(url) { return projectCrumbs(record, to: url, inProjectView: false) }
            return plainCrumbs(to: url)
        }
    }

    private func libraryCrumbs(to url: URL) -> [Crumb] {
        let root = libraryRoot.rootURL
        var out = [Crumb(id: root.path, title: L("Space", zh: "空间"), target: .go(.folder(root)), url: root)]
        for folder in libraryRoot.ancestorFolders(of: url).dropFirst() {
            out.append(Crumb(id: folder.path, title: folder.lastPathComponent, icon: .none,
                             target: .go(.folder(folder)), url: folder))
        }
        if !libraryRoot.isFolder(url) { out.append(fileCrumb(url)) }
        return out
    }

    private func projectCrumbs(_ record: ProjectRecord, to url: URL?, inProjectView: Bool) -> [Crumb] {
        let root = record.ref.url.standardizedFileURL
        func target(_ u: URL?) -> Crumb.Target {
            inProjectView ? .selectInProject(u) : .go(.project(id: record.id, selection: u))
        }
        var out = [Crumb(id: "projects", title: L("Project", zh: "项目")),
                   Crumb(id: root.path, title: record.name, icon: .none, target: target(nil), url: root)]
        guard let url = url?.standardizedFileURL, url.path != root.path else { return out }
        let rel = url.path.dropFirst(root.path.count).split(separator: "/")
        var cur = root
        for (i, part) in rel.enumerated() {
            cur = cur.appendingPathComponent(String(part))
            let isLast = i == rel.count - 1
            if isLast && !FileService.isDirectory(cur) {
                var c = fileCrumb(cur)
                c.target = target(cur)
                out.append(c)
            } else {
                out.append(Crumb(id: cur.path, title: String(part), target: target(cur), url: cur))
            }
        }
        return out
    }

    /// Files outside the library and projects: the enclosing folders below the home folder.
    private func plainCrumbs(to url: URL) -> [Crumb] {
        let home = FileManager.default.homeDirectoryForCurrentUser.standardizedFileURL
        let isFolder = FileService.isDirectory(url)
        var folders: [URL] = []
        var cur = isFolder ? url : url.deletingLastPathComponent()
        while cur.path != "/" && cur.path != home.path && folders.count < 4 {
            folders.insert(cur, at: 0)
            cur = cur.deletingLastPathComponent()
        }
        var out = folders.map { f in
            Crumb(id: f.path, title: f.lastPathComponent, icon: .none, target: .go(.folder(f)), url: f)
        }
        if !isFolder { out.append(fileCrumb(url)) }
        return out
    }

    private func fileCrumb(_ url: URL) -> Crumb {
        Crumb(id: url.path, title: url.lastPathComponent, icon: .symbol(FileKind.forURL(url).symbolName), url: url)
    }

    func perform(_ target: Crumb.Target) {
        switch target {
        case .go(let loc): go(loc)
        case .selectInProject(let url): selectInProject(url)
        case .none: break
        }
    }
}

/// Breadcrumb that collapses middle levels to 「…」 when narrow. The last level (bold, with its
/// ▾ path menu) always stays visible.
struct BreadcrumbBar: View {
    let workspace: Workspace

    var body: some View {
        let crumbs = workspace.breadcrumbs
        if crumbs.count <= 1 {
            row(crumbs, collapsed: []).fixedSize()
        } else {
            let last = crumbs.count - 1
            ViewThatFits(in: .horizontal) {
                row(crumbs, collapsed: []).fixedSize()
                if crumbs.count > 3 {
                    row(crumbs, collapsed: Array(1..<(last - 1))).fixedSize()
                }
                if crumbs.count > 2 {
                    row(crumbs, collapsed: Array(1..<last)).fixedSize()
                }
                row(crumbs, collapsed: Array(0..<last)).fixedSize()
                // Narrowest: only the last level, truncated if it must be.
                row(crumbs, collapsed: Array(0..<last))
            }
        }
    }

    private func row(_ crumbs: [Crumb], collapsed: [Int]) -> some View {
        let hidden = Set(collapsed)
        return HStack(spacing: 0) {
            ForEach(Array(crumbs.enumerated()), id: \.element.id) { i, crumb in
                if hidden.contains(i) {
                    if i == collapsed.first {
                        CollapsedCrumbs(crumbs: collapsed.map { crumbs[$0] }, workspace: workspace)
                        separator
                    }
                } else if i == crumbs.count - 1 {
                    CrumbButton(crumb: crumb, isLast: true, workspace: workspace)
                        .layoutPriority(1)
                    if let url = crumb.url {
                        CrumbItemMenu(workspace: workspace, url: url)
                    }
                } else {
                    CrumbButton(crumb: crumb, isLast: false, workspace: workspace)
                    separator
                }
            }
        }
    }

    private var separator: some View {
        Text("/")
            .font(.ui(size: 13))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 1)
            .accessibilityHidden(true)
    }
}

private struct CrumbButton: View {
    let crumb: Crumb
    let isLast: Bool
    let workspace: Workspace
    @State private var hovering = false

    private var clickable: Bool {
        if case .none = crumb.target { return false }
        return !isLast
    }

    var body: some View {
        Button { if clickable { workspace.perform(crumb.target) } } label: {
            HStack(spacing: 5) {
                switch crumb.icon {
                case .none: EmptyView()
                case .symbol(let name):
                    Image(systemName: name).font(.ui(size: 12))
                }
                Text(crumb.title)
                    .font(.ui(size: 13.5, weight: isLast ? .semibold : .regular))
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .foregroundStyle(isLast || hovering ? Color.primary : Color.primary.opacity(0.62))
            .padding(.horizontal, 7)
            .frame(height: 26)
            .frame(maxWidth: 220)
            .background(hovering && clickable ? Color.hoverFill : .clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel(crumb.title)
        .accessibilityAddTraits(isLast ? .isHeader : [])
    }
}

/// 「…」: the collapsed middle levels as a menu.
private struct CollapsedCrumbs: View {
    let crumbs: [Crumb]
    let workspace: Workspace

    var body: some View {
        Menu {
            ForEach(crumbs) { crumb in
                Button(crumb.title) { workspace.perform(crumb.target) }
            }
        } label: {
            ToolbarLabel(title: "…", height: 26)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(L("Collapsed path", zh: "已折叠的路径"))
    }
}

/// ⌄ after the last level: actions on the item being shown (置顶 · 重命名 · 复制 · 移除 …).
/// Library items get the full set; project / outside files only what keeps their structure intact.
private struct CrumbItemMenu: View {
    let workspace: Workspace
    let url: URL
    @State private var hovering = false

    var body: some View {
        let lib = workspace.libraryRoot
        let path = url.standardizedFileURL.path
        let projectRoot = workspace.projects.projects.first { $0.rootURL.standardizedFileURL.path == path }
        if path == lib.rootURL.path {
            EmptyView()
        } else {
            Menu {
                if let projectRoot {
                    projectItems(projectRoot)
                } else if lib.contains(url) {
                    libraryItems(lib)
                } else {
                    fileItems
                }
            } label: {
                Image(systemName: "chevron.down")
                    .font(.ui(size: 10, weight: .semibold))
                    .foregroundStyle(hovering ? Color.primary : Color.secondary)
                    .frame(width: 20, height: 22)
                    .background(hovering ? Color.hoverFill : .clear, in: RoundedRectangle(cornerRadius: 5))
                    .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .onHover { hovering = $0 }
            .hoverTip(L("More Actions", zh: "更多操作"))
            .accessibilityLabel(L("More actions for “\(url.lastPathComponent)”", zh: "“\(url.lastPathComponent)”的更多操作"))
        }
    }

    @ViewBuilder
    private func libraryItems(_ lib: KingLibrary) -> some View {
        let _ = lib.version
        let pinned = lib.item(at: url)?.isPinned ?? false
        Button { workspace.togglePin(url) } label: {
            Label(pinned ? L("Unpin", zh: "取消置顶") : L("Pin", zh: "置顶"), systemImage: pinned ? "pin.slash" : "pin")
        }
        Button { workspace.renameTarget = url } label: { Label(L("Rename…", zh: "重命名…"), systemImage: "square.and.pencil") }
        Button { workspace.duplicateLibraryItem(url) } label: { Label(L("Copy", zh: "复制"), systemImage: "plus.square.on.square") }
        Divider()
        commonItems
        Divider()
        Button(role: .destructive) { workspace.trashLibraryItem(url) } label: {
            Label(L("Move to Trash", zh: "移到回收站"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private func projectItems(_ project: ProjectRecord) -> some View {
        Button { workspace.projectRenameTarget = project.id } label: { Label(L("Rename Project…", zh: "重命名项目…"), systemImage: "square.and.pencil") }
        Divider()
        commonItems
        Divider()
        Button(role: .destructive) { workspace.confirmRemoveProject(project) } label: {
            Label(L("Remove Project", zh: "移除项目"), systemImage: "minus.circle")
        }
    }

    @ViewBuilder
    private var fileItems: some View {
        Button { workspace.renameTarget = url } label: { Label(L("Rename…", zh: "重命名…"), systemImage: "square.and.pencil") }
        Divider()
        commonItems
        Divider()
        Button(role: .destructive) { workspace.confirmTrashProjectItem(url) } label: {
            Label(L("Move to Trash", zh: "移到废纸篓"), systemImage: "trash")
        }
    }

    @ViewBuilder
    private var commonItems: some View {
        Button { FileService.copyPath(url) } label: { Label(L("Copy Path", zh: "复制路径"), systemImage: "doc.on.doc") }
        Button { FileService.revealInFinder(url) } label: { Label(L("Show in Finder", zh: "在 Finder 中显示"), systemImage: "folder") }
        ExportPDFMenuItem(workspace: workspace, url: url, showsIcon: true)
    }
}
