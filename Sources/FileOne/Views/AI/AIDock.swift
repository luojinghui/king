import SwiftUI
import AppKit
import UniformTypeIdentifiers
import KingServices
import FileOneCore

/// The AI dock (spec/v7/13-ai.md §2, 14-agents.md §4.2): one floating card at the bottom of the main area,
/// the output on top (when expanded) and the input below, max 760 pt wide. The card floats over the content,
/// so resizing the output never re-lays out the document; Markdown runs under the input too (with scroll room at its end).
struct AIComposer: View {
    @Bindable var assistant: AIAssistant
    @Bindable var conversation: AgentConversation
    /// Height of the whole main area, for the output's size.
    let availableHeight: CGFloat
    /// Reports the input section's height (the space reserved under the content).
    @Binding var inputHeight: CGFloat
    @Environment(\.kingColors) private var colors

    static let maxWidth: CGFloat = 760
    static let radius: CGFloat = 18
    /// Space between the card and the window's bottom edge.
    static let bottomInset: CGFloat = 14

    private var showOutput: Bool { assistant.panelExpanded && !assistant.diffVisible }

    var body: some View {
        VStack(spacing: 0) {
            if showOutput {
                // Revealed by growing a clip from the top, so the output never slides across the input.
                VStack(spacing: 0) {
                    AIOutputSection(assistant: assistant, conversation: conversation,
                                    maxHeight: maxOutputHeight, availableHeight: availableHeight)
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.horizontal, 16)
                }
                .transition(.modifier(active: AIRevealModifier(shown: false), identity: AIRevealModifier(shown: true)))
            }
            AIInputBar(assistant: assistant, conversation: conversation, style: .dock)
                // Top corners round too when the output is hidden, so the fill never pokes past the card's outline.
                .background(colors.paper, in: UnevenRoundedRectangle(topLeadingRadius: showOutput ? 0 : Self.radius,
                                                                      bottomLeadingRadius: Self.radius,
                                                                      bottomTrailingRadius: Self.radius,
                                                                      topTrailingRadius: showOutput ? 0 : Self.radius,
                                                                      style: .continuous))
                .zIndex(1)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { inputHeight = $0 }
        }
        .frame(maxWidth: Self.maxWidth)
        .background(colors.paper, in: RoundedRectangle(cornerRadius: Self.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
            .strokeBorder(assistant.inputFocused ? colors.accent.opacity(0.35) : Color.primary.opacity(0.11)))
        .shadow(color: .black.opacity(showOutput ? 0.16 : 0.08), radius: showOutput ? 22 : 12, y: showOutput ? 4 : 3)
        .padding(.horizontal, 24)
        .padding(.bottom, Self.bottomInset)
        .animation(.spring(response: 0.34, dampingFraction: 0.88), value: showOutput)
    }

    /// The output may grow until 16 pt below the top of the main area.
    private var maxOutputHeight: CGFloat { max(120, availableHeight - inputHeight - Self.bottomInset - 16) }
}

/// Expand / collapse of the output: the height opens from 0 (top-aligned, clipped) while fading in.
struct AIRevealModifier: ViewModifier {
    let shown: Bool
    func body(content: Content) -> some View {
        content
            .frame(height: shown ? nil : 0, alignment: .top)
            .clipped()
            .opacity(shown ? 1 : 0)
    }
}

// MARK: - Input

/// Input, model label and send (spec 14 §0.1): attachments and `@` references show above the text only
/// when there are some. Used by the dock and the Agents pages.
struct AIInputBar: View {
    enum Style { case dock, page, hero }

    @Bindable var assistant: AIAssistant
    @Bindable var conversation: AgentConversation
    let style: Style
    @FocusState private var focused: Bool
    @State private var menuIndex = 0
    @State private var dropTargeted = false
    @State private var pasteMonitor: Any?
    /// Focus as seen by the paste monitor (an event-monitor closure can't read `@FocusState` reliably).
    @State private var focusBox = FocusBox()
    @State private var notice: String?
    @Environment(\.kingColors) private var colors

