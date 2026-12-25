import SwiftUI
import AppKit
import KingServices
import FileOneCore

// MARK: - Conversation page (spec/v7/14-agents.md §7.1)

/// A conversation in the main area: title with 「来自 xx ↗」, the transcript in one centred column, the input
/// fixed at the bottom. Running conversations keep running when the page is left.
struct AgentThreadView: View {
    let workspace: Workspace
    @Bindable var assistant: AIAssistant
    @Bindable var conversation: AgentConversation
    @State private var renaming = false
    @State private var newTitle = ""
    @State private var diffPath: String?
    @State private var inputHeight: CGFloat = 80
    @Environment(\.kingColors) private var colors

    static let columnWidth: CGFloat = 700

    var body: some View {
        ZStack(alignment: .bottom) {
            VStack(spacing: 0) {
                titleRow
                AITranscript(conversation: conversation, maxWidth: Self.columnWidth, horizontalPadding: 28,
                             bottomPadding: inputHeight + 40, onDiff: { diffPath = $0 })
            }
            AgentPageInput(assistant: assistant, conversation: conversation, style: .page, width: Self.columnWidth)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inputHeight = $0 }
        }
        .overlay {
            if let diffPath {
                AIDiffView(conversation: conversation, path: diffPath, zoom: 1) { self.diffPath = nil }
            }
        }
        .background(colors.win)
        .onAppear { assistant.markRead(conversation.id) }
        .onChange(of: conversation.unread) { _, u in if u { assistant.markRead(conversation.id) } }
    }

    private var titleRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            if renaming {
                TextField(L("Title", zh: "标题"), text: $newTitle)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 18, weight: .semibold))
                    .onSubmit { assistant.rename(conversation.id, to: newTitle); renaming = false }
                    .onExitCommand { renaming = false }
            } else {
                Text(conversation.displayTitle)
                    .font(.ui(size: 18, weight: .semibold))
                    .lineLimit(1)
                    .onTapGesture(count: 2) { startRename() }
                    .contextMenu { menuItems }
            }
            if conversation.anchor.kind != .none {
                AgentAnchorLink(workspace: workspace, assistant: assistant, conversation: conversation)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: Self.columnWidth, alignment: .leading)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 28)
        .padding(.top, 22)
        .padding(.bottom, 4)
    }

    @ViewBuilder private var menuItems: some View {
        Button(L("Rename", zh: "重命名")) { startRename() }
        if conversation.isBusy { Button(L("Stop", zh: "停止")) { conversation.stop() } }
        Divider()
        Button(L("Delete", zh: "删除"), role: .destructive) { AgentActions.delete(conversation.id) }
    }

    private func startRename() {
        newTitle = conversation.displayTitle
        renaming = true
    }
}

/// 「来自 13-ai.md ↗」: back to the place, continuing in the dock (spec §9.3). Struck through when gone.
struct AgentAnchorLink: View {
    let workspace: Workspace
    let assistant: AIAssistant
    let conversation: AgentConversation
    @State private var hovering = false
    @Environment(\.kingColors) private var colors

    var body: some View {
        let gone = workspace.location(for: conversation.anchor) == nil
        Button {
            if gone {
                workspace.errorMessage = L("“\(conversation.anchor.name)” is no longer in its original location.", zh: "「\(conversation.anchor.name)」已不在原来的位置。")
            } else {
                assistant.continueInPlace(conversation)
            }
        } label: {
            HStack(spacing: 3) {
                Text(L("From", zh: "来自")).foregroundStyle(.tertiary)
                Text(conversation.anchor.name)
                    .strikethrough(gone)
                    .foregroundStyle(gone ? AnyShapeStyle(.tertiary) : AnyShapeStyle(colors.accent))
                if !gone { Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .semibold)).foregroundStyle(colors.accent) }
            }
            .font(.ui(size: 12.5))
            .underline(hovering && !gone)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(gone ? L("Original location no longer exists", zh: "原位置已不存在") : L("Continue at original location", zh: "回到原位置继续"))
    }
}

/// The page input: same as the dock's, in a card fixed at the bottom of the column.
struct AgentPageInput: View {
    @Bindable var assistant: AIAssistant
    @Bindable var conversation: AgentConversation
    let style: AIInputBar.Style
    let width: CGFloat
    @Environment(\.kingColors) private var colors

