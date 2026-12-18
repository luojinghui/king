import SwiftUI
import KingServices

/// 目录大纲 (spec 03 §2.2): tools, filter and the lazily listed outline.
struct ProjectOutlinePanel: View {
    let workspace: Workspace
    @Bindable var model: ProjectModel
    let selection: URL?
    @FocusState private var outlineFocused: Bool
    @AppStorage("king.git.changesLayout") private var changesLayout = "list"

    var body: some View {
        let selectedRel = model.rel(for: selection) ?? ""
        VStack(spacing: 0) {
            HStack(spacing: 2) {
                if model.git.isRepo {
                    ModeSwitch(model: model, selection: selection)
                    Spacer(minLength: 4)
                } else {
                    Text("目录大纲")
                        .font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if model.showsChanges {
                    ToolbarButton(symbol: "list.bullet", help: "列表", isOn: changesLayout == "list") { changesLayout = "list" }
                    ToolbarButton(symbol: "list.bullet.indent", help: "按目录", isOn: changesLayout == "tree") { changesLayout = "tree" }
                    ToolbarButton(symbol: "arrow.clockwise", help: "刷新") { model.refresh() }
                } else {
                    let anyExpanded = model.expanded.contains { !$0.isEmpty }
                    ToolbarButton(symbol: "scope", help: "聚焦当前文件 ⌥⌘L", disabled: selectedRel.isEmpty) {
                        model.focus(on: selection)
                    }
                    ToolbarButton(symbol: anyExpanded ? FoldChevronsIcon.collapse : FoldChevronsIcon.expand,
                                  help: anyExpanded ? "全部折叠" : "全部展开") {
                        if anyExpanded { model.collapseAll() } else { model.expandAll() }
                    }
                    ToolbarButton(symbol: "arrow.clockwise", help: "刷新（重新扫描目录）") { model.refresh() }
                    ToolbarButton(symbol: "folder", help: "在 Finder 中显示") {
                        if let root = model.root { FileService.revealInFinder(root) }
                    }
                }
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 14)
                    .padding(.horizontal, 3)
                    .accessibilityHidden(true)
                ToolbarButton(symbol: "sidebar.left", help: "收起目录大纲 ⌥⌘0") { model.setOutlineCollapsed(true) }
            }
            .padding(EdgeInsets(top: 10, leading: model.git.isRepo ? 10 : 14, bottom: 6, trailing: 10))
            filterField
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            if model.showsChanges {
                ProjectChangesList(workspace: workspace, model: model)
                    .frame(maxHeight: .infinity, alignment: .top)
            } else {
                tree(selectedRel: selectedRel)
            }
            if model.git.isRepo {
                ProjectGitFooter(workspace: workspace, model: model)
            } else {
                footer
            }
        }
        .background(Color.sidebarBackground.opacity(0.55))
        .onChange(of: model.filter) { if !model.trimmedFilter.isEmpty && !model.showsChanges { model.buildIndex() } }
    }

