import SwiftUI
import AppKit
import FileOneCore
import KingServices

/// The output part of the dock (spec/v7/14-agents.md §4.2): a grabber centred on the top edge, a one-line
/// summary on the left, two groups of 26 pt icon buttons on the right, then the conversation.
struct AIOutputSection: View {
    @Bindable var assistant: AIAssistant
    @Bindable var conversation: AgentConversation
    /// Tallest the section may get (room left above the input).
    let maxHeight: CGFloat
    /// Height of the main area; fractions are relative to it.
    let availableHeight: CGFloat
    @State private var dragStart: CGFloat?
    @State private var dragHeight: CGFloat?
    @State private var grabHover = false

    static let minHeight: CGFloat = 140
    static let headerHeight: CGFloat = 44

    private var restingHeight: CGFloat {
        min(maxHeight, max(Self.minHeight, availableHeight * assistant.currentFraction))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
            AITranscript(conversation: conversation)
        }
        .overlay(alignment: .top) { grabber }
        .frame(height: dragHeight ?? restingHeight)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            AISummaryLabel(conversation: conversation) { assistant.diffVisible.toggle() }
                .frame(maxWidth: .infinity, alignment: .leading)
            actions
        }
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .padding(.top, 9)
        .frame(height: Self.headerHeight)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            AIIconButton(symbol: "plus.forwardslash.minus", help: assistant.diffVisible ? L("Close diff", zh: "关闭差异") : L("View Diff", zh: "查看差异"),
                         isOn: assistant.diffVisible, disabled: conversation.primaryDiffPath == nil) {
                assistant.diffVisible.toggle()
            }
            AIHistoryMenu(assistant: assistant, conversation: conversation)
            AIIconButton(symbol: "square.and.pencil", help: L("New Chat", zh: "新对话"), disabled: conversation.isBlank) {
                assistant.newDockConversation()
            }
            AIIconButton(symbol: "arrow.up.forward.square", help: L("Open in Agents", zh: "在 Agents 中打开"), disabled: conversation.isBlank) {
                assistant.close()
                Workspace.shared.go(.agent(conversation.id))
            }
            Rectangle().fill(Color.primary.opacity(0.14)).frame(width: 1, height: 14).padding(.horizontal, 4)
            AIIconButton(symbol: assistant.panelLarge ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         help: assistant.panelLarge ? L("Restore height", zh: "恢复高度") : L("Taller", zh: "更高")) { toggleLarge() }
            AIIconButton(symbol: "chevron.down", help: L("Collapse", zh: "收起")) {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelExpanded = false }
            }
        }
        .fixedSize()
    }

    // MARK: Grabber

    /// A 36×4 pt bar 8 pt below the top edge (hit area 120×16 pt). Drag to resize (snaps closed when dragged
    /// low, to the tall size when dragged high); double-click toggles the tall size.
    private var grabber: some View {
        let active = dragHeight != nil || grabHover
        return Capsule()
            .fill(Color.primary.opacity(dragHeight != nil ? 0.38 : grabHover ? 0.3 : 0.18))
            .frame(width: active ? 44 : 36, height: 4)
            .padding(.top, 8)
            .frame(width: 120, height: 16, alignment: .top)
            .contentShape(Rectangle())
            .pointerStyle(dragHeight == nil ? .grabIdle : .grabActive)
            .onHover { grabHover = $0 }
            .animation(.easeOut(duration: 0.12), value: active)
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        let start = dragStart ?? restingHeight
                        if dragStart == nil { dragStart = start }
                        dragHeight = min(max(start - v.translation.height, 60), maxHeight)
                    }
                    .onEnded { v in
                        let start = dragStart ?? restingHeight
                        let projected = start - v.predictedEndTranslation.height
                        let h = dragHeight ?? restingHeight
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) {
                            if projected < availableHeight * 0.12 || h < 90 {
                                assistant.panelExpanded = false
                            } else if projected > min(availableHeight * 0.86, maxHeight - 8) {
                                assistant.panelLarge = true
                            } else {
                                assistant.panelLarge = false
                                let f = Double(h / max(availableHeight, 1))
                                assistant.panelFraction = min(max(f, AIAssistant.fractionRange.lowerBound), AIAssistant.fractionRange.upperBound)
                            }
                            dragHeight = nil
                        }
                        dragStart = nil
                    }
            )
            .simultaneousGesture(TapGesture(count: 2).onEnded { toggleLarge() })
            .hoverTip(L("Drag to resize, double-click for taller", zh: "拖动调整高度，双击切换更高"))
            .accessibilityElement()
            .accessibilityLabel(L("Resize AI output", zh: "调整 AI 输出高度"))
            .accessibilityAdjustableAction { dir in
                let step = dir == .increment ? 0.1 : -0.1
                assistant.panelLarge = false
                assistant.panelFraction = min(max(assistant.panelFraction + step, AIAssistant.fractionRange.lowerBound),
                                              AIAssistant.fractionRange.upperBound)
            }
    }

    private func toggleLarge() {
        withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelLarge.toggle() }
    }
}