    var body: some View {
        AIInputBar(assistant: assistant, conversation: conversation, style: style)
            .background(colors.paper, in: RoundedRectangle(cornerRadius: AIComposer.radius, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: AIComposer.radius, style: .continuous).strokeBorder(Color.primary.opacity(0.11)))
            .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
            .frame(maxWidth: width)
            .padding(.horizontal, 28)
            .padding(.bottom, style == .hero ? 0 : 16)
            .background {
                if style == .page {
                    LinearGradient(colors: [colors.win.opacity(0), colors.win], startPoint: .top, endPoint: .center)
                        .padding(.top, -24)
                        .allowsHitTesting(false)
                }
            }
    }
}

/// 「改了 2 个文件 +31 −18 · 查看改动」; expands into the file list with 差异 / 打开.
struct AIChangesLine: View {
    let conversation: AgentConversation
    let onDiff: (String) -> Void
    @State private var open = false
    @Environment(\.kingColors) private var colors

    var body: some View {
        let changes = conversation.changes
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text(changes.count == 1 ? L("Changed \(URL(fileURLWithPath: changes[0].path).lastPathComponent)", zh: "改了 \(URL(fileURLWithPath: changes[0].path).lastPathComponent)") : L("Changed \(changes.count) files", zh: "改了 \(changes.count) 个文件"))
                    .foregroundStyle(.secondary)
                AIChangeStat(added: changes.reduce(0) { $0 + $1.added }, deleted: changes.reduce(0) { $0 + $1.deleted })
                Spacer(minLength: 8)
                Button(open ? L("Collapse", zh: "收起") : L("View Changes", zh: "查看改动")) { withAnimation(.easeOut(duration: 0.15)) { open.toggle() } }
                    .buttonStyle(.link)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            if open {
                ForEach(changes, id: \.path) { c in
                    HStack(spacing: 8) {
                        Text(AIToolRow.abbreviate(c.path)).font(.system(size: 11.5, design: .monospaced))
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        Spacer(minLength: 8)
                        if c.hasLineDiff { AIChangeStat(added: c.added, deleted: c.deleted) }
                        if conversation.diffs[c.path] != nil {
                            Button(L("Diff", zh: "差异")) { onDiff(c.path) }.buttonStyle(.link)
                        }
                        Button(L("Open", zh: "打开")) { Workspace.shared.open(URL(fileURLWithPath: c.path)) }.buttonStyle(.link)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 30)
                    .overlay(alignment: .top) { Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1) }
                }
            }
        }
        .font(.ui(size: 12))
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

// MARK: - New conversation (spec §7.2)

/// 「想做点什么？」 and one input. The first message turns the page into the conversation page.
struct AgentNewView: View {
    @Bindable var assistant: AIAssistant
    @State private var conversation: AgentConversation?
    @Environment(\.kingColors) private var colors

    var body: some View {
        VStack(spacing: 22) {
            Spacer(minLength: 0)
            Text(L("What would you like to do?", zh: "想做点什么？")).font(.ui(size: 24, weight: .semibold))
            if let conversation {
                AgentPageInput(assistant: assistant, conversation: conversation, style: .hero, width: 640)
            }
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colors.win)
        .onAppear {
            assistant.detectIfNeeded()
            conversation = assistant.newPageConversation()
        }
    }
}

// MARK: - All conversations (spec §6.1)

struct AgentListView: View {
    let workspace: Workspace
    @Bindable var assistant: AIAssistant
    @State private var query = ""
    @State private var hits: Set<UUID>?
    @State private var selection: Set<UUID> = []
    @Environment(\.kingColors) private var colors