    private func tree(selectedRel: String) -> some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.rows) { row in
                            ProjectOutlineRowView(workspace: workspace, model: model, row: row,
                                                  isSelected: row.item.rel == selectedRel,
                                                  selection: selection)
                                .id(row.id)
                                .simultaneousGesture(TapGesture().onEnded { outlineFocused = true })
                        }
                        if !model.trimmedFilter.isEmpty && (model.indexing || model.contentSearching) {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(model.indexing ? "正在索引…" : "正在搜索文件内容…")
                                    .font(.ui(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(12)
                        } else if !model.trimmedFilter.isEmpty && model.matches.isEmpty && model.contentOnlyMatchCount == 0
                                    && model.index != nil {
                            Text("没有匹配“\(model.trimmedFilter)”的文件")
                                .font(.ui(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(12)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 80)
                }
                .focusable()
                .focusEffectDisabled()
                .focused($outlineFocused)
                .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { press in
                    guard let target = navigate(press.key, from: selectedRel) else { return .ignored }
                    proxy.scrollTo(target)
                    return .handled
                }
                .onChange(of: model.scrollToken) {
                    guard let target = model.scrollTarget else { return }
                    withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(target, anchor: .center) }
                }
            }
    }

    /// ↑↓ move through visible rows; ← collapses or goes to the parent; → expands or enters the
    /// first child. Returns the newly selected row id, or nil when the key isn't handled.
    private func navigate(_ key: KeyEquivalent, from rel: String) -> String? {
        let rows = model.rows
        guard !rows.isEmpty else { return nil }
        guard let i = rows.firstIndex(where: { $0.item.rel == rel }) else {
            return key == .downArrow || key == .upArrow ? select(rows[0].item) : nil
        }
        let item = rows[i].item
        let expanded = model.trimmedFilter.isEmpty ? model.expanded.contains(item.rel) : true
        switch key {
        case .upArrow:
            return i > 0 ? select(rows[i - 1].item) : rel
        case .downArrow:
            return i + 1 < rows.count ? select(rows[i + 1].item) : rel
        case .leftArrow:
            if item.isFolder && expanded && model.trimmedFilter.isEmpty {
                model.toggleExpanded(item.rel); return rel
            }
            guard !item.rel.isEmpty, let parent = rows.first(where: { $0.item.rel == ProjectItem.parent(of: item.rel) })
            else { return rel }
            return select(parent.item)
        case .rightArrow:
            guard item.isFolder else { return nil }
            if !expanded { model.toggleExpanded(item.rel); return rel }
            return i + 1 < rows.count && rows[i + 1].depth > rows[i].depth ? select(rows[i + 1].item) : rel
        default:
            return nil
        }
    }

    private func select(_ item: ProjectItem) -> String {
        if item.isFolder { model.ensureChildren(item.rel) }
        workspace.selectInProject(item.rel.isEmpty ? nil : item.url)
        return item.rel
    }

    /// Project facts, quietly at the bottom: file count · last sync, with 只读 explained on hover.
    private var footer: some View {
        TimelineView(.periodic(from: .now, by: 30)) { ctx in
            HStack(spacing: 6) {
                Text(model.fileCount.map { "\($0.formatted()) 个文件" } ?? "正在索引…")
                Text("·").foregroundStyle(.quaternary)
                Text("同步于 \(ProjectStyle.synced(model.syncedAt, now: ctx.date))")
                Spacer(minLength: 4)
                if model.git.availability == .missingTool {
                    Label("未找到 git", systemImage: "exclamationmark.triangle")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(GitStyle.modified)
                        .hoverTip("没有找到 git，分支与变更功能不可用。安装 Xcode 命令行工具（xcode-select --install）或 Homebrew git 后重新打开项目。")
                }
            }
            .font(.ui(size: 11))
            .foregroundStyle(.tertiary)
            .lineLimit(1)
            .padding(.horizontal, 14)
            .frame(height: 30)
            .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
        }
    }

    private var filterField: some View {
        HStack(spacing: 6) {
            Image(systemName: "line.3.horizontal.decrease").font(.ui(size: 11))
            TextField(model.showsChanges ? "筛选变更文件" : "搜索文件名或内容", text: $model.filter)
                .textFieldStyle(.plain)
                .font(.ui(size: 12.5))
            if !model.filter.isEmpty {
                Button { model.filter = "" } label: {
                    Image(systemName: "xmark.circle.fill").font(.ui(size: 11))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除筛选")
            }
        }
        .foregroundStyle(.tertiary)
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
    }
}

/// One outline row: checkbox, chevron, icon, name, 已复制, count or size. 28 pt, 16 pt per level.
private struct ProjectOutlineRowView: View {
    let workspace: Workspace
    let model: ProjectModel
    let row: ProjectOutlineRow
    let isSelected: Bool
    let selection: URL?
    @State private var hovering = false

    private var item: ProjectItem { row.item }
    private var isRoot: Bool { item.rel.isEmpty }
    private var isExpanded: Bool {
        model.trimmedFilter.isEmpty ? model.expanded.contains(item.rel) : true
    }

