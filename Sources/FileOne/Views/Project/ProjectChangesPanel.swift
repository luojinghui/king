import SwiftUI
import FileOneCore
import KingServices

/// Git colors (design/v7/git: --mod / --add / --del / --ren), light and dark.
enum GitStyle {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func c(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                    blue: CGFloat(v & 0xff) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c(dark) : c(light) })
    }

    static let modified = dynamic(0xb7791f, 0xe5b450)
    static let added = dynamic(0x1f8a4c, 0x4cc477)
    static let deleted = dynamic(0xc9372c, 0xff6b61)
    static let renamed = dynamic(0x2f6fd0, 0x86a8ff)

    static func color(_ k: GitChangeKind) -> Color {
        switch k {
        case .modified: return modified
        case .added, .untracked: return added
        case .deleted, .conflicted: return deleted
        case .renamed: return renamed
        }
    }

    static func title(_ k: GitChangeKind) -> String {
        switch k {
        case .modified: return L("Modified", zh: "已修改")
        case .added: return L("Added", zh: "新增")
        case .untracked: return L("Untracked", zh: "未跟踪")
        case .deleted: return L("Deleted", zh: "已删除")
        case .renamed: return L("Renamed", zh: "已重命名")
        case .conflicted: return L("Conflict", zh: "冲突")
        }
    }

    static func symbol(for rel: String) -> String { FileKind.forURL(URL(fileURLWithPath: rel)).symbolName }

    private static let relativeFormatter: RelativeDateTimeFormatter = {
        let f = RelativeDateTimeFormatter()
        f.locale = L10n.locale
        f.unitsStyle = .short
        return f
    }()

    static func relative(_ date: Date?) -> String {
        guard let date else { return "" }
        return relativeFormatter.localizedString(for: date, relativeTo: Date())
    }
}

/// Status letter: M A U D R !
struct GitStatusLetter: View {
    let kind: GitChangeKind
    var body: some View {
        Text(kind.rawValue)
            .font(.system(size: 10.5, weight: .bold, design: .monospaced))
            .foregroundStyle(GitStyle.color(kind))
            .frame(width: 14)
            .hoverTip(GitStyle.title(kind))
    }
}

/// `+a −d` (or 二进制 / 子模块).
struct GitLineCounts: View {
    let change: GitChange
    var body: some View {
        HStack(spacing: 5) {
            if change.isSubmodule {
                Text(L("Submodule", zh: "子模块")).foregroundStyle(.tertiary)
            } else if change.isBinary {
                Text(L("Binary", zh: "二进制")).foregroundStyle(.tertiary)
            } else {
                if let a = change.added, a > 0 { Text("+\(a)").foregroundStyle(GitStyle.added) }
                if let d = change.deleted, d > 0 { Text("−\(d)").foregroundStyle(GitStyle.deleted) }
            }
        }
        .font(.system(size: 10.5, design: .monospaced))
        .fixedSize()
    }
}

// MARK: - 变更 page

/// The 变更 page (spec §2.2): summary, list or grouped-by-folder rows, empty / error states.
struct ProjectChangesList: View {
    let workspace: Workspace
    @Bindable var model: ProjectModel
    @AppStorage("king.git.changesLayout") private var layout = "list"
    @FocusState private var focused: Bool

