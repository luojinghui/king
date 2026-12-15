import SwiftUI
import AppKit
import FileOneCore
import KingServices

/// The output panel above the input (spec/v7/13-ai.md §4): change bar, then the conversation.
struct AIOutputPanel: View {
    @Bindable var assistant: AIAssistant
    let availableHeight: CGFloat
    @State private var dragStart: Double?
    @Environment(\.kingColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        ForEach(assistant.items) { item in
                            AIItemView(item: item, root: nil).id(item.id)
                        }
                        if assistant.isBusy { AIWorkingIndicator(phase: assistant.phase) }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .frame(maxWidth: 920, alignment: .leading)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 14)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: assistant.items.last?.text) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onChange(of: assistant.items.count) { proxy.scrollTo("bottom", anchor: .bottom) }
                .onAppear { proxy.scrollTo("bottom", anchor: .bottom) }
            }
        }
        .background(colors.win)
        .overlay(alignment: .top) { resizeHandle }
    }

    // MARK: Header (change bar)

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "sparkle").font(.system(size: 11, weight: .semibold))
                .foregroundStyle(LinearGradient(colors: Array(AIToolbarButton.gradientColors.prefix(2)), startPoint: .leading, endPoint: .trailing))
            if let c = assistant.change {
                Text("已修改").font(.ui(size: 12.5))
                Text(c.fileName).font(.ui(size: 12.5, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                if c.hasLineDiff {
                    HStack(spacing: 5) {
                        Text("+\(c.added)").foregroundStyle(GitStyle.added)
                        Text("−\(c.deleted)").foregroundStyle(GitStyle.deleted)
                    }
                    .font(.system(size: 11.5, design: .monospaced))
                }
            } else {
                Text("AI 输出").font(.ui(size: 12.5)).foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if assistant.diff != nil {
                Button(assistant.diffVisible ? "关闭差异" : "查看完整差异") { assistant.toggleDiff() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            Button { assistant.panelExpanded = false } label: {
                Label("收起", systemImage: "chevron.down").font(.ui(size: 12))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(.horizontal, 20)
        .frame(height: 40)
        .background(Color.primary.opacity(0.025))
        .overlay(alignment: .top) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
    }

    /// Drag the top edge to resize (20 %–70 % of the main area).
    private var resizeHandle: some View {
        Color.clear
            .frame(height: 6)
            .contentShape(Rectangle())
            .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
            .gesture(
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .onChanged { v in
                        if dragStart == nil { dragStart = assistant.panelFraction }
                        guard availableHeight > 0 else { return }
                        let f = (dragStart ?? assistant.panelFraction) - Double(v.translation.height / availableHeight)
                        assistant.panelFraction = min(max(f, 0.2), 0.7)
                    }
                    .onEnded { _ in dragStart = nil }
            )
            .accessibilityHidden(true)
    }
}

// MARK: - Items

struct AIItemView: View {
    let item: AIItem
    let root: URL?
    @State private var thoughtOpen = false
    @Environment(\.kingColors) private var colors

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
            AIMarkdownText(text: item.text)
        case .thought:
            DisclosureGroup(isExpanded: $thoughtOpen) {
                Text(item.text).font(.ui(size: 12)).foregroundStyle(.secondary).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } label: {
                Text("思考").font(.ui(size: 12)).foregroundStyle(.secondary)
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

/// Streamed Markdown: fenced code blocks as monospaced boxes, everything else as inline Markdown with
/// line breaks kept.
struct AIMarkdownText: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, b in
                if b.code {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(b.text).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                            .padding(10)
                    }
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(Self.inline(b.text))
                        .font(.ui(size: 13.5))
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    static func blocks(_ s: String) -> [(code: Bool, text: String)] {
        var out: [(Bool, String)] = []
        var cur: [Substring] = [], inCode = false
        for line in s.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                let t = cur.joined(separator: "\n")
                if inCode || !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((inCode, t)) }
                cur = []
                inCode.toggle()
                continue
            }
            cur.append(line)
        }
        let t = cur.joined(separator: "\n")
        if !t.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { out.append((inCode, t)) }
        return out
    }

    static func inline(_ s: String) -> AttributedString {
        // Headings and list markers stay readable as plain text; inline styles and links render.
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        return (try? AttributedString(markdown: s, options: opts)) ?? AttributedString(s)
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
    @Environment(\.kingColors) private var colors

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