/// The one-line summary (spec §4.2): what is running, what changed, or the title.
struct AISummaryLabel: View {
    let conversation: AgentConversation
    var showDiff: (() -> Void)?

    var body: some View {
        HStack(spacing: 6) {
            switch conversation.summary {
            case .working(let verb, let target):
                ProgressView().controlSize(.mini)
                Text(L("\(verb)…", zh: "正在\(verb)")).foregroundStyle(.secondary)
                if let target { Text(target).fontWeight(.medium).lineLimit(1).truncationMode(.middle) }
            case .changed(let name, let added, let deleted, let lineDiff):
                Text(L("Modified", zh: "已修改")).foregroundStyle(.secondary)
                Text(name).fontWeight(.medium).lineLimit(1).truncationMode(.middle)
                if lineDiff { AIChangeStat(added: added, deleted: deleted) }
            case .changedMany(let count, let added, let deleted):
                Text(L("Changed \(count) files", zh: "改了 \(count) 个文件")).foregroundStyle(.secondary)
                AIChangeStat(added: added, deleted: deleted)
            case .title(let t):
                Text(t).foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
            }
        }
        .font(.ui(size: 12.5))
        .contentShape(Rectangle())
        .onTapGesture { if conversation.primaryDiffPath != nil { showDiff?() } }
    }
}

struct AIChangeStat: View {
    let added: Int
    let deleted: Int
    var body: some View {
        HStack(spacing: 5) {
            Text("+\(added)").foregroundStyle(GitStyle.added)
            Text("−\(deleted)").foregroundStyle(GitStyle.deleted)
        }
        .font(.system(size: 11.5, weight: .semibold, design: .monospaced))
    }
}

/// History: conversations started here first, then the most recent elsewhere, then 「全部…」.
struct AIHistoryMenu: View {
    let assistant: AIAssistant
    let conversation: AgentConversation
    @State private var hovering = false

    var body: some View {
        let key = conversation.anchor.placeKey
        let here = assistant.summaries.filter { $0.anchor.placeKey == key && $0.id != conversation.id }.prefix(10)
        let other = assistant.summaries.filter { $0.anchor.placeKey != key }.prefix(8)
        Menu {
            if !here.isEmpty {
                Section(L("Here", zh: "此处")) { ForEach(Array(here)) { row($0) } }
            }
            if !other.isEmpty {
                Section(L("Recents", zh: "最近")) { ForEach(Array(other)) { row($0) } }
            }
            if here.isEmpty && other.isEmpty { Text(L("No conversations", zh: "暂无对话")) }
            Divider()
            Button(L("All…", zh: "全部…")) { assistant.close(); Workspace.shared.go(.agents) }
        } label: {
            AIIconLabel(symbol: "clock.arrow.circlepath", hovering: hovering)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .hoverTip(L("History", zh: "历史"))
    }

    private func row(_ s: AgentSummary) -> some View {
        Button { assistant.openFromHistory(s.id) } label: {
            Text("\(s.title)\n\(s.anchor.name.isEmpty ? "未引用" : s.anchor.name) · \(s.updated.formatted(.relative(presentation: .named)))")
        }
    }
}

/// The conversation. Only the item being streamed redraws (items are equatable views); the scroll view
/// stays pinned to the bottom as content grows.
struct AITranscript: View {
    let conversation: AgentConversation
    var maxWidth: CGFloat = .infinity
    var horizontalPadding: CGFloat = 18
    var bottomPadding: CGFloat = 14
    /// Conversation page: the 「改了 N 个文件 · 查看改动」 line under the last reply.
    var onDiff: ((String) -> Void)?