    private var ready: Bool { assistant.status(conversation.agent)?.isReady == true }
    private var loading: Bool { assistant.detecting || !assistant.detectedOnce }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !conversation.attachments.isEmpty || !conversation.references.isEmpty || conversation.attachmentsLoading > 0 {
                AIAttachmentBar(conversation: conversation)
            }
            HStack(alignment: .bottom, spacing: 8) {
                TextField(placeholder, text: $conversation.draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 14))
                    .lineSpacing(3)
                    .lineLimit(style == .hero ? 3...10 : 1...8)
                    .focused($focused)
                    .disabled(!ready && !loading)
                    .onKeyPress(phases: .down, action: handleKey)
                    .frame(maxWidth: .infinity, minHeight: style == .hero ? 64 : 30, alignment: style == .hero ? .topLeading : .leading)
                    .padding(.vertical, style == .hero ? 2 : 0)
                    .contentShape(Rectangle())
                    .onTapGesture { focused = true }
                    .accessibilityLabel(L("Ask AI", zh: "向 AI 提问"))
                trailing
            }
            if let notice = notice ?? conversation.notice {
                Text(notice).font(.ui(size: 11.5)).foregroundStyle(.orange)
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 10)
        .padding(.top, style == .hero ? 14 : 10)
        .padding(.bottom, 10)
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: AIComposer.radius - 2, style: .continuous)
                    .strokeBorder(colors.accent, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .background(colors.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: AIComposer.radius - 2, style: .continuous))
                    .overlay(Text(L("Drop to add", zh: "松开以添加")).font(.ui(size: 12.5, weight: .medium)).foregroundStyle(colors.accent))
                    .allowsHitTesting(false)
            }
        }
        .overlay(alignment: style == .hero ? .bottomLeading : .topLeading) {
            popup
                // Hero: below the input (it sits mid-page); elsewhere above it.
                .alignmentGuide(.top) { $0[.bottom] + 8 }
                .alignmentGuide(.bottom) { $0[.top] - 8 }
                .padding(.leading, 8)
        }
        .onDrop(of: [.fileURL, .image], isTargeted: $dropTargeted) { providers in
            AIAttachments.load(providers, into: conversation) { notice = $0 }
            return true
        }
        .onChange(of: assistant.focusRequest) { if style == .dock { focused = true } }
        .onChange(of: focused) { _, f in
            focusBox.isFocused = f
            if style == .dock { assistant.inputFocused = f }
            if f { installPasteMonitor() }
        }
        .onChange(of: assistant.inputFocused) { _, f in if style == .dock, !f { focused = false } }
        .onChange(of: conversation.draft) { _, d in
            menuIndex = 0
            if d.hasSuffix("@") { QuickOpenService.shared.refresh(Workspace.shared) }
        }
        .onChange(of: conversation.id) { notice = nil }
        .onAppear {
            assistant.detectIfNeeded()
            if style != .dock || assistant.pendingFocus { focused = true; assistant.pendingFocus = false }
            conversation.prewarm()
            installPasteMonitor()
        }
        .onDisappear { removePasteMonitor() }
    }

    // MARK: Trailing controls

    @ViewBuilder private var trailing: some View {
        HStack(spacing: 4) {
            if style == .dock, !assistant.panelExpanded, conversation.hasOutput {
                AIIconButton(symbol: "chevron.up", help: L("Expand conversation", zh: "展开对话")) {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelExpanded = true }
                }
            }
            if ready || !assistant.readyAgents.isEmpty {
                AIModelMenu(assistant: assistant, conversation: conversation)
                    .disabled(conversation.isBusy)
            } else if !loading {
                SettingsLink { Text(L("Open Settings", zh: "前往设置")).font(.ui(size: 11.5)) }
                    .buttonStyle(.link)
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("ai", forKey: "settingsPane") })
            }
            sendButton
        }
        .frame(height: 30)
    }

    private var placeholder: String {
        if !ready && loading { return L("Loading AI…", zh: "正在加载 AI…") }
        guard ready else { return assistant.readyAgents.isEmpty ? L("Configure an API or local CLI", zh: "请配置 API 或本机 CLI") : L("Choose an available AI service", zh: "请选择可用的 AI 服务") }
        if conversation.isBusy { return L("Keep typing; send after the reply finishes…", zh: "继续输入，回复完成后发送…") }
        if conversation.agent == .api { return L("Ask anything; @ sends text file contents", zh: "问点什么，@ 可发送文本文件内容") }
        return style == .page && conversation.hasOutput ? L("Continue the conversation…", zh: "继续对话…") : L("Ask anything; @ to reference files", zh: "问点什么，@ 可以引用文件")
    }

    private var sendButton: some View {
        let busy = conversation.isBusy
        let canSend = conversation.canSend
        return Button {
            if busy { conversation.stop() } else { send() }
        } label: {
            Image(systemName: busy ? "stop.fill" : "arrow.up")
                .font(.system(size: busy ? 10 : 13, weight: .bold))
                .foregroundStyle(busy || canSend ? Color.white : Color.secondary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(busy ? Color.primary.opacity(0.85) : canSend ? colors.accent : Color.primary.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .disabled(!busy && !canSend)
        .hoverTip(busy ? L("Stop esc", zh: "停止 esc") : L("Send ↩", zh: "发送 ↩"))
        .accessibilityLabel(busy ? L("Stop", zh: "停止") : L("Send", zh: "发送"))
    }

    private func send() {
        notice = nil
        if style == .dock { withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelExpanded = true } }
        conversation.send()
    }

    // MARK: Popups (/ commands, @ references)

    @ViewBuilder private var popup: some View {
        if !slashMatches.isEmpty {
            AIPopupMenu(rows: slashMatches.map { .init(id: $0.id, title: "/" + $0.name, detail: $0.description, icon: nil) },
                        selected: min(menuIndex, slashMatches.count - 1)) { i in pick(slashMatches[i], run: false) }
        } else if !mentionMatches.isEmpty {
            AIPopupMenu(rows: mentionMatches.map { .init(id: $0.anchor.placeKey + $0.detail, title: $0.anchor.name, detail: $0.detail, icon: $0.icon) },
                        selected: min(menuIndex, mentionMatches.count - 1), width: 380) { i in pickMention(mentionMatches[i]) }
        }
    }

    /// Commands matching a leading `/word` (no space typed yet).
    private var slashMatches: [ACPCommand] {
        let d = conversation.draft
        guard d.hasPrefix("/"), !d.contains(" "), !d.contains("\n"), focused else { return [] }
        let q = d.dropFirst().lowercased()
        let list = conversation.commands
        let prefix = list.filter { $0.name.lowercased().hasPrefix(q) }
        let other = q.isEmpty ? [] : list.filter { !$0.name.lowercased().hasPrefix(q) && $0.name.lowercased().contains(q) }
        return Array((prefix + other).prefix(50))
    }

    /// The `@word` being typed at the end of the draft.
    private var mentionQuery: String? {
        guard focused, let at = conversation.draft.lastIndex(of: "@") else { return nil }
        let q = conversation.draft[conversation.draft.index(after: at)...]
        guard !q.contains(where: \.isWhitespace) else { return nil }
        if at != conversation.draft.startIndex, !conversation.draft[conversation.draft.index(before: at)].isWhitespace { return nil }
        return String(q)
    }

    private var mentionMatches: [AIMention] {
        guard let q = mentionQuery else { return [] }
        let matches = AIMention.search(q, workspace: Workspace.shared)
        return conversation.agent == .api ? matches.filter { $0.anchor.kind == .document } : matches
    }

    private func pick(_ c: ACPCommand, run: Bool) {
        if run {
            conversation.draft = "/" + c.name
            send()
        } else {
            conversation.draft = "/" + c.name + " "
        }
        focused = true
    }

    private func pickMention(_ m: AIMention) {
        guard let at = conversation.draft.lastIndex(of: "@") else { return }
        conversation.draft = String(conversation.draft[..<at]) + "@" + m.anchor.name + " "
        conversation.addReference(m.anchor)
        focused = true
    }

    // MARK: Keys

    /// ↩ send, ⇧↩ newline; ↑ ↓ ↩ ⇥ in the popups. Keys during IME composition go to the input method.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.hasMarkedText() { return .ignored }
        let count = slashMatches.isEmpty ? mentionMatches.count : slashMatches.count
        switch press.key {
        case .upArrow where count > 0:
            menuIndex = (min(menuIndex, count - 1) - 1 + count) % count
            return .handled
        case .downArrow where count > 0:
            menuIndex = (min(menuIndex, count - 1) + 1) % count
            return .handled
        case .tab where count > 0:
            choose(run: false)
            return .handled
        case .escape where count > 0:
            conversation.draft += " "
            return .handled
        case .return:
            if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                conversation.draft += "\n"
                return .handled
            }
            if count > 0 { choose(run: true); return .handled }
            if !conversation.isBusy { send() }
            return .handled
        default:
            return .ignored
        }
    }

    private func choose(run: Bool) {
        if !slashMatches.isEmpty {
            let c = slashMatches[min(menuIndex, slashMatches.count - 1)]
            pick(c, run: run && c.hint == nil)
        } else if !mentionMatches.isEmpty {
            pickMention(mentionMatches[min(menuIndex, mentionMatches.count - 1)])
        }
    }

    // MARK: Paste (spec 14 §7.4)

    /// ⌘V of images, Finder files or long text becomes an attachment; anything else pastes normally.
    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        let pageConversation = conversation
        let dock = style == .dock
        let box = focusBox
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers == "v", box.isFocused else { return event }
            // The dock's view stays while its conversation changes with the place: resolve it now.
            let target = dock ? (AIAssistant.shared.dock ?? pageConversation) : pageConversation
            var message: String?
            let handled = AIAttachments.paste(NSPasteboard.general, into: target) { message = $0 }
            if let message { notice = message }
            return handled ? nil : event
        }
    }

    private func removePasteMonitor() {
        if let m = pasteMonitor { NSEvent.removeMonitor(m) }
        pasteMonitor = nil
    }
}