    var body: some View {
        let git = model.git
        let list = model.filteredChanges
        VStack(spacing: 0) {
            if let error = git.error, git.snapshot == nil {
                stateView(symbol: "exclamationmark.triangle", title: L("Can’t read Git status", zh: "无法读取 Git 状态"), message: error) {
                    Button(L("Retry", zh: "重试")) { git.scheduleRefresh(delay: 0) }
                }
            } else if git.snapshot == nil {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity).padding(.top, 40)
                Spacer()
            } else if git.changes.isEmpty {
                clean
            } else {
                summary(list)
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            if layout == "tree" { grouped(list) } else { ForEach(list) { row($0, showsDir: true, indent: 0) } }
                            if list.isEmpty {
                                Text(L("No changed files matching “\(model.trimmedChangesFilter)”", zh: "没有匹配“\(model.trimmedChangesFilter)”的变更文件"))
                                    .font(.ui(size: 12)).foregroundStyle(.tertiary).padding(12)
                            }
                            if let n = git.snapshot?.truncated, n > 0 {
                                Text(L("\(n) more files not shown; use the filter", zh: "还有 \(n) 个文件未显示，请使用筛选"))
                                    .font(.ui(size: 11)).foregroundStyle(.tertiary).padding(12)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.bottom, 24)
                    }
                    .focusable()
                    .focusEffectDisabled()
                    .focused($focused)
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard model.selectAdjacentChange(press.key == .downArrow ? 1 : -1, in: model.orderedChanges) else { return .handled }
                        if let id = model.selectedChange { proxy.scrollTo(id) }
                        return .handled
                    }
                }
            }
        }
    }

    private func summary(_ list: [ProjectChange]) -> some View {
        let a = list.compactMap(\.change.added).reduce(0, +)
        let d = list.compactMap(\.change.deleted).reduce(0, +)
        return HStack(spacing: 7) {
            Text(L("\(list.count) files changed", zh: "\(list.count) 个文件变更"))
            Text("+\(a)").foregroundStyle(GitStyle.added).font(.system(size: 11, design: .monospaced))
            Text("−\(d)").foregroundStyle(GitStyle.deleted).font(.system(size: 11, design: .monospaced))
            Spacer(minLength: 4)
            Text(L("Compare with HEAD", zh: "对比 HEAD"))
        }
        .font(.ui(size: 11))
        .foregroundStyle(.tertiary)
        .padding(EdgeInsets(top: 0, leading: 14, bottom: 6, trailing: 12))
    }

    private func groups(_ list: [ProjectChange]) -> [(dir: String, items: [ProjectChange])] {
        Dictionary(grouping: list, by: \.dir)
            .map { ($0.key, $0.value) }
            .sorted { $0.0.localizedStandardCompare($1.0) == .orderedAscending }
    }

    @ViewBuilder
    private func grouped(_ list: [ProjectChange]) -> some View {
        ForEach(groups(list), id: \.dir) { g in
            HStack(spacing: 6) {
                Image(systemName: "folder").font(.ui(size: 12)).foregroundStyle(Color.accentColor.opacity(0.8)).frame(width: 16)
                Text(g.dir.isEmpty ? (model.project?.name ?? "/") : g.dir)
                    .font(.ui(size: 12, weight: .medium)).lineLimit(1).truncationMode(.head)
                Spacer(minLength: 4)
                Text("\(g.items.count)").font(.ui(size: 11).monospacedDigit()).foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 6)
            .frame(height: 26)
            ForEach(g.items) { row($0, showsDir: false, indent: 1) }
        }
    }

    private func row(_ c: ProjectChange, showsDir: Bool, indent: Int) -> some View {
        ProjectChangeRow(workspace: workspace, model: model, change: c, showsDir: showsDir,
                         isSelected: model.selectedChange == c.rel)
            .padding(.leading, CGFloat(indent) * 16)
            .id(c.rel)
            .simultaneousGesture(TapGesture().onEnded { focused = true })
    }

    private var clean: some View {
        VStack(spacing: 10) {
            Image(systemName: "checkmark")
                .font(.ui(size: 18, weight: .semibold))
                .foregroundStyle(GitStyle.added)
                .frame(width: 44, height: 44)
                .background(GitStyle.added.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(L("Working tree is clean", zh: "工作区很干净")).font(.ui(size: 13, weight: .semibold)).foregroundStyle(.secondary)
            Text(L("The current Branch has no uncommitted changes", zh: "当前分支没有未提交的变更")).font(.ui(size: 12)).foregroundStyle(.tertiary)
            if let oid = model.git.branch?.shortOID {
                Text(L("Latest commit \(oid)", zh: "最近提交 \(oid)")).font(.system(size: 11, design: .monospaced)).foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 50)
    }

    private func stateView<A: View>(symbol: String, title: String, message: String, @ViewBuilder actions: () -> A) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.ui(size: 20, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.ui(size: 13, weight: .semibold))
            Text(message).font(.ui(size: 11.5)).foregroundStyle(.secondary).multilineTextAlignment(.center).lineLimit(6)
            actions().controlSize(.small)
            Spacer()
        }
        .padding(EdgeInsets(top: 40, leading: 20, bottom: 0, trailing: 20))
        .frame(maxWidth: .infinity)
    }
}