    var body: some View {
        let rows = filtered
        let startOfDay = Calendar.current.startOfDay(for: Date())
        let today = rows.filter { $0.updated >= startOfDay || $0.status == .running }
        let earlier = rows.filter { !($0.updated >= startOfDay || $0.status == .running) }
        ScrollView {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 12) {
                    Text("Agents").font(.ui(size: 22, weight: .semibold))
                    Spacer()
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass").font(.system(size: 11)).foregroundStyle(.tertiary)
                        TextField(L("Search", zh: "搜索"), text: $query).textFieldStyle(.plain).font(.ui(size: 12.5))
                    }
                    .padding(.horizontal, 10)
                    .frame(width: 220, height: 28)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                }
                .padding(.horizontal, AgentListRow.inset)
                .padding(.bottom, 10)
                if rows.isEmpty {
                    Text(query.isEmpty ? L("No conversations yet", zh: "还没有对话") : L("No matching conversations", zh: "没有匹配的对话"))
                        .font(.ui(size: 13)).foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                }
                section(L("Today", zh: "今天"), today)
                section(L("Earlier", zh: "更早"), earlier)
            }
            .frame(maxWidth: 760)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 28)
            .padding(.vertical, 22)
        }
        .background(colors.win)
        .task(id: query) { await search() }
        .onDeleteCommand { for id in selection { AgentActions.delete(id, confirm: selection.count == 1) }; selection = [] }
    }

    @ViewBuilder private func section(_ title: String, _ rows: [AgentSummary]) -> some View {
        if !rows.isEmpty {
            Text(title).font(.ui(size: 11, weight: .semibold)).foregroundStyle(.tertiary)
                .padding(.horizontal, AgentListRow.inset).padding(.top, 14).padding(.bottom, 4)
            ForEach(rows) { s in
                AgentListRow(summary: s, gone: s.anchor.kind != .none && workspace.location(for: s.anchor) == nil,
                             selected: selection.contains(s.id))
                    .onTapGesture {
                        if NSEvent.modifierFlags.contains(.command) {
                            if selection.contains(s.id) { selection.remove(s.id) } else { selection.insert(s.id) }
                        } else {
                            workspace.go(.agent(s.id))
                        }
                    }
                    .contextMenu { AgentActions.menu(s) }
            }
        }
    }

    private var filtered: [AgentSummary] {
        guard let hits else { return assistant.summaries }
        return assistant.summaries.filter { hits.contains($0.id) }
    }

    private func search() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { hits = nil; return }
        try? await Task.sleep(nanoseconds: 200_000_000)
        guard !Task.isCancelled else { return }
        let store = assistant.store
        let ids = assistant.summaries.map(\.id)
        hits = await Task.detached(priority: .userInitiated) { store.search(q, in: ids) }.value
    }
}

struct AgentListRow: View {
    let summary: AgentSummary
    let gone: Bool
    let selected: Bool
    @State private var hovering = false
    @Environment(\.kingColors) private var colors

    /// Shared left/right inset so the page title, section labels and row icons start on one edge.
    static let inset: CGFloat = 10

    var body: some View {
        HStack(spacing: 8) {
            AgentRowIcon(summary: summary, selected: selected)
            Text(summary.title).font(.ui(size: 13)).lineLimit(1)
            Spacer(minLength: 12)
            if summary.anchor.kind != .none {
                HStack(spacing: 4) {
                    Image(systemName: AgentListRow.anchorSymbol(summary.anchor.kind))
                        .font(.system(size: 10))
                    Text(summary.anchor.name).strikethrough(gone).lineLimit(1)
                }
                .font(.ui(size: 12)).foregroundStyle(.tertiary)
            }
            ZStack(alignment: .trailing) {
                Text(summary.status == .running ? L("In Progress", zh: "进行中") : AgentListRow.time(summary.updated))
                    .font(.ui(size: 12)).foregroundStyle(.tertiary)
                    .opacity(hovering ? 0 : 1)
                if hovering { AgentRowActions(summary: summary) }
            }
            .frame(width: 72, alignment: .trailing)
        }
        .padding(.horizontal, Self.inset)
        .frame(height: 36)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selected ? colors.selection : hovering ? Color.primary.opacity(0.05) : .clear))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
    }

    static func anchorSymbol(_ kind: AgentAnchor.Kind) -> String {
        switch kind {
        case .document: "doc.text"
        case .folder: "folder"
        case .project: "shippingbox"
        case .webPage: "globe"
        case .smart: "clock"
        case .none: "bubble.left"
        }
    }

    static func time(_ d: Date) -> String {
        if Calendar.current.isDateInToday(d) { return d.formatted(date: .omitted, time: .shortened) }
        if Calendar.current.isDateInYesterday(d) { return L("Yesterday", zh: "昨天") }
        if d > Date().addingTimeInterval(-6 * 86400) { return d.formatted(.dateTime.weekday(.abbreviated)) }
        return d.formatted(.dateTime.month(.twoDigits).day(.twoDigits))
    }
}