    var body: some View {
        let items = conversation.items
        let live = conversation.isBusy
        let lastID = items.last?.id
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(items) { item in
                    AIItemView(item: item, live: live && item.id == lastID).equatable()
                }
                if live { AIWorkingIndicator(phase: conversation.phase) }
                if !live, let onDiff, !conversation.changes.isEmpty {
                    AIChangesLine(conversation: conversation, onDiff: onDiff)
                }
                if !live, conversation.status == .interrupted {
                    Button(L("Continue", zh: "继续")) { conversation.resumeInterrupted() }
                        .controlSize(.small)
                }
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .frame(maxWidth: .infinity)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 10)
            .padding(.bottom, bottomPadding)
        }
        .defaultScrollAnchor(.bottom)
        .defaultScrollAnchor(.bottom, for: .sizeChanges)
        .overlay {
            if items.isEmpty && !live { AIEmptyTranscript() }
        }
    }
}

/// Shown when the panel is opened before anything was asked.
struct AIEmptyTranscript: View {
    var body: some View {
        Text(L("How can I help?", zh: "有什么可以帮你？")).font(.ui(size: 13)).foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
    }
}

// MARK: - Items

struct AIItemView: View, Equatable {
    let item: AIItem
    /// Still streaming: skip text selection (costly to keep in sync with changing text).
    let live: Bool
    @State private var thoughtOpen = false
    @Environment(\.kingColors) private var colors

    static func == (a: AIItemView, b: AIItemView) -> Bool { a.item == b.item && a.live == b.live }

    var body: some View {
        switch item.kind {
        case .user(let meta):
            VStack(alignment: .trailing, spacing: 6) {
                if !item.attachments.isEmpty {
                    HStack(spacing: 6) {
                        ForEach(item.attachments) { AIAttachmentTile(attachment: $0, compact: true) }
                    }
                }
                if !item.references.isEmpty {
                    HStack(spacing: 6) { ForEach(item.references, id: \.self) { AIReferenceChip(anchor: $0) } }
                }
                if !item.text.isEmpty {
                    Text(item.text)
                        .font(.ui(size: 13))
                        .textSelection(.enabled)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 8)
                        .background(colors.accent.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .hoverTip(meta)
                }
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.leading, 60)
            .padding(.top, 4)
        case .assistant:
            AIMarkdownText(text: item.text, selectable: !live).equatable()
        case .thought:
            DisclosureGroup(isExpanded: $thoughtOpen) {
                Text(item.text).font(.ui(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(live ? L("Thinking…", zh: "思考中…") : L("Think", zh: "思考")).font(.ui(size: 12)).foregroundStyle(.tertiary)
            }
        case .tool(let call):
            AIToolRow(call: call)
        case .notice(let isError):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if isError { Image(systemName: "exclamationmark.circle") }
                Text(item.text).textSelection(.enabled)
            }
            .font(.ui(size: 12))
            .foregroundStyle(isError ? Color.orange : Color.secondary)
        case .backup(let file, let backup):
            HStack(spacing: 4) {
                Text(item.text).foregroundStyle(.secondary)
                Text("·").foregroundStyle(.tertiary)
                Button(L("Restore", zh: "恢复")) {
                    Workspace.shared.restoreOverwrittenDraft(file: URL(fileURLWithPath: file), backup: URL(fileURLWithPath: backup))
                }
                .buttonStyle(.link)
            }
            .font(.ui(size: 12))
        }
    }
}

/// A tool call as one line of light text: `✓ 编辑 14-agents.md`.
struct AIToolRow: View {
    let call: ACPToolCall