/// One change row: letter · icon · name · dir · +a −d. 28 pt.
private struct ProjectChangeRow: View {
    let workspace: Workspace
    let model: ProjectModel
    let change: ProjectChange
    let showsDir: Bool
    let isSelected: Bool
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 6) {
            GitStatusLetter(kind: change.kind)
            Image(systemName: GitStyle.symbol(for: change.rel))
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .frame(width: 16)
            Text(change.name)
                .font(.ui(size: 13))
                .foregroundStyle(GitStyle.color(change.kind))
                .strikethrough(change.kind == .deleted, color: GitStyle.deleted)
                .lineLimit(1)
                .layoutPriority(1)
            if showsDir, !change.dir.isEmpty {
                Text(change.dir)
                    .font(.ui(size: 11))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .truncationMode(.head)
            }
            Spacer(minLength: 4)
            GitLineCounts(change: change.change)
        }
        .padding(.leading, 6)
        .padding(.trailing, 8)
        .frame(height: 28)
        .background(isSelected ? Color.selectionFill : (hovering ? Color.hoverFill : .clear),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { model.selectChange(change) }
        .help(change.change.origPath.map { "\($0) → \(change.change.path)" } ?? change.rel)
        .contextMenu { menu }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(GitStyle.title(change.kind)) \(change.rel)")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    @ViewBuilder
    private var menu: some View {
        let url = model.url(for: change.rel)
        let exists = url.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        Button(L("View Diff", zh: "查看差异")) { model.selectChange(change) }
        Button(L("Reveal in Files", zh: "在「文件」中定位")) { model.openChangeInFiles(change.rel) }.disabled(!exists)
        Divider()
        if let url {
            Button(L("Copy Path", zh: "复制路径")) { FileService.copyPath(url) }
            Button(L("Show in Finder", zh: "在 Finder 中显示")) { FileService.revealInFinder(url) }.disabled(!exists)
            Button(L("Open with Default App", zh: "用默认应用打开")) { FileService.openWithDefaultApp(url) }.disabled(!exists)
            if exists { ExportPDFMenuItem(workspace: workspace, url: url) }
        }
    }
}

// MARK: - Footer: branch chip

/// Bottom bar of the outline for repositories (spec §2.4): ⎇ branch ⌄ ↑a ↓b … N 个文件 🔒
struct ProjectGitFooter: View {
    let workspace: Workspace
    @Bindable var model: ProjectModel
    @State private var showBranches = false
    @State private var hovering = false

