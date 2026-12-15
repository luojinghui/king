import SwiftUI
import AppKit
import KingServices

/// The AI composer (spec/v7/13-ai.md §2, §4): one floating card at the bottom of the main area, the
/// output on top (when expanded) and the input below, max 760 pt wide. The card floats over the content,
/// so resizing the output never re-lays out the document; only the input's height is reserved below it.
struct AIComposer: View {
    @Bindable var assistant: AIAssistant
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
                    AIOutputSection(assistant: assistant, maxHeight: maxOutputHeight, availableHeight: availableHeight)
                    Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1).padding(.horizontal, 16)
                }
                .transition(.modifier(active: AIRevealModifier(shown: false), identity: AIRevealModifier(shown: true)))
            }
            AIInputBar(assistant: assistant)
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

struct AIInputBar: View {
    @Bindable var assistant: AIAssistant
    @FocusState private var focused: Bool
    @State private var slashIndex = 0
    @Environment(\.kingColors) private var colors

    private var ready: Bool { assistant.currentStatus?.isReady == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            TextField(placeholder, text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(size: 14))
                .lineSpacing(3)
                .lineLimit(2...8)
                .focused($focused)
                .disabled(!ready && !loading)
                .onKeyPress(phases: .down, action: handleKey)
                .frame(maxWidth: .infinity, minHeight: 42, alignment: .topLeading)
                .contentShape(Rectangle())
                .onTapGesture { focused = true }
                .accessibilityLabel("向 AI 提问")
            HStack(spacing: 6) {
                if ready {
                    modelMenu
                    if let t = assistant.thoughtOption { thoughtMenu(t) }
                } else {
                    unavailable
                }
                Spacer(minLength: 8)
                // Always available: an empty session still opens the panel to reach the history.
                AIIconButton(symbol: assistant.panelExpanded ? "chevron.down" : "chevron.up",
                             help: assistant.panelExpanded ? "收起对话" : "展开对话与历史") {
                    withAnimation(.spring(response: 0.34, dampingFraction: 0.88)) { assistant.panelExpanded.toggle() }
                }
                sendButton
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 10)
        .overlay(alignment: .topLeading) {
            if !slashMatches.isEmpty {
                AISlashMenu(commands: slashMatches, selected: min(slashIndex, slashMatches.count - 1)) { pick($0, run: false) }
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
                    .padding(.leading, 8)
            }
        }
        .onChange(of: assistant.focusRequest) { focused = true }
        .onChange(of: focused) { _, f in assistant.inputFocused = f }
        .onChange(of: assistant.inputFocused) { _, f in if !f { focused = false } }
        .onChange(of: assistant.draft) { slashIndex = 0 }
        .onAppear { focused = true }
    }

    private var loading: Bool { assistant.detecting || !assistant.detectedOnce }

    private var placeholder: String {
        if loading { return "正在加载本地 AI 模型…" }
        guard ready else { return "未检测到可用的 AI CLI" }
        if assistant.warming && assistant.options.isEmpty {
            return "正在连接 \(assistant.selectedAgent.title)，可以先输入问题…"
        }
        return "向 \(assistant.selectedAgent.title) 提问，或输入 / 使用指令与 skills…"
    }

    // MARK: Keys

    /// ↩ send, ⇧↩ newline; ↑ ↓ ↩ ⇥ in the slash menu. Keys during IME composition go to the input method.
    private func handleKey(_ press: KeyPress) -> KeyPress.Result {
        if let tv = NSApp.keyWindow?.firstResponder as? NSTextView, tv.hasMarkedText() { return .ignored }
        let menu = slashMatches
        switch press.key {
        case .upArrow where !menu.isEmpty:
            slashIndex = (min(slashIndex, menu.count - 1) - 1 + menu.count) % menu.count
            return .handled
        case .downArrow where !menu.isEmpty:
            slashIndex = (min(slashIndex, menu.count - 1) + 1) % menu.count
            return .handled
        case .tab where !menu.isEmpty:
            pick(menu[min(slashIndex, menu.count - 1)], run: false)
            return .handled
        case .return:
            if press.modifiers.contains(.shift) || press.modifiers.contains(.option) {
                assistant.draft += "\n"
                return .handled
            }
            if !menu.isEmpty {
                let c = menu[min(slashIndex, menu.count - 1)]
                pick(c, run: c.hint == nil)
                return .handled
            }
            if assistant.phase == .idle && ready { assistant.send() }
            return .handled
        default:
            return .ignored
        }
    }

    /// Commands matching a leading `/word` (no space typed yet).
    private var slashMatches: [ACPCommand] {
        let d = assistant.draft
        guard d.hasPrefix("/"), !d.contains(" "), !d.contains("\n"), focused else { return [] }
        let q = d.dropFirst().lowercased()
        let list = assistant.commands
        let prefix = list.filter { $0.name.lowercased().hasPrefix(q) }
        let other = q.isEmpty ? [] : list.filter { !$0.name.lowercased().hasPrefix(q) && $0.name.lowercased().contains(q) }
        return Array((prefix + other).prefix(50))
    }

    private func pick(_ c: ACPCommand, run: Bool) {
        if run {
            assistant.draft = "/" + c.name
            assistant.send()
        } else {
            assistant.draft = "/" + c.name + " "
        }
        focused = true
    }

