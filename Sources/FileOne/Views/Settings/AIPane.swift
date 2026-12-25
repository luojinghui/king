import SwiftUI
import AppKit
import KingServices
import FileOneCore

/// 设置 → AI (spec/v7/13-ai.md §5).
struct AIPane: View {
    @Bindable var assistant = AIAssistant.shared
    @State private var editing: AIAgentID?
    @State private var editingAPI = false

    var body: some View {
        PaneHeader(title: L("AI Assistant", zh: "AI 助手"), subtitle: L("Connect a model service directly, or use a local CLI. Switch in the chat input.", zh: "可直接连接模型服务，也可使用本机的 CLI。在对话输入框中切换。"))
        SettingsGroup(title: L("Custom API", zh: "自定义 API")) {
            SettingRow(title: L("OpenAI-Compatible API", zh: "OpenAI 兼容接口"), detail: apiDetail) {
                Button(L("Configure…", zh: "配置…")) { editingAPI = true }
                    .controlSize(.small)
                    .disabled(!assistant.loadedAPI)
            }
        }
        .sheet(isPresented: $editingAPI) { ChatAPIConfigSheet() }
        Text(L("The API receives the current message, recent conversation, @-referenced text files, and attachments. It does not automatically upload the current document and cannot modify local files.", zh: "API 会收到当前消息、近期对话、@ 引用的文本文件及附件。不会自动上传当前文档，不能直接修改本机文件。"))
            .font(.ui(size: 11.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.top, 10)

        HStack {
            Text(L("Local CLI Detection", zh: "本机 CLI 检测")).font(.ui(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            Spacer()
            if assistant.detecting {
                ProgressView().controlSize(.mini)
            } else {
                Button { assistant.detect() } label: { Label(L("Detect Again", zh: "重新检测"), systemImage: "arrow.clockwise").font(.ui(size: 11.5)) }
                    .buttonStyle(.link)
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 16)
        SettingsGroup {
            ForEach(AIAgentID.localCLIs) { id in
                row(id, status: assistant.statuses.first { $0.id == id })
            }
        }
        .padding(.top, -10)
        Text(L("Model and thinking level follow each CLI’s own settings by default. After you switch in the input, your choice is remembered.", zh: "模型与思考等级默认跟随各 CLI 自己的设置；在输入框里切换后会记住你的选择。"))
            .font(.ui(size: 11.5)).foregroundStyle(.secondary)
            .padding(.horizontal, 4).padding(.top, 10)
        .onAppear { if !assistant.detecting { assistant.detect() } }
        .sheet(item: $editing) { id in AIAgentConfigSheet(id: id) }
    }

    private var apiDetail: String {
        if let error = assistant.apiLoadError { return error }
        if let config = assistant.apiConfiguration {
            return "\(config.model) · \(config.endpoint.host ?? config.baseURL)"
        }
        return assistant.loadedAPI ? L("Enter the service URL, model ID, and API Key. No CLI install needed.", zh: "填写服务地址、模型 ID 和 API Key 即可使用，无需安装 CLI。") : L("Loading configuration…", zh: "正在读取配置…")
    }

    private func row(_ id: AIAgentID, status: AIAgentStatus?) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Circle().fill(dotColor(status)).frame(width: 8, height: 8)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(id.settingsTitle).font(.ui(size: 13))
                    badge(status)
                }
                Text(detail(id, status))
                    .font(.ui(size: 11.5, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
            }
            Spacer(minLength: 8)
            Button(L("Configure…", zh: "配置…")) { editing = id }.controlSize(.small)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(minHeight: 56)
    }

    private func dotColor(_ s: AIAgentStatus?) -> Color {
        switch s?.state {
        case .ready?: return .green
        default: return Color.primary.opacity(0.25)
        }
    }

    @ViewBuilder private func badge(_ s: AIAgentStatus?) -> some View {
        let (text, tint): (String, Color) = switch s?.state {
        case .ready?: (L("Ready", zh: "已就绪") + (s?.version.map { " · v\($0)" } ?? ""), .green)
        case .missing?: (L("Not Detected", zh: "未检测到"), .secondary)
        case nil: (assistant.detecting ? L("Detecting…", zh: "检测中…") : L("Not Checked", zh: "未检测"), .secondary)
        }
        Text(text)
            .font(.ui(size: 11, weight: .medium))
            .foregroundStyle(tint)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 5))
    }

    private func detail(_ id: AIAgentID, _ s: AIAgentStatus?) -> String {
        let model = assistant.preferredModelName(for: id).map { L("Model: \($0)", zh: "模型：\($0)") } ?? L("Model: Follow CLI Default", zh: "模型：跟随 CLI 默认")
        switch s?.state {
        case .ready?:
            let cmd = ([s?.executable.map { AIToolRow.abbreviate($0.path) } ?? ""] + (s?.arguments ?? [])).joined(separator: " ")
            return "\(cmd) · \(model)"
        default:
            return AIAgentSpec.spec(id).installHint
        }
    }
}

/// 「配置…」: executable path and ACP arguments overrides, and resetting the remembered model.
struct AIAgentConfigSheet: View {
    let id: AIAgentID
    @State private var path = ""
    @State private var args = ""
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let spec = AIAgentSpec.spec(id)
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Configure \(id.settingsTitle)", zh: "配置 \(id.settingsTitle)")).font(.ui(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Executable Path", zh: "可执行文件路径")).font(.ui(size: 12, weight: .medium))
                TextField(spec.launchers.map(\.executable).joined(separator: " / ") + L(" (leave empty to auto-detect)", zh: "（留空则自动检测）"), text: $path)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(L("ACP Launch Arguments", zh: "ACP 启动参数")).font(.ui(size: 12, weight: .medium))
                TextField(spec.launchers[0].arguments.joined(separator: " ").isEmpty ? L("(None)", zh: "（无）") : spec.launchers[0].arguments.joined(separator: " "),
                          text: $args)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                Text(L("Leave empty to use the default arguments.", zh: "留空使用默认参数。")).font(.ui(size: 11)).foregroundStyle(.secondary)
            }
            HStack {
                Button(L("Restore CLI Default Model and Thinking Level", zh: "恢复 CLI 默认模型与思考等级")) { AIAssistant.shared.resetPreferences(for: id) }
                    .disabled(AIAssistant.shared.preferences[id] == nil)
                Spacer()
                Button(L("Cancel", zh: "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Save", zh: "保存")) {
                    AIAssistant.shared.setOverride(AIAgentOverride(path: path, arguments: args), for: id)
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            let o = AIAssistant.shared.override(for: id)
            path = o.path
            args = o.arguments
        }
    }
}