    var body: some View {
        let git = model.git
        HStack(spacing: 6) {
            Button { showBranches.toggle() } label: { chip(git) }
                .buttonStyle(.plain)
                .disabled(git.switching)
                .hoverTip(chipHelp(git))
                .popover(isPresented: $showBranches, arrowEdge: .top) {
                    BranchPopover(workspace: workspace, git: git) { showBranches = false }
                }
            if let b = git.branch, b.upstream != nil, b.ahead + b.behind > 0 {
                HStack(spacing: 4) {
                    if b.ahead > 0 { Text("↑\(b.ahead)") }
                    if b.behind > 0 { Text("↓\(b.behind)") }
                }
                .font(.system(size: 10.5, design: .monospaced))
                .hoverTip(L("Ahead of \(b.upstream ?? "upstream") by \(b.ahead) commits, behind by \(b.behind)", zh: "领先 \(b.upstream ?? "上游") \(b.ahead) 个提交，落后 \(b.behind) 个")
                          + (git.lastFetch.map { L("\nLast fetched \(GitStyle.relative($0))", zh: "\n上次获取于 \(GitStyle.relative($0))") } ?? ""))
            }
            if let op = git.snapshot?.operation {
                Text(op)
                    .font(.ui(size: 10.5, weight: .medium))
                    .foregroundStyle(GitStyle.modified)
                    .padding(.horizontal, 6)
                    .frame(height: 17)
                    .background(GitStyle.modified.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
            }
            Spacer(minLength: 4)
            TimelineView(.periodic(from: .now, by: 30)) { ctx in
                Text(model.fileCount.map { L("\($0.formatted()) files", zh: "\($0.formatted()) 个文件") } ?? L("Indexing…", zh: "正在索引…"))
                    .hoverTip(L("Synced \(ProjectStyle.synced(model.syncedAt, now: ctx.date))", zh: "同步于 \(ProjectStyle.synced(model.syncedAt, now: ctx.date))"))
            }
            Image(systemName: "lock")
                .hoverTip(L("Folder is read-only: file contents can be edited, but the folder structure is read-only. You cannot create or move files here.", zh: "目录只读：文件内容可编辑，目录结构只读，不能在此新建、移动文件"))
        }
        .font(.ui(size: 11))
        .foregroundStyle(.tertiary)
        .lineLimit(1)
        .padding(.leading, 6)
        .padding(.trailing, 12)
        .frame(height: 34)
        .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
        .task(id: showBranches) { if showBranches { await git.loadBranches() } }
    }

    private func chip(_ git: ProjectGit) -> some View {
        HStack(spacing: 5) {
            if git.switching {
                ProgressView().controlSize(.mini).frame(width: 13, height: 13)
            } else {
                Image(systemName: "arrow.triangle.branch").font(.ui(size: 11))
            }
            Text(branchLabel(git))
                .font(.ui(size: 11.5, weight: .medium))
                .lineLimit(1)
                .truncationMode(.middle)
            Image(systemName: "chevron.down").font(.ui(size: 8, weight: .semibold)).opacity(0.6)
        }
        .foregroundStyle(showBranches || hovering ? Color.primary : Color.secondary)
        .padding(.horizontal, 7)
        .frame(height: 24)
        .frame(maxWidth: 190, alignment: .leading)
        .background(showBranches ? Color.primary.opacity(0.09) : (hovering ? Color.hoverFill : .clear),
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    private func branchLabel(_ git: ProjectGit) -> String {
        guard let b = git.branch else { return "…" }
        if !b.hasCommits { return L("\(b.head ?? "main") (no commits)", zh: "\(b.head ?? "main")（无提交）") }
        if let h = b.head { return h }
        return L("\(b.shortOID ?? "") (detached)", zh: "\(b.shortOID ?? "")（分离）")
    }

    private func chipHelp(_ git: ProjectGit) -> String {
        guard let b = git.branch else { return L("Branch", zh: "分支") }
        if let op = git.snapshot?.operation { return L("\(branchLabel(git)) · \(op); can’t switch Branch yet", zh: "\(branchLabel(git)) · \(op)，暂不能切换分支") }
        return (b.head ?? L("Detached HEAD \(b.shortOID ?? "")", zh: "分离 HEAD \(b.shortOID ?? "")")) + L(" · Click to switch Branch", zh: " · 点击切换分支")
    }
}

// MARK: - Branch popover

/// Precomputed row of the branch list (formatting happens once per load, not per render).
struct BranchRowData: Identifiable, Equatable {
    let branch: GitBranch
    let subtitle: String
    let badge: String
    var id: String { branch.id }

    init(_ b: GitBranch) {
        branch = b
        subtitle = [b.subject, GitStyle.relative(b.date)].filter { !$0.isEmpty }.joined(separator: " · ")
        var t = ""
        if !b.isRemote {
            if b.ahead > 0 { t += "↑\(b.ahead)" }
            if b.behind > 0 { t += (t.isEmpty ? "" : " ") + "↓\(b.behind)" }
        }
        badge = t
    }
}

/// Branch list (spec §4.1): filter, local branches (current first), remote branches without a local twin.
/// Lazily laid out; hover is per-row state so moving the mouse never re-renders the whole list.
private struct BranchPopover: View {
    let workspace: Workspace
    let git: ProjectGit
    let dismiss: () -> Void
    @State private var query = ""
    /// Single highlight shared by keyboard and mouse (index into the filtered list).
    @State private var highlighted = 0
    @State private var scrollTarget: String?
    /// Row under the mouse; mapped onto `highlighted` so hover and ↑↓ never show two highlights.
    @State private var hoveredID: String?
    @FocusState private var searchFocused: Bool

    var body: some View {
        let q = query.trimmingCharacters(in: .whitespaces)
        let all = git.branchRows
        let list = q.isEmpty ? all : all.filter { $0.branch.name.localizedCaseInsensitiveContains(q) }
        let localCount = list.prefix { !$0.branch.isRemote }.count
        VStack(spacing: 0) {
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass").font(.ui(size: 12)).foregroundStyle(.tertiary)
                TextField(L("Switch to Branch… (type to filter)", zh: "切换到分支…（输入以筛选）"), text: $query)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 13))
                    .focused($searchFocused)
                    .onSubmit { if list.indices.contains(highlighted) { switchTo(list[highlighted].branch) } }
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        guard !list.isEmpty else { return .handled }
                        highlighted = (highlighted + (press.key == .downArrow ? 1 : -1) + list.count) % list.count
                        scrollTarget = list[highlighted].id
                        return .handled
                    }
                    .onChange(of: query) { highlighted = 0 }
            }
            .padding(.horizontal, 12)
            .frame(height: 38)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        if all.isEmpty {
                            Text(git.branch?.hasCommits == false ? L("No commits yet; no Branches to switch to", zh: "还没有提交，暂无可切换的分支") : L("Loading Branches…", zh: "正在读取分支…"))
                                .font(.ui(size: 12)).foregroundStyle(.tertiary).padding(14)
                        } else if list.isEmpty {
                            Text(L("No Branches matching “\(query)”", zh: "没有匹配“\(query)”的分支")).font(.ui(size: 12)).foregroundStyle(.tertiary).padding(14)
                        }
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, row in
                            if i == 0, localCount > 0 { section(L("Local Branches", zh: "本地分支"), localCount) }
                            if i == localCount { section(L("Remote Branches", zh: "远程分支"), list.count - localCount) }
                            BranchRow(row: row, highlighted: i == highlighted,
                                      onHover: { hoveredID = $0 ? row.id : (hoveredID == row.id ? nil : hoveredID) },
                                      action: { switchTo(row.branch) })
                                .equatable()
                                .id(row.id)
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.top, 2)
                    .padding(.bottom, 6)
                }
                .onChange(of: scrollTarget) { if let id = scrollTarget { proxy.scrollTo(id) } }
            }
            .onChange(of: hoveredID) {
                if let id = hoveredID, let i = list.firstIndex(where: { $0.id == id }) { highlighted = i }
            }
            .frame(height: min(420, CGFloat(max(1, list.count)) * 44 + 60))
            Divider()
            HStack(spacing: 6) {
                Image(systemName: "clock").font(.ui(size: 11))
                Text(git.lastFetch.map { L("Fetched \(GitStyle.relative($0))", zh: "获取于 \(GitStyle.relative($0))") } ?? L("Remotes not fetched yet", zh: "尚未获取远程"))
                Spacer()
                Text(L("↑↓ Select · ↩ Switch", zh: "↑↓ 选择 · ↩ 切换")).foregroundStyle(.quaternary)
            }
            .font(.ui(size: 11))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 12)
            .frame(height: 30)
        }
        .frame(width: 340)
        // The anchor chip lives in a `.tertiary` footer; reset inherited styling so rows aren't greyed out.
        .foregroundStyle(.primary)
        .font(.ui(size: 13))
        .lineLimit(nil)
        .onAppear { searchFocused = true }
    }

    private func section(_ title: String, _ n: Int) -> some View {
        HStack {
            Text(title)
            Spacer()
            Text("\(n)")
        }
        .font(.ui(size: 10.5, weight: .semibold))
        .foregroundStyle(.tertiary)
        .padding(EdgeInsets(top: 10, leading: 10, bottom: 5, trailing: 10))
    }

    private func switchTo(_ b: GitBranch) {
        dismiss()
        guard !b.isCurrent else { return }
        git.requestSwitch(to: b, workspace: workspace)
    }
}