/// The three marks (spec §4.1): spinner (running), blue dot (new result), red dot (failed / interrupted).
struct AgentStatusMark: View {
    let summary: AgentSummary
    @Environment(\.kingColors) private var colors

    var body: some View {
        Group {
            if summary.status == .running {
                ProgressView().controlSize(.mini)
            } else if summary.status == .failed || summary.status == .interrupted {
                Circle().fill(Color.red.opacity(0.85)).frame(width: 7, height: 7)
            } else if summary.unread {
                Circle().fill(colors.accent).frame(width: 7, height: 7)
            } else {
                Color.clear.frame(width: 7, height: 7)
            }
        }
        .accessibilityLabel(summary.status == .running ? L("Running", zh: "执行中") : summary.unread ? L("New results", zh: "有新结果") : summary.status == .idle ? "" : L("Error", zh: "出错"))
    }
}

// MARK: - Sidebar (spec §6)

struct AgentSidebarRow: View {
    let workspace: Workspace
    let summary: AgentSummary

    var body: some View {
        let isOn: Bool = { if case .agent(summary.id) = workspace.location { return true }; return false }()
        SidebarRow(isSelected: isOn) {
            workspace.go(.agent(summary.id))
        } content: { hovering in
            AgentRowIcon(summary: summary, selected: isOn)
            Text(summary.title).font(.ui(size: 13.5)).lineLimit(1)
            Spacer(minLength: 0)
            if hovering {
                SidebarRowMenu(symbol: "ellipsis", help: L("More", zh: "更多")) { AgentActions.menu(summary) }
            } else if summary.status != .running {
                Text(AgentListRow.time(summary.updated))
                    .font(.ui(size: 11).monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
            }
        }
        .hoverTip(summary.anchor.kind == .none ? summary.title : L("\(summary.title)\nFrom \(summary.anchor.name)", zh: "\(summary.title)\n来自 \(summary.anchor.name)"))
        .contextMenu { AgentActions.menu(summary) }
    }
}

/// Leading 18 pt icon for a conversation row: the status mark while running / unread / failed,
/// otherwise a chat bubble, so rows line up with the rest of the sidebar.
struct AgentRowIcon: View {
    let summary: AgentSummary
    var selected = false

    var body: some View {
        Group {
            if summary.status == .running || summary.unread || summary.status == .failed || summary.status == .interrupted {
                AgentStatusMark(summary: summary)
            } else {
                Image(systemName: "bubble.left")
                    .font(.ui(size: 12))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
            }
        }
        .frame(width: 18)
    }
}

/// Hover actions on a conversation row: 重命名, 停止 (while running), 删除, and 「…」 for the rest.
struct AgentRowActions: View {
    let summary: AgentSummary

    var body: some View {
        HStack(spacing: 0) {
            if summary.status == .running {
                SidebarRowButton(symbol: "stop.fill", help: L("Stop", zh: "停止")) { AIAssistant.shared.stopConversation(summary.id) }
            } else {
                SidebarRowButton(symbol: "pencil", help: L("Rename", zh: "重命名")) { AgentActions.rename(summary) }
            }
            SidebarRowButton(symbol: "trash", help: L("Delete", zh: "删除")) { AgentActions.delete(summary.id) }
            SidebarRowMenu(symbol: "ellipsis", help: L("More", zh: "更多")) { AgentActions.menu(summary) }
        }
    }
}

/// Rename / stop / delete, shared by the sidebar, the list and the page.
@MainActor
enum AgentActions {
    @ViewBuilder static func menu(_ s: AgentSummary) -> some View {
        Button(L("Rename…", zh: "重命名…")) { rename(s) }
        if s.status == .running { Button(L("Stop", zh: "停止")) { AIAssistant.shared.stopConversation(s.id) } }
        if s.anchor.kind != .none, Workspace.shared.location(for: s.anchor) != nil {
            Button(L("Go to origin", zh: "前往发起位置")) {
                if let c = AIAssistant.shared.conversation(s.id) { AIAssistant.shared.continueInPlace(c) }
            }
        }
        Divider()
        Button(L("Delete", zh: "删除"), role: .destructive) { delete(s.id) }
    }

