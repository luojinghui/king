import SwiftUI
import KingServices
import FileOneCore

/// 目录大纲 (spec 03 §2.2): tools, filter and the lazily listed outline.
struct ProjectOutlinePanel: View {
    let workspace: Workspace
    @Bindable var model: ProjectModel
    let selection: URL?
    @FocusState private var outlineFocused: Bool
    @FocusState private var filterFocused: Bool
    @AppStorage("king.git.changesLayout") private var changesLayout = "list"

    var body: some View {
        let selectedRel = model.rel(for: selection) ?? ""
        VStack(spacing: 0) {
            // Narrow panel: the secondary tools fold into a ⋯ menu instead of overflowing.
            ViewThatFits(in: .horizontal) {
                header(compact: false, selectedRel: selectedRel)
                header(compact: true, selectedRel: selectedRel)
            }
            .padding(EdgeInsets(top: 10, leading: model.git.isRepo ? 10 : 14, bottom: 6, trailing: 10))
            filterField
                .padding(.horizontal, 10)
                .padding(.bottom, 8)
            if !model.showsChanges {
                if model.showsSearchDetails { searchDetails }
                if !model.trimmedFilter.isEmpty { searchSummary }
            }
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
        .onChange(of: model.wantsSearchFocus, initial: true) {
            guard model.wantsSearchFocus else { return }
            model.wantsSearchFocus = false
            // Next runloop: the panel may have just been expanded from the collapsed rail.
            DispatchQueue.main.async { filterFocused = true }
        }
    }

    private func header(compact: Bool, selectedRel: String) -> some View {
        HStack(spacing: 2) {
            if model.git.isRepo {
                ModeSwitch(model: model, selection: selection)
                Spacer(minLength: 4)
            } else {
                Text(L("Outline", zh: "目录大纲"))
                    .font(.ui(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if compact { compactTools(selectedRel: selectedRel) } else { tools(selectedRel: selectedRel) }
            Rectangle()
                .fill(Color.primary.opacity(0.12))
                .frame(width: 1, height: 14)
                .padding(.horizontal, 3)
                .accessibilityHidden(true)
            ToolbarButton(symbol: "sidebar.left", help: L("Hide Outline ⌥⌘0", zh: "收起目录大纲 ⌥⌘0")) { model.setOutlineCollapsed(true) }
        }
    }

    @ViewBuilder private func tools(selectedRel: String) -> some View {
        if model.showsChanges {
            ToolbarButton(symbol: "list.bullet", help: L("List", zh: "列表"), isOn: changesLayout == "list") { changesLayout = "list" }
            ToolbarButton(symbol: "list.bullet.indent", help: L("By Folder", zh: "按目录"), isOn: changesLayout == "tree") { changesLayout = "tree" }
            ToolbarButton(symbol: "arrow.clockwise", help: L("Refresh", zh: "刷新")) { model.refresh() }
        } else {
            let anyExpanded = model.expanded.contains { !$0.isEmpty }
            ToolbarButton(symbol: "scope", help: L("Reveal Current File ⌥⌘L", zh: "聚焦当前文件 ⌥⌘L"), disabled: selectedRel.isEmpty) {
                model.focus(on: selection)
            }
            ToolbarButton(symbol: FoldChevronsIcon.collapse, help: L("Collapse All", zh: "全部收起"), disabled: !anyExpanded) {
                model.collapseAll()
            }
            ToolbarButton(symbol: "arrow.clockwise", help: L("Refresh (rescan folders)", zh: "刷新（重新扫描目录）")) { model.refresh() }
            ToolbarButton(symbol: "folder", help: L("Show in Finder", zh: "在 Finder 中显示")) {
                if let root = model.root { FileService.revealInFinder(root) }
            }
        }
    }

    /// The same tools as `tools`, behind one ⋯ menu.
    private func compactTools(selectedRel: String) -> some View {
        ToolbarMenu(symbol: "ellipsis", help: L("More", zh: "更多")) {
            if model.showsChanges {
                Picker(L("View", zh: "显示方式"), selection: $changesLayout) {
                    Text(L("List", zh: "列表")).tag("list")
                    Text(L("By Folder", zh: "按目录")).tag("tree")
                }
                .pickerStyle(.inline)
                Divider()
                Button(L("Refresh", zh: "刷新")) { model.refresh() }
            } else {
                let anyExpanded = model.expanded.contains { !$0.isEmpty }
                Button(L("Reveal Current File", zh: "聚焦当前文件")) { model.focus(on: selection) }
                    .disabled(selectedRel.isEmpty)
                Button(L("Collapse All", zh: "全部收起")) { model.collapseAll() }
                    .disabled(!anyExpanded)
                Button(L("Refresh (rescan folders)", zh: "刷新（重新扫描目录）")) { model.refresh() }
                Divider()
                Button(L("Show in Finder", zh: "在 Finder 中显示")) {
                    if let root = model.root { FileService.revealInFinder(root) }
                }
            }
        }
    }

    private func tree(selectedRel: String) -> some View {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(model.rows) { row in
                            Group {
                                if let match = row.match {
                                    ProjectMatchRowView(model: model, row: row, match: match)
                                } else {
                                    ProjectOutlineRowView(workspace: workspace, model: model, row: row,
                                                          isSelected: row.item.rel == selectedRel,
                                                          selection: selection)
                                }
                            }
                            .modifier(ProjectOutlineDropTarget(
                                workspace: workspace, model: model, row: row.id,
                                folder: row.item.isFolder ? row.item.rel : ProjectItem.parent(of: row.item.rel)))
                            .id(row.id)
                            .simultaneousGesture(TapGesture().onEnded { outlineFocused = true })
                        }
                        if !model.trimmedFilter.isEmpty && (model.indexing || model.contentSearching) {
                            HStack(spacing: 6) {
                                ProgressView().controlSize(.small)
                                Text(model.indexing ? L("Indexing…", zh: "正在索引…") : L("Searching file contents…", zh: "正在搜索文件内容…"))
                                    .font(.ui(size: 11.5))
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(12)
                        } else if !model.trimmedFilter.isEmpty && model.searchError == nil && model.matches.isEmpty
                                    && model.contentOnlyMatchCount == 0 && model.index != nil {
                            Text(L("No files matching “\(model.trimmedFilter)”", zh: "没有匹配“\(model.trimmedFilter)”的文件"))
                                .font(.ui(size: 12))
                                .foregroundStyle(.tertiary)
                                .padding(12)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.bottom, 80)
                }
                // Empty space below the rows is the project root.
                .modifier(ProjectOutlineDropTarget(workspace: workspace, model: model, row: nil, folder: ""))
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
        let rows = model.rows.filter { $0.match == nil }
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
                Text(model.fileCount.map { L("\($0.formatted()) files", zh: "\($0.formatted()) 个文件") } ?? L("Indexing…", zh: "正在索引…"))
                Text("·").foregroundStyle(.quaternary)
                Text(L("Synced \(ProjectStyle.synced(model.syncedAt, now: ctx.date))", zh: "同步于 \(ProjectStyle.synced(model.syncedAt, now: ctx.date))"))
                Spacer(minLength: 4)
                if model.git.availability == .missingTool {
                    Label(L("Git not found", zh: "未找到 git"), systemImage: "exclamationmark.triangle")
                        .labelStyle(.titleAndIcon)
                        .foregroundStyle(GitStyle.modified)
                        .hoverTip(L("Git was not found, so Branch and Changes are unavailable. Install Xcode Command Line Tools (xcode-select --install) or Homebrew git, then reopen the Project.", zh: "没有找到 git，分支与变更功能不可用。安装 Xcode 命令行工具（xcode-select --install）或 Homebrew git 后重新打开项目。"))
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
        HStack(spacing: 2) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").font(.ui(size: 11))
                TextField(model.showsChanges ? L("Filter changed files", zh: "筛选变更文件") : L("Search filenames or contents", zh: "搜索文件名或内容"), text: $model.filter)
                    .textFieldStyle(.plain)
                    .focused($filterFocused)
                    .font(.ui(size: 12.5))
                    .foregroundStyle(.primary)
                if !model.filter.isEmpty {
                    Button { model.filter = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.ui(size: 11))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L("Clear Filter", zh: "清除筛选"))
                }
                if !model.showsChanges {
                    HStack(spacing: 1) {
                        OptionToggle(label: "Aa", help: L("Match Case", zh: "区分大小写"), isOn: $model.searchOptions.caseSensitive)
                        OptionToggle(label: "ab", help: L("Match Whole Word", zh: "全字匹配"), isOn: $model.searchOptions.wholeWord, underline: true)
                        OptionToggle(label: ".*", help: L("Use Regular Expression", zh: "使用正则表达式"), isOn: $model.searchOptions.regex)
                    }
                }
            }
            .foregroundStyle(.tertiary)
            .padding(.leading, 8)
            .padding(.trailing, model.showsChanges ? 8 : 4)
            .frame(height: 28)
            .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            if !model.showsChanges {
                Button { model.showsSearchDetails.toggle() } label: {
                    Image(systemName: "ellipsis").font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(hasGlobs || model.showsSearchDetails ? Color.accentColor : Color.secondary)
                        .frame(width: 18, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverTip(L("Files to Include / Exclude", zh: "包含 / 排除的文件"))
                .accessibilityLabel(L("Files to Include / Exclude", zh: "包含 / 排除的文件"))
            }
        }
    }

    private var hasGlobs: Bool { !model.searchOptions.include.isEmpty || !model.searchOptions.exclude.isEmpty }

    /// 包含的文件 / 排除的文件 (comma-separated globs, VS Code style).
    private var searchDetails: some View {
        VStack(alignment: .leading, spacing: 4) {
            globField(L("Files to Include", zh: "包含的文件"), prompt: L("e.g. *.ts, src/**/include", zh: "例如 *.ts, src/**/include"), text: $model.searchOptions.include)
            globField(L("Files to Exclude", zh: "排除的文件"), prompt: L("e.g. *.spec.ts, dist", zh: "例如 *.spec.ts, dist"), text: $model.searchOptions.exclude)
        }
        .padding(.horizontal, 10)
        .padding(.bottom, 8)
    }

    private func globField(_ title: String, prompt: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.ui(size: 11)).foregroundStyle(.secondary)
            HStack(spacing: 4) {
                TextField(prompt, text: text)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 12))
                if !text.wrappedValue.isEmpty {
                    Button { text.wrappedValue = "" } label: {
                        Image(systemName: "xmark.circle.fill").font(.ui(size: 10)).foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .frame(height: 24)
            .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }

    /// 「N 个结果，分布在 M 个文件中」, the regex error or the limit notice.
    @ViewBuilder private var searchSummary: some View {
        let line: Text? = {
            if let err = model.searchError { return Text(err).foregroundStyle(Color.red.opacity(0.85)) }
            guard model.searchIsCurrent, !model.contentSearching else { return nil }
            var t = Text(L("\(model.matchTotal.formatted()) results in \(model.contentHits.count.formatted()) files", zh: "\(model.matchTotal.formatted()) 个结果，分布在 \(model.contentHits.count.formatted()) 个文件中"))
            let names = model.contentOnlyNameCount
            if names > 0 { t = t + Text(L(" · \(names) filename matches", zh: " · \(names) 个文件名匹配")) }
            if model.limitHit { t = t + Text(L(" · Too many results; showing some", zh: " · 结果过多，仅显示部分")).foregroundStyle(GitStyle.modified) }
            return t
        }()
        if let line {
            HStack(spacing: 6) {
                line.lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 4)
                if !model.contentHits.isEmpty {
                    let collapsed = !model.collapsedHitFiles.isEmpty
                    Button { model.setAllHitsCollapsed(!collapsed) } label: {
                        Image(systemName: collapsed ? FoldChevronsIcon.expand : FoldChevronsIcon.collapse)
                            .font(.ui(size: 10.5))
                    }
                    .buttonStyle(.plain)
                    .hoverTip(collapsed ? L("Expand All Results", zh: "展开全部结果") : L("Collapse All Results", zh: "折叠全部结果"))
                }
            }
            .font(.ui(size: 11))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.bottom, 6)
        }
    }
}

/// Aa / ab / .* in the search field.
private struct OptionToggle: View {
    let label: String
    let help: String
    @Binding var isOn: Bool
    var underline = false
    @State private var hovering = false

    var body: some View {
        Button { isOn.toggle() } label: {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: label == ".*" ? .monospaced : .default))
                .underline(underline)
                .foregroundStyle(isOn ? Color.accentColor : Color.secondary)
                .frame(width: 20, height: 20)
                .background(isOn ? Color.accentColor.opacity(0.16) : hovering ? Color.primary.opacity(0.07) : .clear,
                            in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                .overlay {
                    if isOn { RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color.accentColor.opacity(0.5), lineWidth: 1) }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
    }
}

/// One search result line under its file: preview with the match highlighted, line number on the right.
private struct ProjectMatchRowView: View {
    let model: ProjectModel
    let row: ProjectOutlineRow
    let match: ContentMatch
    @State private var hovering = false

    private var isActive: Bool { model.activeMatch == row.id }

    var body: some View {
        HStack(spacing: 6) {
            Text(preview)
                .font(.ui(size: 12))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 4)
            Text("\(match.line)")
                .font(.ui(size: 10.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .opacity(hovering || isActive ? 1 : 0)
        }
        .padding(.leading, 4 + 12 + 6 + CGFloat(row.depth) * 16)
        .padding(.trailing, 8)
        .frame(height: 22)
        .background(isActive ? Color.selectionFill : hovering ? Color.hoverFill : .clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.reveal(match, in: row.item.rel) }
        .help(L("Line \(match.line): \(match.before)\(match.match)\(match.after)", zh: "第 \(match.line) 行：\(match.before)\(match.match)\(match.after)"))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isActive ? [.isButton, .isSelected] : .isButton)
    }

    private var preview: AttributedString {
        var before = AttributedString(match.before)
        before.foregroundColor = .secondary
        var hit = AttributedString(match.match.isEmpty ? match.text : match.match)
        hit.backgroundColor = Color(nsColor: .systemOrange).opacity(0.32)
        hit.foregroundColor = .primary
        var after = AttributedString(match.after)
        after.foregroundColor = .secondary
        return before + hit + after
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
        if hitCount > 0 { return !model.collapsedHitFiles.contains(item.rel) }
        return model.trimmedFilter.isEmpty ? model.expanded.contains(item.rel) : true
    }
    /// Search matches in this file (0 for folders and outside the filter).
    private var hitCount: Int { item.isFolder ? 0 : model.contentMatches(item.rel).count }
    /// Badge: matches in the file or folder while searching.
    private var searchCount: Int? {
        guard !model.trimmedFilter.isEmpty, model.searchIsCurrent else { return nil }
        let n = item.isFolder ? model.folderMatchCounts[item.rel] ?? 0 : hitCount
        return n > 0 ? n : nil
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
                .accessibilityLabel(checked ? L("Uncheck", zh: "取消勾选") : L("Check", zh: "勾选"))
            Image(systemName: "chevron.right")
                .font(.ui(size: 9, weight: .semibold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(isExpanded ? 90 : 0))
                .frame(width: 12, height: 22)
                .opacity(item.isFolder || hitCount > 0 ? 1 : 0)
                .contentShape(Rectangle())
                .onTapGesture {
                    if hitCount > 0 { model.toggleHitsCollapsed(item.rel) } else { select(); toggleFolder() }
                }
            Image(systemName: ProjectStyle.symbol(item))
                .font(.ui(size: 12.5))
                .foregroundStyle(item.isFolder ? Color.accentColor.opacity(0.8) : .secondary)
                .frame(width: 16)
            let status = model.git.fileStatus[item.rel]
            Text(item.name)
                .font(.ui(size: 13, weight: isRoot ? .semibold : .regular))
                .foregroundStyle(status.map(GitStyle.color) ?? Color.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .layoutPriority(1)
            Spacer(minLength: 4)
            if model.copied.contains(item.rel) {
                // Transient: takes the trailing slot so the name keeps its room.
                ProjectBadge(text: L("Copied", zh: "已复制"), tint: .green)
            } else if let status, searchCount != nil {
                GitStatusLetter(kind: status)
            }
            if model.copied.contains(item.rel) {
                EmptyView()
            } else if let n = searchCount {
                Text(n.formatted())
                    .font(.ui(size: 10.5, weight: .medium).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 16)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .lineLimit(1).fixedSize()
            } else if let status {
                GitStatusLetter(kind: status)
            } else if item.isFolder, !isRoot, model.git.dirtyFolders.contains(item.rel) {
                Circle().fill(GitStyle.modified.opacity(0.85)).frame(width: 6, height: 6)
                    .padding(.trailing, 4)
                    .hoverTip(L("Contains changes", zh: "包含变更"))
            } else {
                Text(item.isFolder ? (item.childCount.map(String.init) ?? "") : ProjectStyle.size(item.size))
                    .font(.ui(size: 11).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }
        }
        .opacity(item.ignored ? 0.45 : 1)
        .padding(.leading, 4 + CGFloat(row.depth) * 16)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(background, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .animation(.easeInOut(duration: 0.35), value: model.flashID == item.rel)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture {
            // A file with search results opens at its first match.
            if let first = model.contentMatches(item.rel).first { model.reveal(first, in: item.rel); return }
            select()
            toggleFolder()
        }
        .onDrag { ProjectDrag.begin(model.dragged(item), url: item.url, project: model.id) }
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

    private func toggleFolder() {
        if item.isFolder && model.trimmedFilter.isEmpty { model.toggleExpanded(item.rel) }
    }

    @ViewBuilder
    private var menu: some View {
        Button(L("Preview", zh: "预览")) { select() }
        if item.isFolder {
            Divider()
            Button { workspace.newProjectMarkdownNow(in: item.url, project: model.id) } label: {
                Label(L("MD Document", zh: "MD 文档"), systemImage: "doc.richtext")
            }
            Button { workspace.newProjectFile(in: item.url, project: model.id) } label: {
                Label(L("New File…", zh: "新建文件…"), systemImage: "doc.badge.plus")
            }
            Button { workspace.newProjectFolder(in: item.url, project: model.id) } label: {
                Label(L("New Folder", zh: "新建文件夹"), systemImage: "folder.badge.plus")
            }
        }
        if !isRoot {
            Button(L("Copy to Space…", zh: "复制到空间…")) { model.copyRequest = ProjectItemsRequest(items: menuTargets) }
            Button(L("Reference on Board…", zh: "引用到画板…")) { model.boardRequest = ProjectItemsRequest(items: menuTargets) }
        }
        Divider()
        Button(L("Copy Path", zh: "复制路径")) { FileService.copyPath(item.url) }
        Button(L("Show in Finder", zh: "在 Finder 中显示")) { FileService.revealInFinder(item.url) }
        if item.isFolder {
            Button(L("Open in Terminal", zh: "在终端中打开")) { ProjectActions.openInTerminal(item.url) }
        } else {
            Button(L("Open with Default App", zh: "用默认应用打开")) { FileService.openWithDefaultApp(item.url) }
            ExportPDFMenuItem(workspace: workspace, url: item.url)
        }
        if !isRoot {
            Divider()
            Button { workspace.renameTarget = item.url } label: { Label(L("Rename…", zh: "重命名…"), systemImage: "square.and.pencil") }
            Button(role: .destructive) { workspace.confirmTrashProjectItem(item.url) } label: {
                Label(L("Move to Trash…", zh: "移到废纸篓…"), systemImage: "trash")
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
            segment(.files, title: L("Files", zh: "文件"))
            segment(.changes, title: L("Changes", zh: "变更"), count: model.git.changes.count)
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
                        .fill(Color.raisedBackground)
                        .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTip(mode == .files ? L("Files ⌥⌘1", zh: "文件 ⌥⌘1") : L("Changes ⌥⌘2", zh: "变更 ⌥⌘2"))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