    var body: some View {
        let checked = model.checked.contains(item.rel)
        let showCheck = !isRoot && (hovering || !model.checked.isEmpty)
        HStack(spacing: 6) {
            Image(systemName: checked ? "checkmark.square.fill" : "square")
                .font(.ui(size: 12))
                .foregroundStyle(checked ? Color.accentColor : .secondary)
                .frame(width: 14)
                .opacity(showCheck ? 1 : 0)
                .contentShape(Rectangle())
                .allowsHitTesting(!isRoot)
                .onTapGesture { model.toggleChecked(item.rel) }
                .accessibilityLabel(checked ? "取消勾选" : "勾选")
            Image(systemName: "chevron.right")
                .font(.ui(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12)
                .opacity(item.isFolder ? 1 : 0)
            Image(systemName: ProjectStyle.symbol(item))
                .font(.ui(size: 12.5))
                .foregroundStyle(item.isFolder ? Color.accentColor.opacity(0.8) : .secondary)
                .frame(width: 16)
            let status = model.git.fileStatus[item.rel]
            let hit = item.isFolder ? nil : model.contentHit(item.rel)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.name)
                    .font(.ui(size: 13, weight: isRoot ? .semibold : .regular))
                    .foregroundStyle(status.map(GitStyle.color) ?? Color.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let hit {
                    Text("\(hit.line): \(hit.snippet)")
                        .font(.ui(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .help(hit.snippet)
                }
            }
            if model.copied.contains(item.rel) { ProjectBadge(text: "已复制", tint: .green) }
            Spacer(minLength: 4)
            if let status {
                GitStatusLetter(kind: status)
            } else if item.isFolder, !isRoot, model.git.dirtyFolders.contains(item.rel) {
                Circle().fill(GitStyle.modified.opacity(0.85)).frame(width: 6, height: 6)
                    .padding(.trailing, 4)
                    .hoverTip("包含变更")
            } else {
                Text(item.isFolder ? (item.childCount.map(String.init) ?? "") : ProjectStyle.size(item.size))
                    .font(.ui(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
        .opacity(item.ignored ? 0.45 : 1)
        .padding(.leading, 4 + CGFloat(row.depth) * 16)
        .padding(.trailing, 8)
        .frame(height: !item.isFolder && model.contentHit(item.rel) != nil ? 42 : 28)
        .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(.easeInOut(duration: 0.35), value: model.flashID == item.rel)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            select()
            if item.isFolder && model.trimmedFilter.isEmpty {
                model.toggleExpanded(item.rel)
            }
        }
        .onDrag { NSItemProvider(object: item.url as NSURL) }
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private var background: Color {
        if model.flashID == item.rel { return Color.accentColor.opacity(0.3) }
        if isSelected { return .selectionFill }
        return hovering ? .hoverFill : .clear
    }

    private func select() {
        if item.isFolder { model.ensureChildren(item.rel) }
        workspace.selectInProject(isRoot ? nil : item.url)
    }

    @ViewBuilder
    private var menu: some View {
        Button("预览") { select() }
        if item.isFolder {
            Divider()
            Button { workspace.newProjectMarkdownNow(in: item.url, project: model.id) } label: {
                Label("Markdown 文档", systemImage: "doc.richtext")
            }
            Button { workspace.newProjectFile(in: item.url, project: model.id) } label: {
                Label("新建文件…", systemImage: "doc.badge.plus")
            }
            Button { workspace.newProjectFolder(in: item.url, project: model.id) } label: {
                Label("新建文件夹", systemImage: "folder.badge.plus")
            }
        }
        if !isRoot {
            Button("复制到空间…") { model.copyRequest = ProjectItemsRequest(items: menuTargets) }
            Button("引用到画板…") { model.boardRequest = ProjectItemsRequest(items: menuTargets) }
        }
        Divider()
        Button("复制路径") { FileService.copyPath(item.url) }
        Button("在 Finder 中显示") { FileService.revealInFinder(item.url) }
        if item.isFolder {
            Button("在终端中打开") { ProjectActions.openInTerminal(item.url) }
        } else {
            Button("用默认应用打开") { FileService.openWithDefaultApp(item.url) }
        }
        if !isRoot {
            Divider()
            Button { workspace.renameTarget = item.url } label: { Label("重命名…", systemImage: "square.and.pencil") }
            Button(role: .destructive) { workspace.confirmTrashProjectItem(item.url) } label: {
                Label("移到废纸篓…", systemImage: "trash")
            }
        }
    }

    /// The checked set when this row is part of it, otherwise just this row.
    private var menuTargets: [ProjectItem] {
        model.checked.contains(item.rel) ? model.checkedItems : [item]
    }
}

/// 文件 | 变更 N (spec/v7/12-git.md §2.1).
private struct ModeSwitch: View {
    @Bindable var model: ProjectModel
    let selection: URL?

    var body: some View {
        HStack(spacing: 1) {
            segment(.files, title: "文件")
            segment(.changes, title: "变更", count: model.git.changes.count)
        }
        .padding(2)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func segment(_ mode: OutlineMode, title: String, count: Int = 0) -> some View {
        let on = model.outlineMode == mode
        return Button { model.setOutlineMode(mode, selection: selection) } label: {
            HStack(spacing: 5) {
                Text(title).font(.ui(size: 12, weight: on ? .medium : .regular))
                    .lineLimit(1).fixedSize()
                if count > 0 {
                    Text("\(count)")
                        .font(.ui(size: 10.5, weight: .semibold).monospacedDigit())
                        .foregroundStyle(GitStyle.modified)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 16, minHeight: 15)
                        .background(GitStyle.modified.opacity(0.18), in: Capsule())
                        .lineLimit(1).fixedSize()
                }
            }
            .fixedSize()
            .foregroundStyle(on ? Color.primary : Color.secondary)
            .padding(.horizontal, 10)
            .frame(height: 24)
            .background {
                if on {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color.contentBackground)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTip(mode == .files ? "文件 ⌥⌘1" : "变更 ⌥⌘2")
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
