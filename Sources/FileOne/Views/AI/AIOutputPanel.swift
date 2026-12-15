import SwiftUI
import AppKit
import FileOneCore
import KingServices

/// The output part of the composer card (spec/v7/13-ai.md §4): a header row (title, drag handle, icon
/// actions), then the conversation.
struct AIOutputSection: View {
    @Bindable var assistant: AIAssistant
    /// Tallest the section may get (room left above the input).
    let maxHeight: CGFloat
    /// Height of the main area; fractions are relative to it.
    let availableHeight: CGFloat
    @State private var dragStart: CGFloat?
    @State private var dragHeight: CGFloat?
    @State private var historyHover = false

    static let minHeight: CGFloat = 140

    private var restingHeight: CGFloat {
        min(maxHeight, max(Self.minHeight, availableHeight * assistant.currentFraction))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            AITranscript(assistant: assistant)
        }
        .frame(height: dragHeight ?? restingHeight)
    }

    // MARK: Header

    static let headerHeight: CGFloat = 40

    /// One row, everything centred vertically: title on the left, the drag handle in the middle, the
    /// icon buttons on the right.
    private var header: some View {
        HStack(alignment: .center, spacing: 8) {
            title.frame(maxWidth: .infinity, alignment: .leading)
            grabber
            actions.frame(maxWidth: .infinity, alignment: .trailing)
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .frame(height: Self.headerHeight)
    }

    private var actions: some View {
        HStack(spacing: 2) {
            if assistant.viewingHistory == nil, assistant.diff != nil {
                AIIconButton(symbol: "plus.forwardslash.minus", help: assistant.diffVisible ? "关闭差异" : "查看完整差异",
                             isOn: assistant.diffVisible) { assistant.toggleDiff() }
            }
            historyMenu
            AIIconButton(symbol: "square.and.pencil", help: "新对话",
                         disabled: !assistant.hasOutput && assistant.viewingHistory == nil) {
                assistant.closeHistory()
                assistant.newConversation()
            }
            AIIconButton(symbol: assistant.panelLarge ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right",
                         help: assistant.panelLarge ? "恢复高度" : "展开更高") { toggleLarge() }
            AIIconButton(symbol: "chevron.down", help: "收起") {
                withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelExpanded = false }
            }
        }
        .fixedSize()
    }

    // MARK: Grabber

    /// Drag to resize (snaps closed when dragged low, to the tall size when dragged high); double-click
    /// toggles the tall size. Hand cursor, closed while dragging.
    private var grabber: some View {
        Capsule()
            .fill(Color.primary.opacity(dragHeight == nil ? 0.2 : 0.38))
            .frame(width: 40, height: 4)
            .frame(width: 96, height: Self.headerHeight)
            .contentShape(Rectangle())
            .pointerStyle(dragHeight == nil ? .grabIdle : .grabActive)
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
            .hoverTip("拖动调整高度，双击切换高度")
            .accessibilityElement()
            .accessibilityLabel("调整 AI 输出高度")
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

    @ViewBuilder private var title: some View {
        if let h = assistant.viewingHistory {
            HStack(spacing: 6) {
                Image(systemName: "clock.arrow.circlepath").font(.system(size: 11.5)).foregroundStyle(.secondary)
                Text(h.fileName).font(.ui(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(h.updated.formatted(.relative(presentation: .named))).font(.ui(size: 11.5)).foregroundStyle(.tertiary)
                Button("返回当前") { assistant.closeHistory() }
                    .buttonStyle(.link).font(.ui(size: 12))
            }
        } else {
            HStack(spacing: 6) {
                Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(LinearGradient(colors: Array(AIToolbarButton.gradientColors.prefix(2)), startPoint: .leading, endPoint: .trailing))
                if let c = assistant.change {
                    Text("已修改").font(.ui(size: 12.5)).foregroundStyle(.secondary)
                    Text(c.fileName).font(.ui(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                    if c.hasLineDiff {
                        HStack(spacing: 5) {
                            Text("+\(c.added)").foregroundStyle(GitStyle.added)
                            Text("−\(c.deleted)").foregroundStyle(GitStyle.deleted)
                        }
                        .font(.system(size: 11.5, design: .monospaced))
                    }
                } else {
                    Text("AI").font(.ui(size: 12.5, weight: .medium)).foregroundStyle(.secondary)
                }
            }
        }
    }

    private var historyMenu: some View {
        Menu {
            if assistant.historyRecords.isEmpty {
                Text("暂无历史记录")
            } else {
                ForEach(assistant.historyRecords) { r in
                    Button {
                        assistant.showHistory(r)
                    } label: {
                        Text("\(r.title.isEmpty ? "（无标题）" : r.title)\n\(r.fileName) · \(r.agents.joined(separator: "、")) · \(r.updated.formatted(date: .abbreviated, time: .shortened))")
                    }
                }
                Divider()
                Button("清空历史记录", role: .destructive) { assistant.clearHistory() }
            }
        } label: {
            AIIconLabel(symbol: "clock.arrow.circlepath", hovering: historyHover)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { historyHover = $0 }
        .hoverTip("历史记录（最近 \(AIHistoryStore.limit) 条）")
    }
}

/// The conversation. Only the item being streamed redraws (items are equatable views); the scroll view
/// stays pinned to the bottom as content grows.
struct AITranscript: View {
    let assistant: AIAssistant

    var body: some View {
        let items = assistant.displayedItems
        let live = assistant.isBusy && assistant.viewingHistory == nil
        let lastID = items.last?.id
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 10) {
                ForEach(items) { item in
                    AIItemView(item: item, live: live && item.id == lastID).equatable()
                }
                if live { AIWorkingIndicator(phase: assistant.phase) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 18)
            .padding(.top, 6)
            .padding(.bottom, 14)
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
        VStack(spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 18, weight: .light)).foregroundStyle(.tertiary)
            Text("有什么可以帮你？").font(.ui(size: 13)).foregroundStyle(.secondary)
        }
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
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Spacer(minLength: 80)
                    Text(item.text)
                        .font(.ui(size: 13))
                        .textSelection(.enabled)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                        .background(colors.accent.opacity(0.1), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(colors.accent.opacity(0.22)))
                }
                HStack(spacing: 5) {
                    Circle().fill(Color.green).frame(width: 6, height: 6)
                    Text(meta).font(.ui(size: 11.5)).foregroundStyle(.secondary)
                }
                .padding(.top, 4)
            }
        case .assistant:
            AIMarkdownText(text: item.text, selectable: !live).equatable()
        case .thought:
            DisclosureGroup(isExpanded: $thoughtOpen) {
                Text(item.text).font(.ui(size: 12)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text(live ? "思考中…" : "思考").font(.ui(size: 12)).foregroundStyle(.secondary)
            }
        case .tool(let call):
            AIToolRow(call: call)
        case .notice(let isError):
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: isError ? "exclamationmark.triangle.fill" : "info.circle")
                Text(item.text).textSelection(.enabled)
            }
            .font(.ui(size: 12))
            .foregroundStyle(isError ? Color.orange : .secondary)
        }
    }
}

