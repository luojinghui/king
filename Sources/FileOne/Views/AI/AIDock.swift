import SwiftUI
import AppKit
import KingServices

/// Bottom of the main area while the assistant is open (spec/v7/13-ai.md §2, §4): the expandable output
/// panel above the input bar.
struct AIDock: View {
    @Bindable var assistant: AIAssistant
    /// Height of the main area, for the panel's 1/3 default.
    let availableHeight: CGFloat
    @Environment(\.kingColors) private var colors

    var body: some View {
        VStack(spacing: 0) {
            if assistant.panelExpanded {
                AIOutputPanel(assistant: assistant, availableHeight: availableHeight)
                    .frame(height: max(160, min(availableHeight * 0.7, availableHeight * assistant.panelFraction)))
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            AIInputBar(assistant: assistant)
                .padding(.horizontal, 24)
                .padding(.top, 10)
                .padding(.bottom, 14)
                .frame(maxWidth: .infinity)
                .background(colors.win)
                .overlay(alignment: .top) {
                    if !assistant.panelExpanded { Rectangle().fill(Color.chromeLine).frame(height: 1) }
                }
        }
        .animation(.easeOut(duration: 0.18), value: assistant.panelExpanded)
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
        VStack(alignment: .leading, spacing: 8) {
            TextField(placeholder, text: $assistant.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.ui(size: 13.5))
                .lineLimit(1...8)
                .focused($focused)
                .disabled(!ready)
                .onKeyPress(phases: .down, action: handleKey)
                .accessibilityLabel("向 AI 提问")
            HStack(spacing: 6) {
                if ready {
                    modelMenu
                    if let t = assistant.thoughtOption { thoughtMenu(t) }
                } else {
                    unavailable
                }
                Spacer(minLength: 8)
                if assistant.hasOutput {
                    ToolbarButton(symbol: assistant.panelExpanded ? "chevron.down" : "chevron.up",
                                  help: assistant.panelExpanded ? "收起输出" : "展开输出") {
                        assistant.panelExpanded.toggle()
                    }
                }
                sendButton
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 12)
        .padding(.bottom, 8)
        .frame(maxWidth: 920)
        .background(colors.paper, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(focused ? colors.accent.opacity(0.45) : Color.primary.opacity(0.12)))
        .shadow(color: .black.opacity(0.06), radius: 10, y: 3)
        .overlay(alignment: .topLeading) {
            if !slashMatches.isEmpty {
                AISlashMenu(commands: slashMatches, selected: min(slashIndex, slashMatches.count - 1)) { pick($0, run: false) }
                    .alignmentGuide(.top) { $0[.bottom] + 8 }
            }
        }
        .onChange(of: assistant.focusRequest) { focused = true }
        .onChange(of: focused) { _, f in assistant.inputFocused = f }
        .onChange(of: assistant.inputFocused) { _, f in if !f { focused = false } }
        .onChange(of: assistant.draft) { slashIndex = 0 }
        .onAppear { focused = true }
    }

    private var placeholder: String {
        guard ready else { return "未检测到可用的 AI CLI" }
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
            if assistant.phase == .idle { assistant.send() }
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
        if assistant.detecting || !assistant.detectedOnce {
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("正在检测本机 AI CLI…").font(.ui(size: 11.5)).foregroundStyle(.secondary)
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
                .frame(width: 28, height: 28)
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
        .frame(height: 24)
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