    var body: some View {
        HStack(spacing: 7) {
            status.frame(width: 12)
            Text(verb)
            if let target {
                Text(target).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.ui(size: 12))
        .foregroundStyle(.secondary)
        .hoverTip(call.paths.map(Self.abbreviate).joined(separator: "\n"))
    }

    @ViewBuilder private var status: some View {
        switch call.status {
        case "completed": Image(systemName: "checkmark").foregroundStyle(.green).font(.system(size: 10, weight: .bold))
        case "failed": Image(systemName: "xmark").foregroundStyle(.red).font(.system(size: 10, weight: .bold))
        default: ProgressView().controlSize(.mini)
        }
    }

    private var verb: String {
        if call.status == "failed" { return Self.doing(call) + L("Failed", zh: "失败") }
        return Self.doing(call)
    }

    static func doing(_ call: ACPToolCall) -> String {
        switch call.kind {
        case "read": return L("Read", zh: "读取")
        case "edit": return L("Edit", zh: "编辑")
        case "delete": return L("Delete", zh: "删除")
        case "move": return L("Move", zh: "移动")
        case "search": return L("Search", zh: "搜索")
        case "execute": return L("Run", zh: "执行")
        case "fetch": return L("Fetch", zh: "获取")
        case "think": return L("Think", zh: "思考")
        default: return call.title ?? L("Tool", zh: "工具")
        }
    }

    private var target: String? {
        if call.paths.count > 1 { return L("\(URL(fileURLWithPath: call.paths[0]).lastPathComponent) · \(call.paths.count) files", zh: "\(URL(fileURLWithPath: call.paths[0]).lastPathComponent) 等 \(call.paths.count) 个文件") }
        if let p = call.paths.first { return URL(fileURLWithPath: p).lastPathComponent }
        guard call.kind != nil, let t = call.title, !t.isEmpty else { return nil }
        return t
    }

    static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

struct AIWorkingIndicator: View {
    let phase: AgentConversation.Phase
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(phase == .queued ? L("Queued…", zh: "排队中…") : phase == .connecting ? L("Connecting…", zh: "正在连接…") : phase == .cancelling ? L("Stopping…", zh: "正在停止…") : L("Generating…", zh: "正在生成…"))
                .font(.ui(size: 11.5)).foregroundStyle(.tertiary)
        }
    }
}

// MARK: - Diff

/// A file's changes since the agent first touched it, in place of the content (spec/v7/13-ai.md §4.2).
struct AIDiffView: View {
    let conversation: AgentConversation
    let path: String
    let zoom: Double
    let close: () -> Void

    var body: some View {
        let name = URL(fileURLWithPath: path).lastPathComponent
        let change = conversation.changes.first { $0.path == path }
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(L("AI edits", zh: "AI 修改")).font(.ui(size: 12.5)).foregroundStyle(.secondary)
                Text(name).font(.ui(size: 12.5, weight: .semibold)).lineLimit(1)
                if let change { AIChangeStat(added: change.added, deleted: change.deleted) }
                Spacer()
                Button(L("Close diff", zh: "关闭差异"), action: close).controlSize(.small)
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
            DiffWebHost()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.contentBackground)
        .onAppear(perform: show)
        .onChange(of: conversation.diffs[path]) { show() }
        .onDisappear { GitDiffController.shared.reset() }
    }

    private func show() {
        guard let d = conversation.diffs[path] else { return }
        GitDiffController.shared.show(id: "ai:\(conversation.id):" + path, diff: d,
                                      fileName: URL(fileURLWithPath: path).lastPathComponent, mode: "full", zoom: zoom)
    }
}