    static func rename(_ s: AgentSummary) {
        let alert = NSAlert()
        alert.messageText = L("Rename Conversation", zh: "重命名对话")
        let field = NSTextField(string: s.title)
        field.frame = NSRect(x: 0, y: 0, width: 280, height: 24)
        alert.accessoryView = field
        alert.addButton(withTitle: L("OK", zh: "好"))
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        alert.window.initialFirstResponder = field
        if alert.runModal() == .alertFirstButtonReturn { AIAssistant.shared.rename(s.id, to: field.stringValue) }
    }

    static func delete(_ id: UUID, confirm: Bool = true) {
        let title = AIAssistant.shared.store.summary(id)?.title ?? L("Chat", zh: "对话")
        if confirm, !Dialogs.confirm(L("Delete “\(title)”?", zh: "删除「\(title)」？"), info: L("The conversation and pasted attachments will be deleted.", zh: "对话记录和粘贴的附件会一起删除。"), ok: L("Delete", zh: "删除")) { return }
        AIAssistant.shared.delete(id)
    }
}

// MARK: - Toast (spec §4.1)

/// 「✓ 标题 · 查看」 at the top right for 4 s after a background turn ends.
struct AgentToastView: View {
    let workspace: Workspace
    @Bindable var assistant: AIAssistant
    @Environment(\.kingColors) private var colors

    var body: some View {
        if let t = assistant.toast {
            HStack(spacing: 10) {
                Image(systemName: t.failed ? "exclamationmark" : "checkmark")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(t.failed ? Color.red : Color.green)
                Text(t.title).font(.ui(size: 12.5)).lineLimit(1)
                Button(L("View", zh: "查看")) {
                    assistant.dismissToast()
                    workspace.go(.agent(t.conversation))
                }
                .buttonStyle(.link)
                .font(.ui(size: 12.5, weight: .medium))
            }
            .padding(.horizontal, 12)
            .frame(height: 36)
            .background(colors.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.1)))
            .shadow(color: .black.opacity(0.12), radius: 14, y: 4)
            .frame(maxWidth: 380)
            .transition(.move(edge: .top).combined(with: .opacity))
            .id(t.id)
        }
    }
}

// MARK: - Inspector (spec §7.1)

/// Task info for the conversation page: status, place, working directory, CLI, files.
struct AgentInspector: View {
    let workspace: Workspace
    let conversation: AgentConversation

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                InspectorHeading(L("Task", zh: "任务"), top: 14)
                row(L("Status", zh: "状态"), status)
                if conversation.anchor.kind != .none { row(L("Origin", zh: "发起位置"), conversation.anchor.name) }
                if conversation.agent != .api, let cwd = conversation.cwd { row(L("Working Directory", zh: "工作目录"), AIToolRow.abbreviate(cwd.path)) }
                row(L("AI Service", zh: "AI 服务"), conversation.agent.title)
                row(L("Create", zh: "创建"), conversation.created.formatted(date: .abbreviated, time: .shortened))
                if !conversation.changes.isEmpty {
                    InspectorHeading(L("Changed Files", zh: "改动的文件"))
                    ForEach(conversation.changes, id: \.path) { c in
                        Button { workspace.open(URL(fileURLWithPath: c.path)) } label: {
                            HStack(spacing: 6) {
                                Text(URL(fileURLWithPath: c.path).lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 4)
                                if c.hasLineDiff { AIChangeStat(added: c.added, deleted: c.deleted) }
                            }
                            .font(.ui(size: 12))
                            .frame(height: 24)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .hoverTip(AIToolRow.abbreviate(c.path))
                    }
                }
                if conversation.anchor.kind != .none, workspace.location(for: conversation.anchor) != nil {
                    Button(L("Continue at original location", zh: "在原位置继续")) { AIAssistant.shared.continueInPlace(conversation) }
                        .controlSize(.regular)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 16)
                }
            }
            .padding(.horizontal, 14)
            .padding(.bottom, 16)
        }
    }

    private var status: String {
        if conversation.isBusy { return L("Running", zh: "执行中") }
        switch conversation.status {
        case .failed: return L("Failed", zh: "失败")
        case .interrupted: return L("Interrupted", zh: "已中断")
        default: return L("Idle", zh: "空闲")
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(k).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(v).multilineTextAlignment(.trailing).lineLimit(2).truncationMode(.middle)
        }
        .font(.ui(size: 12))
        .padding(.vertical, 3)
    }
}