final class FocusBox {
    var isFocused = false
}

/// The model label: 「GPT-5.5 · 中 ⌄」 in tertiary text; one menu for the CLI, the model and the thinking level.
struct AIModelMenu: View {
    let assistant: AIAssistant
    let conversation: AgentConversation
    @State private var hovering = false

    var body: some View {
        Menu {
            Section(L("AI Service", zh: "AI 服务")) {
                ForEach(assistant.readyAgents) { a in
                    Button { conversation.pickAgent(a.id) } label: {
                        if a.id == conversation.agent { Label(a.id.title, systemImage: "checkmark") } else { Text(a.id.title) }
                    }
                }
            }
            if conversation.agent == .api {
                if let config = assistant.apiConfiguration {
                    Text("\(config.model) · \(config.endpoint.host ?? config.baseURL)")
                }
                SettingsLink { Text(L("Configure API…", zh: "配置 API…")) }
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("ai", forKey: "settingsPane") })
            } else if let m = conversation.modelOption {
                Section(L("Model", zh: "模型")) {
                    ForEach(m.choices, id: \.value) { c in
                        Button { conversation.choose(c.value, for: m) } label: {
                            if c.value == m.currentValue { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                        }
                    }
                }
            } else {
                Text(L("Models appear after connecting", zh: "连接后显示模型"))
            }
            if let t = conversation.thoughtOption {
                Section(L("Think", zh: "思考")) {
                    ForEach(t.choices, id: \.value) { c in
                        Button { conversation.choose(c.value, for: t) } label: {
                            let title = AIAssistant.thoughtTitle(c)
                            if c.value == t.currentValue { Label(title, systemImage: "checkmark") } else { Text(title) }
                        }
                    }
                }
            }
            if conversation.hasOwnChoice {
                Divider()
                Button(L("Use Default Model", zh: "使用默认模型")) { conversation.useDefaultModel() }
                    .disabled(conversation.isBusy)
            }
        } label: {
            HStack(spacing: 3) {
                if conversation.warming && conversation.options.isEmpty { ProgressView().controlSize(.mini) }
                Text(conversation.modelLabel).lineLimit(1).truncationMode(.middle).frame(maxWidth: 200)
                Image(systemName: "chevron.down").font(.system(size: 7.5, weight: .semibold))
            }
            .font(.ui(size: 12))
            .foregroundStyle(hovering ? Color.secondary : Color.secondary.opacity(0.75))
            .padding(.horizontal, 6)
            .frame(height: 26)
            .background(RoundedRectangle(cornerRadius: 6).fill(hovering ? Color.primary.opacity(0.06) : .clear))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .onHover { hovering = $0 }
        .hoverTip(L("Switch AI, model, and thinking level", zh: "切换 AI、模型与思考等级"))
    }
}