private struct ChatAPIConfigSheet: View {
    @Bindable private var assistant = AIAssistant.shared
    @Environment(\.dismiss) private var dismiss
    @State private var address = ""
    @State private var model = ""
    @State private var key = ""
    @State private var error: String?
    @State private var tested = false
    @State private var testTask: Task<Void, Never>?
    @State private var confirmRemoval = false

    private var busy: Bool { testTask != nil || assistant.savingAPI }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Configure Custom API", zh: "配置自定义 API")).font(.ui(size: 15, weight: .semibold))
            VStack(alignment: .leading, spacing: 6) {
                Text(L("Service URL (Base URL)", zh: "服务地址（Base URL）"))
                TextField("https://api.openai.com/v1", text: $address)
                hint(L("Use an HTTPS URL. /chat/completions is appended automatically. Local services may use HTTP.", zh: "使用 HTTPS 地址，自动补全 /chat/completions。本机服务可用 HTTP。"))
                Text(L("Model ID", zh: "模型 ID")).padding(.top, 6)
                TextField(L("Enter the model ID from your provider", zh: "填写服务商提供的模型 ID"), text: $model)
                Text("API Key").padding(.top, 6)
                SecureField(assistant.apiConfiguration?.apiKey.isEmpty == false ? L("Leave empty to keep the current key. Re-enter it after changing the URL.", zh: "留空沿用原密钥，更改地址后请重新输入") : L("Optional for local services", zh: "本机服务可留空"), text: $key)
                hint(L("Configuration is stored in the macOS Keychain. Testing sends a short message and may incur charges.", zh: "配置保存在 macOS 钥匙串中。测试会发送一条简短消息，可能产生费用。"))
            }
            .font(.ui(size: 12, weight: .medium))
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .onChange(of: [address, model, key]) { tested = false; error = nil }
            if let error {
                Text(error).font(.ui(size: 12)).foregroundStyle(.red)
            } else if tested {
                Label(L("Connected", zh: "连接成功"), systemImage: "checkmark.circle").font(.ui(size: 12)).foregroundStyle(.green)
            }
            HStack {
                if assistant.apiConfiguration != nil {
                    Button(L("Remove…", zh: "移除…"), role: .destructive) { confirmRemoval = true }.disabled(busy)
                }
                Button(L("Test Connection", zh: "测试连接")) { test() }.disabled(busy)
                if busy { ProgressView().controlSize(.small) }
                Spacer()
                Button(L("Cancel", zh: "取消")) { testTask?.cancel(); dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .disabled(assistant.savingAPI)
                Button(L("Save and Use", zh: "保存并使用")) { save() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
        }
        .padding(20)
        .frame(width: 490)
        .onAppear {
            address = assistant.apiConfiguration?.baseURL ?? "https://api.openai.com/v1"
            model = assistant.apiConfiguration?.model ?? ""
        }
        .onDisappear { testTask?.cancel() }
        .alert(L("Remove API Configuration?", zh: "移除 API 配置？"), isPresented: $confirmRemoval) {
            Button(L("Cancel", zh: "取消"), role: .cancel) {}
            Button(L("Remove", zh: "移除"), role: .destructive) { save(remove: true) }
        } message: {
            Text(L("The service URL, model, and key will be deleted from the Keychain. Existing conversations are kept.", zh: "服务地址、模型和密钥将从钥匙串中删除。已有对话仍会保留。"))
        }
    }

    private func hint(_ text: String) -> some View {
        Text(text).font(.ui(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func configuration() throws -> ChatAPIConfiguration {
        try ChatAPIConfiguration(baseURL: address, model: model, apiKey: key, previous: assistant.apiConfiguration)
    }

    private func test() {
        error = nil
        tested = false
        testTask = Task {
            defer { testTask = nil }
            do {
                try await assistant.testAPI(configuration())
                tested = true
            } catch { self.error = error.localizedDescription }
        }
    }

    private func save(remove: Bool = false) {
        Task {
            do {
                try await assistant.saveAPI(remove ? nil : configuration())
                dismiss()
            } catch { self.error = error.localizedDescription }
        }
    }
}