    // MARK: Controls

    private var modelMenu: some View {
        Menu {
            Section("AI CLI") {
                ForEach(assistant.readyAgents) { a in
                    Button { assistant.selectAgent(a.id) } label: {
                        if a.id == assistant.selectedAgent { Label(a.id.title, systemImage: "checkmark") } else { Text(a.id.title) }
                    }
                }
            }
            if let m = assistant.modelOption {
                Section("模型") {
                    ForEach(m.choices, id: \.value) { c in
                        Button { assistant.choose(c.value, for: m) } label: {
                            if c.value == m.currentValue { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                        }
                    }
                }
            } else {
                Text("正在连接，连接后显示模型列表")
            }
        } label: {
            AIPill(text: assistant.modelLabel, accent: true)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverTip("切换 AI 与模型")
    }

    private func thoughtMenu(_ t: ACPConfigOption) -> some View {
        Menu {
            ForEach(t.choices, id: \.value) { c in
                Button { assistant.choose(c.value, for: t) } label: {
                    let title = AIAssistant.thoughtTitle(c)
                    if c.value == t.currentValue { Label(title, systemImage: "checkmark") } else { Text(title) }
                }
            }
        } label: {
            AIPill(text: "思考：\(assistant.thoughtLabel ?? "默认")", accent: false)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverTip("思考等级")
    }

    @ViewBuilder private var unavailable: some View {
        if loading {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在查找本机的 Codex / Grok / Google CLI…").font(.ui(size: 11.5)).foregroundStyle(.secondary)
            }
        } else {
            HStack(spacing: 6) {
                Text(assistant.currentStatus.map { AIAgentSpec.spec($0.id).installHint } ?? "未检测到 codex / grok / agy")
                    .font(.ui(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                SettingsLink { Text("前往设置").font(.ui(size: 11.5)) }
                    .buttonStyle(.link)
                    .simultaneousGesture(TapGesture().onEnded { UserDefaults.standard.set("ai", forKey: "settingsPane") })
            }
        }
    }

    private var sendButton: some View {
        let busy = assistant.phase != .idle
        let canSend = ready && !assistant.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return Button {
            if busy { assistant.stop() } else { assistant.send() }
        } label: {
            Image(systemName: busy ? "stop.fill" : "arrow.up")
                .font(.system(size: busy ? 10 : 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 30, height: 30)
                .background(Circle().fill(busy || canSend ? colors.accent : Color.primary.opacity(0.18)))
        }
        .buttonStyle(.plain)
        .disabled(!busy && !canSend)
        .hoverTip(busy ? "停止 esc" : "发送 ↩")
        .accessibilityLabel(busy ? "停止" : "发送")
    }
}

/// Small capsule used for the model and thinking pickers.
struct AIPill: View {
    let text: String
    let accent: Bool
    @Environment(\.kingColors) private var colors

    var body: some View {
        HStack(spacing: 3) {
            Text(text).lineLimit(1)
            Image(systemName: "chevron.down").font(.system(size: 8, weight: .semibold))
        }
        .font(.ui(size: 12))
        .foregroundStyle(accent ? colors.accent : .primary)
        .padding(.horizontal, 10)
        .frame(height: 26)
        .background(Capsule().fill(accent ? colors.accent.opacity(0.1) : Color.primary.opacity(0.05)))
        .overlay(Capsule().strokeBorder(accent ? colors.accent.opacity(0.3) : Color.primary.opacity(0.1)))
        .contentShape(Capsule())
    }
}

/// `/` completion list above the input (spec/v7/13-ai.md §2).
struct AISlashMenu: View {
    let commands: [ACPCommand]
    let selected: Int
    let pick: (ACPCommand) -> Void
    @Environment(\.kingColors) private var colors

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(Array(commands.enumerated()), id: \.element.id) { i, c in
                        Button { pick(c) } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 10) {
                                Text("/" + c.name).font(.ui(size: 12.5, weight: .medium, design: .monospaced))
                                    .foregroundStyle(i == selected ? colors.accent : .primary)
                                Text(c.description).font(.ui(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                                Spacer(minLength: 0)
                                if let h = c.hint { Text(h).font(.ui(size: 11)).foregroundStyle(.tertiary).lineLimit(1) }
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
            .frame(width: 520)
            .frame(maxHeight: min(CGFloat(commands.count) * 29 + 10, 300))
            .background(colors.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            .shadow(color: .black.opacity(0.12), radius: 12, y: 4)
            .onChange(of: selected) { _, i in proxy.scrollTo(i) }
        }
    }
}

/// The 26 pt icon look shared by the composer's buttons and menus (hover fill, accent when on).
struct AIIconLabel: View {
    let symbol: String
    var isOn = false
    var disabled = false
    var hovering = false
    @Environment(\.kingColors) private var colors

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 12.5, weight: .medium))
            .foregroundStyle(isOn ? colors.accent : (disabled ? Color.secondary.opacity(0.5) : Color.secondary))
            .frame(width: 26, height: 26)
            .background(RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(isOn ? colors.accent.opacity(0.12) : (hovering && !disabled ? Color.primary.opacity(0.07) : .clear)))
            .contentShape(Rectangle())
    }
}

/// Uniform 26 pt icon button used in the composer (hover fill, tooltip).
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