struct AIToolRow: View {
    let call: ACPToolCall

    var body: some View {
        HStack(spacing: 7) {
            status
            Text(verb).foregroundStyle(.secondary)
            if let target {
                Text(target).font(.system(size: 11.5, design: .monospaced)).lineLimit(1).truncationMode(.middle)
            }
        }
        .font(.ui(size: 12))
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Color.primary.opacity(0.08)))
    }

    @ViewBuilder private var status: some View {
        switch call.status {
        case "completed": Image(systemName: "checkmark").foregroundStyle(.green).font(.system(size: 10, weight: .bold))
        case "failed": Image(systemName: "xmark").foregroundStyle(.red).font(.system(size: 10, weight: .bold))
        default: ProgressView().controlSize(.mini)
        }
    }

    private var done: Bool { call.status == "completed" }

    private var verb: String {
        let (doing, did): (String, String) = switch call.kind {
        case "read": ("读取", "已读取")
        case "edit": ("编辑", "已编辑")
        case "delete": ("删除", "已删除")
        case "move": ("移动", "已移动")
        case "search": ("搜索", "已搜索")
        case "execute": ("执行", "已执行")
        case "fetch": ("获取", "已获取")
        case "think": ("思考", "已思考")
        default: (call.title ?? "工具", call.title ?? "工具")
        }
        if call.status == "failed" { return doing + "失败" }
        return done ? did : "正在" + doing
    }

    private var target: String? {
        if let p = call.paths.first { return Self.abbreviate(p) }
        guard call.kind != nil, let t = call.title, !t.isEmpty else { return nil }
        return t
    }

    static func abbreviate(_ path: String) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return path.hasPrefix(home) ? "~" + path.dropFirst(home.count) : path
    }
}

struct AIWorkingIndicator: View {
    let phase: AIAssistant.Phase
    var body: some View {
        HStack(spacing: 6) {
            ProgressView().controlSize(.mini)
            Text(phase == .connecting ? "正在连接…" : phase == .cancelling ? "正在停止…" : "正在生成…")
                .font(.ui(size: 11.5)).foregroundStyle(.secondary)
        }
    }
}

// MARK: - Diff

/// The document's changes since the first message, in place of the content (spec/v7/13-ai.md §4.2).
struct AIDiffView: View {
    @Bindable var assistant: AIAssistant
    let zoom: Double

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold)).foregroundStyle(AIToolbarButton.gradientColors[0])
                Text("AI 修改").font(.ui(size: 12.5)).foregroundStyle(.secondary)
                if let c = assistant.change {
                    Text(c.fileName).font(.ui(size: 12.5, weight: .semibold)).lineLimit(1)
                    Text("+\(c.added)").foregroundStyle(GitStyle.added).font(.system(size: 11.5, design: .monospaced))
                    Text("−\(c.deleted)").foregroundStyle(GitStyle.deleted).font(.system(size: 11.5, design: .monospaced))
                }
                Text("对比第一次提问前").font(.ui(size: 11)).foregroundStyle(.tertiary)
                Spacer()
                Button("关闭差异") { assistant.diffVisible = false }.controlSize(.small)
            }
            .padding(.horizontal, 20)
            .frame(height: 44)
            .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
            DiffWebHost()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.contentBackground)
        .onAppear(perform: show)
        .onChange(of: assistant.diff) { show() }
        .onDisappear { GitDiffController.shared.reset() }
    }

    private func show() {
        guard let d = assistant.diff, let url = assistant.documentURL else { return }
        GitDiffController.shared.show(id: "ai:" + url.path, diff: d, fileName: url.lastPathComponent, mode: "full", zoom: zoom)
    }
}