/// List popup above the input for `/` commands and `@` references.
struct AIPopupMenu: View {
    struct Row: Identifiable {
        var id: String
        var title: String
        var detail: String
        var icon: String?
    }

    let rows: [Row]
    let selected: Int
    var width: CGFloat = 520
    let pick: (Int) -> Void
    @Environment(\.kingColors) private var colors

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                        Button { pick(i) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                if let icon = r.icon {
                                    Image(systemName: icon).font(.system(size: 11.5)).foregroundStyle(.secondary).frame(width: 16)
                                }
                                Text(r.title).font(.ui(size: 12.5, weight: .medium))
                                    .foregroundStyle(i == selected ? colors.accent : .primary).lineLimit(1)
                                Spacer(minLength: 8)
                                Text(r.detail).font(.ui(size: 11.5)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.head)
                            }
                            .padding(.horizontal, 10)
                            .frame(height: 28)
                            .background(i == selected ? colors.selection : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                    }
                }
                .padding(5)
            }
            .frame(width: width)
            // Fixed height: the popup lives in the composer's overlay, whose proposal is only as tall as
            // the composer, so a max-height alone gets squeezed and clips the rows.
            .frame(height: min(CGFloat(rows.count) * 29 + 10, 300))
            .background(colors.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .onChange(of: selected) { _, i in proxy.scrollTo(i) }
        }
    }
}

/// The 26 pt icon look shared by the dock's buttons and menus (hover fill, accent when on).
struct AIIconLabel: View {
    let symbol: String
    var isOn = false
    var disabled = false
    var hovering = false
    @Environment(\.kingColors) private var colors

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isOn ? colors.accent : (disabled ? Color.secondary.opacity(0.4) : Color.secondary))
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous)
                .fill(isOn ? colors.accent.opacity(0.12) : (hovering && !disabled ? Color.primary.opacity(0.07) : .clear)))
            .contentShape(Rectangle())
    }
}

/// Uniform 26 pt icon button (hover fill, tooltip).
struct AIIconButton: View {
    let symbol: String
    let help: String
    var isOn = false
    var disabled = false
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            AIIconLabel(symbol: symbol, isOn: isOn, disabled: disabled, hovering: hovering)
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}