/// One branch row; Equatable so SwiftUI skips rows whose data and highlight did not change.
private struct BranchRow: View, Equatable {
    let row: BranchRowData
    let highlighted: Bool
    let onHover: (Bool) -> Void
    let action: () -> Void

    static func == (a: BranchRow, b: BranchRow) -> Bool { a.row == b.row && a.highlighted == b.highlighted }

    var body: some View {
        let b = row.branch
        HStack(spacing: 8) {
            Image(systemName: "checkmark")
                .font(.ui(size: 11, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .opacity(b.isCurrent ? 1 : 0)
                .frame(width: 14)
            VStack(alignment: .leading, spacing: 2) {
                Text(b.name)
                    .font(.ui(size: 12.5, weight: b.isCurrent ? .semibold : .regular))
                    .foregroundStyle(.primary)
                    .lineLimit(1).truncationMode(.middle)
                if !row.subtitle.isEmpty {
                    Text(row.subtitle)
                        .font(.ui(size: 10.5)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                }
            }
            Spacer(minLength: 4)
            if b.isRemote {
                Text(L("Remote", zh: "远程"))
                    .font(.ui(size: 10)).foregroundStyle(.tertiary)
                    .padding(.horizontal, 4)
                    .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.primary.opacity(0.15)))
            } else if !row.badge.isEmpty {
                Text(row.badge).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .frame(height: 40)
        .background(highlighted ? Color.selectionFill : .clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
        .padding(.vertical, 2)
        .onHover(perform: onHover)
        .onTapGesture(perform: action)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - 有未提交变更 dialog

/// Spec §4.3: 带着变更切换 (default) / 储藏变更后切换 / 取消.
struct SwitchBranchDialog: View {
    let workspace: Workspace
    let git: ProjectGit
    let pending: PendingSwitch
    @State private var stash = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let target = pending.branch.isRemote ? pending.branch.localName : pending.branch.name
        VStack(alignment: .leading, spacing: 12) {
            Label {
                Text(L("Switch to “\(target)”?", zh: "切换到「\(target)」？")).font(.ui(size: 14, weight: .semibold))
            } icon: {
                Image(systemName: "exclamationmark.triangle").foregroundStyle(GitStyle.modified)
            }
            Text(L("The working tree has **\(pending.dirtyCount)** uncommitted changes. Switching Branches affects the entire repository `\(ProjectStyle.abbreviated(git.repo?.root.path ?? ""))`.", zh: "工作区有 **\(pending.dirtyCount)** 个未提交的变更。切换分支会影响整个仓库 `\(ProjectStyle.abbreviated(git.repo?.root.path ?? ""))`。"))
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 2) {
                ForEach(Array(pending.dirty.enumerated()), id: \.offset) { _, d in
                    Text("\(d.kind.rawValue) \(d.path)").lineLimit(1).truncationMode(.middle)
                }
                if pending.dirtyCount > pending.dirty.count {
                    Text(L("… and \(pending.dirtyCount - pending.dirty.count) more files", zh: "… 以及另外 \(pending.dirtyCount - pending.dirty.count) 个文件")).foregroundStyle(.tertiary)
                }
            }
            .font(.system(size: 11.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8))
            option(false, title: L("Carry Changes and Switch", zh: "带着变更切换"),
                   detail: L("Changes stay in the working tree and come with you to the new Branch. If they conflict with the target Branch, Git will refuse the switch and leave files unchanged.", zh: "变更保留在工作区，随你来到新分支。若与目标分支冲突，Git 会拒绝切换，不会改动任何文件。"))
            option(true, title: L("Stash Changes and Switch", zh: "储藏变更后切换"),
                   detail: L("Runs git stash first (including untracked files), so the working tree is clean after the switch. Restore later on the original Branch with git stash pop.", zh: "先执行 git stash（含未跟踪文件），切换后工作区干净。之后可在原分支用 git stash pop 取回。"))
            HStack {
                Spacer()
                Button(L("Cancel", zh: "取消")) { git.pendingSwitch = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Switch", zh: "切换")) {
                    let p = pending
                    dismiss()
                    Task { await git.performSwitch(to: p.branch, stash: stash, carried: stash ? 0 : p.dirtyCount, workspace: workspace) }
                }
                .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
        }
        .padding(20)
        .frame(width: 440)
    }

    private func option(_ value: Bool, title: String, detail: String) -> some View {
        let on = stash == value
        return HStack(alignment: .top, spacing: 10) {
            Image(systemName: on ? "largecircle.fill.circle" : "circle")
                .font(.ui(size: 14))
                .foregroundStyle(on ? Color.accentColor : .secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(size: 12.5, weight: .semibold))
                Text(detail).font(.ui(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(on ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: 9))
        .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? Color.accentColor : Color.primary.opacity(0.15)))
        .contentShape(Rectangle())
        .onTapGesture { stash = value }
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}
