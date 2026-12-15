import AppKit
import Observation
import FileOneCore
import KingServices

/// One line in the output panel (spec/v7/13-ai.md §4.1).
struct AIItem: Identifiable, Equatable {
    enum Kind: Equatable {
        /// The user's message, with the agent / model / thinking level it was sent with.
        case user(meta: String)
        case assistant
        case thought
        case tool(ACPToolCall)
        case notice(isError: Bool)
    }

    let id = UUID()
    var kind: Kind
    var text: String
}

/// The local AI assistant (spec/v7/13-ai.md r4): detects the agent CLIs, keeps one ACP client per agent
/// and one session for the open document. Conversations are not kept: switching documents stops the
/// turn and clears the panel. Unsaved manual edits always win over the agent's edits.
@MainActor @Observable
final class AIAssistant {
    static let shared = AIAssistant()

    enum Phase: Equatable { case idle, connecting, running, cancelling }

    // MARK: Panel state

    /// Input bar visible (toolbar ✦ AI / ⌘J).
    private(set) var isOpen = false
    var panelExpanded = false
    /// Output panel height as a fraction of the main area (spec: about 1/3).
    var panelFraction: Double { didSet { defaults.set(panelFraction, forKey: "ai.panelFraction") } }
    var diffVisible = false
    /// Bumped to move keyboard focus into the input.
    private(set) var focusRequest = 0
    var inputFocused = false
    var draft = ""

    // MARK: Agents

    private(set) var statuses: [AIAgentStatus] = []
    private(set) var detecting = false
    private(set) var detectedOnce = false
    private(set) var searchPath: [String] = []
    var selectedAgent: AIAgentID { didSet { defaults.set(selectedAgent.rawValue, forKey: "ai.agent") } }
    private(set) var overrides: [AIAgentID: AIAgentOverride]
    /// Options the user picked, per agent (option id → value), re-applied to new sessions.
    private(set) var preferences: [AIAgentID: [String: String]]

    // MARK: Conversation

    private(set) var phase: Phase = .idle
    private(set) var items: [AIItem] = []
    private(set) var options: [ACPConfigOption] = []
    private(set) var commands: [ACPCommand] = []
    /// Document the conversation is about.
    private(set) var documentURL: URL?
    /// Lines changed in the document since the first message (text files), or nil.
    private(set) var change: DocumentChange?
    private(set) var diff: GitFileDiff?

    struct DocumentChange: Equatable {
        var fileName: String
        var added: Int
        var deleted: Int
        /// False for files without a line diff (images, PDF…).
        var hasLineDiff: Bool
    }

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var clients: [AIAgentID: any AIAgentClient] = [:]
    @ObservationIgnored private var connecting: [AIAgentID: Task<any AIAgentClient, Error>] = [:]
    @ObservationIgnored private var session: (agent: AIAgentID, id: String, url: URL)?
    @ObservationIgnored private var sessionTask: Task<Void, Error>?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var cancelWatchdog: Task<Void, Never>?
    @ObservationIgnored private var baseline: Baseline?
    @ObservationIgnored private var diffTask: Task<Void, Never>?
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    /// Increases on every reset so late callbacks from an old conversation are dropped.
    @ObservationIgnored private var generation = 0

    private enum Baseline {
        case text(String)
        case file(Date?, Int64)
        case missing
    }

    private init() {
        let d = UserDefaults.standard
        let f = d.double(forKey: "ai.panelFraction")
        panelFraction = f > 0 ? min(max(f, 0.2), 0.7) : 1.0 / 3.0
        selectedAgent = AIAgentID(rawValue: d.string(forKey: "ai.agent") ?? "") ?? .codex
        overrides = (d.data(forKey: "ai.overrides")).flatMap { try? JSONDecoder().decode([AIAgentID: AIAgentOverride].self, from: $0) } ?? [:]
        preferences = (d.data(forKey: "ai.preferences")).flatMap { try? JSONDecoder().decode([AIAgentID: [String: String]].self, from: $0) } ?? [:]
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { AIAssistant.shared.shutdownAll() }
        }
    }

    private var workspace: Workspace { Workspace.shared }

    // MARK: Opening

    func toggle() {
        if isOpen { close() } else { open() }
    }

    func open() {
        guard workspace.activeDocumentURL != nil else { return }
        isOpen = true
        focusRequest += 1
        detectIfNeeded()
        documentDidChange(workspace.activeDocumentURL)
        prewarm()
    }

    /// Hides the input and the panel; a running turn keeps going.
    func close() {
        isOpen = false
        panelExpanded = false
        diffVisible = false
        inputFocused = false
    }

    var isBusy: Bool { phase != .idle }
    var hasOutput: Bool { !items.isEmpty }

    /// esc: stop generating, else give focus back to the document. Returns whether it was handled.
    func handleEscape() -> Bool {
        if diffVisible { diffVisible = false; return true }
        if phase == .running || phase == .connecting { stop(); return true }
        if inputFocused {
            inputFocused = false
            workspace.window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    // MARK: Detection

    var readyAgents: [AIAgentStatus] { statuses.filter(\.isReady) }
    var currentStatus: AIAgentStatus? { statuses.first { $0.id == selectedAgent } }

    func detectIfNeeded() {
        if !detectedOnce && !detecting { detect() }
    }

    func detect() {
        detecting = true
        let overrides = self.overrides
        detectTask?.cancel()
        detectTask = Task {
            let result = await Task.detached(priority: .utility) { AIDiscoveryService.detectAll(overrides: overrides) }.value
            guard !Task.isCancelled else { return }
            searchPath = result.path
            statuses = result.agents
            detecting = false
            detectedOnce = true
            // Keep the choice on a ready agent.
            if !(currentStatus?.isReady ?? false), let first = readyAgents.first { selectedAgent = first.id }
            // Executables may have changed: restart clients on next use.
            for (id, c) in clients where statuses.first(where: { $0.id == id })?.executable == nil { c.shutdown(); clients[id] = nil }
            if isOpen { prewarm() }
        }
    }

    func setOverride(_ o: AIAgentOverride, for id: AIAgentID) {
        overrides[id] = o.isEmpty ? nil : o
        if let data = try? JSONEncoder().encode(overrides) { defaults.set(data, forKey: "ai.overrides") }
        clients[id]?.shutdown()
        clients[id] = nil
        if session?.agent == id { session = nil }
        detect()
    }

    func override(for id: AIAgentID) -> AIAgentOverride { overrides[id] ?? AIAgentOverride() }

    func resetPreferences(for id: AIAgentID) {
        preferences[id] = nil
        savePreferences()
        if session?.agent == id { session = nil; options = []; prewarm() }
    }

    func preferredModelName(for id: AIAgentID) -> String? { preferences[id]?["model"] }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "ai.preferences") }
    }

    // MARK: Document switching

    /// Called when the open document changes: stop, clear, forget the session (spec r4).
    func documentDidChange(_ url: URL?) {
        let url = url?.standardizedFileURL
        guard url != documentURL else { return }
        resetConversation()
        documentURL = url
        if url == nil { close() } else if isOpen { prewarm() }
    }

    private func resetConversation() {
        generation += 1
        if let s = session, phase == .running || phase == .connecting { clients[s.agent]?.cancel(session: s.id) }
        turnTask?.cancel()
        turnTask = nil
        sessionTask?.cancel()
        sessionTask = nil
        cancelWatchdog?.cancel()
        diffTask?.cancel()
        session = nil
        phase = .idle
        items = []
        options = []
        commands = []
        change = nil
        diff = nil
        baseline = nil
        diffVisible = false
        panelExpanded = false
    }

    func selectAgent(_ id: AIAgentID) {
        guard id != selectedAgent else { return }
        if phase != .idle { stop() }
        selectedAgent = id
        session = nil
        sessionTask = nil
        options = []
        commands = []
        if !items.isEmpty { items.append(AIItem(kind: .notice(isError: false), text: "已切换到 \(id.title)，新的对话从这里开始。")) }
        prewarm()
    }

    // MARK: Context

    private func context(for url: URL) -> ActiveDocumentContext {
        if workspace.libraryRoot.contains(url) {
            return ActiveDocumentContext(file: url, root: workspace.libraryRoot.rootURL, scope: .library)
        }
        if let p = workspace.projectContaining(url) {
            return ActiveDocumentContext(file: url, root: p.rootURL, scope: .project(name: p.name))
        }
        return ActiveDocumentContext(file: url, root: nil, scope: .other)
    }

    /// Files the agent must not change: open documents with unsaved drafts or in manual editing.
    private func protectedPaths() -> Set<String> {
        Set(workspace.sessions.filter { $0.isDirty || $0.isManualEditing }.map { AIWritePolicy.canonical($0.url.path) })
    }

    // MARK: Connecting

    /// Starts the agent and a session for the current document in the background, so `/` commands and
    /// the model list are ready when the user starts typing.
    func prewarm() {
        guard isOpen, documentURL != nil, detectedOnce, currentStatus?.isReady == true else { return }
        Task { try? await ensureSession() }
    }

    private func client(for status: AIAgentStatus, cwd: URL) async throws -> any AIAgentClient {
        if let c = clients[status.id], c.isRunning { return c }
        if let t = connecting[status.id] { return try await t.value }
        let path = searchPath
        let id = status.id
        let task = Task<any AIAgentClient, Error> {
            try await AIAgentClients.start(status, cwd: cwd, path: path, handlers: self.handlers(for: id))
        }
        connecting[id] = task
        defer { connecting[id] = nil }
        let c = try await task.value
        clients[id] = c
        return c
    }

    @discardableResult
    private func ensureSession() async throws -> (any AIAgentClient, String) {
        guard let url = documentURL else { throw AIError.notInstalled("没有打开的文件") }
        guard let status = currentStatus, status.isReady else {
            throw AIError.notInstalled(currentStatus.map { AIAgentSpec.spec($0.id).installHint } ?? "未检测到可用的 AI CLI")
        }
        if let s = session, s.agent == status.id, s.url == url, let c = clients[s.agent], c.isRunning { return (c, s.id) }
        if let t = sessionTask {
            try await t.value
            if let s = session, let c = clients[s.agent] { return (c, s.id) }
        }
        let gen = generation
        let ctx = context(for: url)
        let task = Task<Void, Error> {
            let c = try await client(for: status, cwd: ctx.root)
            let s = try await c.newSession(cwd: ctx.root)
            guard gen == generation, selectedAgent == status.id, documentURL == url else { return }
            session = (status.id, s.id, url)
            options = s.options
            if commands.isEmpty { commands = s.commands }
            await applyPreferences(client: c, session: s.id, agent: status.id)
        }
        sessionTask = task
        defer { if gen == generation { sessionTask = nil } }
        try await task.value
        guard let s = session, let c = clients[s.agent] else { throw CancellationError() }
        return (c, s.id)
    }

    private func applyPreferences(client c: any AIAgentClient, session sid: String, agent: AIAgentID) async {
        for (optionID, value) in preferences[agent] ?? [:] {
            let key = optionID == "model" ? options.first { $0.category == "model" }?.id : optionID
            guard let key, let o = options.first(where: { $0.id == key }), o.currentValue != value,
                  o.choices.contains(where: { $0.value == value }) else { continue }
            if let updated = try? await c.setOption(session: sid, option: o, value: value) { options = updated } else { setLocal(o.id, value) }
        }
    }

    // MARK: Options

    var modelOption: ACPConfigOption? { options.first { $0.category == "model" } }
    var thoughtOption: ACPConfigOption? { options.first { $0.category == "thought_level" } }

    func choose(_ value: String, for option: ACPConfigOption) {
        // Model preferences are stored under "model" so they survive the legacy / config-option split.
        let prefKey = option.category == "model" ? "model" : option.id
        preferences[selectedAgent, default: [:]][prefKey] = value
        savePreferences()
        setLocal(option.id, value)
        guard let s = session, let c = clients[s.agent] else { return }
        Task {
            do {
                if let updated = try await c.setOption(session: s.id, option: option, value: value), session?.id == s.id {
                    options = updated
                }
            } catch {
                items.append(AIItem(kind: .notice(isError: true), text: "无法切换「\(option.name)」：\(error.localizedDescription)"))
            }
        }
    }

    private func setLocal(_ id: String, _ value: String) {
        if let i = options.firstIndex(where: { $0.id == id }) { options[i].currentValue = value }
    }

    /// 「Codex · GPT-5」; before connecting, the CLI default.
    var modelLabel: String {
        let name = modelOption?.currentChoice?.name
        return "\(selectedAgent.title) · \(name ?? "默认")"
    }

    static func thoughtTitle(_ c: ACPConfigOption.Choice) -> String {
        ["none": "关闭", "minimal": "极低", "low": "低", "medium": "中", "high": "高", "xhigh": "超高", "max": "最高", "ultra": "极致", "persistent": "持续"][c.value.lowercased()] ?? c.name
    }

    var thoughtLabel: String? { thoughtOption?.currentChoice.map(Self.thoughtTitle) }

    // MARK: Sending

    /// Why sending is not possible right now, or nil.
    var sendBlocker: String? {
        guard let s = workspace.active, s.url.standardizedFileURL == documentURL else { return nil }
        if s.isDirty && !s.autosaves { return "先保存（⌘S）你的修改，再让 AI 处理" }
        return nil
    }

    func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, phase == .idle, let url = documentURL else { return }
        if let blocker = sendBlocker {
            items.append(AIItem(kind: .notice(isError: true), text: blocker))
            panelExpanded = true
            return
        }
        // Autosaved drafts go to disk first so the agent reads what the user sees.
        if let s = workspace.active, s.url.standardizedFileURL == url, s.autosaves, s.isDirty, s.conflict == nil {
            workspace.save(s)
        }
        if baseline == nil { baseline = captureBaseline(url) }
        draft = ""
        var meta = selectedAgent.title
        if let m = modelOption?.currentChoice?.name { meta += " · \(m)" }
        if let t = thoughtLabel { meta += " · 思考：\(t)" }
        items.append(AIItem(kind: .user(meta: meta), text: text))
        panelExpanded = true
        phase = .connecting
        let gen = generation
        let ctx = context(for: url)
        let protectedNote = protectedPaths().contains(AIWritePolicy.canonical(url.path))
        turnTask = Task {
            do {
                let (c, sid) = try await ensureSession()
                guard gen == generation else { return }
                phase = .running
                let stop = try await c.prompt(session: sid, blocks: ctx.promptBlocks(userText: text, protectedNote: protectedNote))
                guard gen == generation else { return }
                if stop == "cancelled" {
                    items.append(AIItem(kind: .notice(isError: false), text: "已停止"))
                } else if stop == "max_tokens" || stop == "max_turn_requests" {
                    items.append(AIItem(kind: .notice(isError: true), text: "输出达到上限，已停止。"))
                } else if stop == "refusal" {
                    items.append(AIItem(kind: .notice(isError: true), text: "AI 拒绝了这个请求。"))
                }
            } catch {
                guard gen == generation, !(error is CancellationError) else { return }
                items.append(AIItem(kind: .notice(isError: true), text: describe(error)))
            }
            guard gen == generation else { return }
            finishTurn()
        }
    }

    func stop() {
        guard phase == .running || phase == .connecting else { return }
        guard let s = session, let c = clients[s.agent] else {
            // Still connecting: drop the turn.
            turnTask?.cancel()
            generation += 1
            items.append(AIItem(kind: .notice(isError: false), text: "已停止"))
            finishTurn()
            return
        }
        phase = .cancelling
        c.cancel(session: s.id)
        let gen = generation
        cancelWatchdog = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard gen == generation, phase == .cancelling else { return }
            // The agent ignored the cancel: stop the process; it restarts on the next message.
            c.shutdown()
            clients[s.agent] = nil
            session = nil
            generation += 1
            items.append(AIItem(kind: .notice(isError: false), text: "已停止"))
            finishTurn()
        }
    }

    private func finishTurn() {
        cancelWatchdog?.cancel()
        phase = .idle
        turnTask = nil
        // Pick up the agent's changes: reload open documents and the trees.
        workspace.checkDiskChanges()
        workspace.libraryRoot.refresh()
        if case .project(let id, _) = workspace.location { ProjectModels.shared.model(id, workspace: workspace).refresh() }
        refreshChange()
    }

    private func describe(_ error: Error) -> String {
        let msg = error.localizedDescription
        let lower = msg.lowercased()
        if lower.contains("auth") || msg.contains("登录") {
            return "\(selectedAgent.title) 需要先登录：在终端运行 \(AIAgentSpec.spec(selectedAgent).loginCommand)"
        }
        return msg
    }

    // MARK: Agent callbacks

    nonisolated private func handlers(for agent: AIAgentID) -> AIAgentHandlers {
        AIAgentHandlers(
            update: { sid, update in
                Task { @MainActor in AIAssistant.shared.receive(update, session: sid) }
            },
            permission: { sid, call, options in
                await AIAssistant.shared.permission(call, options: options, session: sid)
            },
            readFile: { path, line, limit in
                let text = try await Task.detached { () throws -> String in
                    let url = URL(fileURLWithPath: path)
                    if let t = try? FileService.load(url).decoded?.text { return t }
                    return try String(contentsOf: url, encoding: .utf8)
                }.value
                guard line != nil || limit != nil else { return text }
                let lines = text.components(separatedBy: "\n")
                let start = max((line ?? 1) - 1, 0)
                let end = limit.map { min(start + $0, lines.count) } ?? lines.count
                return start < end ? lines[start..<end].joined(separator: "\n") : ""
            },
            writeFile: { path, content in
                try await AIAssistant.shared.write(path: path, content: content)
            },
            exited: { code, stderr in
                Task { @MainActor in AIAssistant.shared.agentExited(agent, code: code, stderr: stderr) }
            })
    }

    private func receive(_ update: ACPUpdate, session sid: String) {
        guard sid == session?.id else { return }
        switch update {
        case .message(let t): appendText(t, kind: .assistant)
        case .thought(let t): appendText(t, kind: .thought)
        case .toolCall(let call), .toolCallUpdate(let call):
            if let i = items.lastIndex(where: { if case .tool(let c) = $0.kind { return c.id == call.id }; return false }),
               case .tool(let old) = items[i].kind {
                let merged = old.merging(call)
                items[i].kind = .tool(merged)
                if merged.isFinished && merged.mayWrite { scheduleChangeRefresh() }
            } else {
                items.append(AIItem(kind: .tool(call), text: ""))
            }
        case .commands(let list): commands = list
        case .configOptions(let list): if !list.isEmpty { options = list }
        case .other: break
        }
    }

    private func appendText(_ t: String, kind: AIItem.Kind) {
        guard !t.isEmpty else { return }
        if let last = items.indices.last, items[last].kind == kind {
            items[last].text += t
        } else {
            items.append(AIItem(kind: kind, text: t))
        }
    }

    private func permission(_ call: ACPToolCall, options: [ACPPermissionOption], session sid: String) -> String? {
        let decision = AIWritePolicy.decide(call, protected: protectedPaths())
        if case .rejectProtected(let paths) = decision, sid == session?.id {
            let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "、")
            items.append(AIItem(kind: .notice(isError: true), text: "已阻止 AI 修改 \(names)：你有未保存的手动编辑，以手动编辑为准。"))
        }
        return AIWritePolicy.option(for: decision, in: options)
    }

    private func write(path: String, content: String) async throws {
        if case .rejectProtected = AIWritePolicy.decideWrite(path: path, protected: protectedPaths()) {
            let name = URL(fileURLWithPath: path).lastPathComponent
            items.append(AIItem(kind: .notice(isError: true), text: "已阻止 AI 修改 \(name)：你有未保存的手动编辑，以手动编辑为准。"))
            throw AIError.rpc(code: -32000, message: "用户正在手动编辑 \(name)，修改被拒绝。请把建议写在回复里。")
        }
        let url = URL(fileURLWithPath: path)
        try await Task.detached {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        }.value
        workspace.checkDiskChanges()
        scheduleChangeRefresh()
    }

    private func agentExited(_ agent: AIAgentID, code: Int32, stderr: String) {
        clients[agent] = nil
        guard session?.agent == agent else { return }
        session = nil
        if phase != .idle || code != 0 {
            let tail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").suffix(3).joined(separator: "\n")
            items.append(AIItem(kind: .notice(isError: true), text: tail.isEmpty ? "\(agent.title) 已退出" : "\(agent.title) 已退出：\(tail)"))
            generation += 1
            finishTurn()
        }
    }

    func shutdownAll() {
        clients.values.forEach { $0.shutdown() }
        clients = [:]
    }

    // MARK: Changes

    private func captureBaseline(_ url: URL) -> Baseline {
        guard let snap = try? FileService.load(url) else { return .missing }
        if let text = snap.decoded?.text { return .text(text) }
        return .file(snap.modificationDate, snap.size)
    }

    private func scheduleChangeRefresh() {
        diffTask?.cancel()
        diffTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            refreshChange()
        }
    }

    /// Compares the document with its state before the first message.
    func refreshChange() {
        guard let url = documentURL, let baseline else { return }
        let gen = generation
        let name = url.lastPathComponent
        diffTask = Task {
            let result: (DocumentChange?, GitFileDiff?) = await Task.detached(priority: .userInitiated) {
                let snap = try? FileService.load(url)
                switch baseline {
                case .text(let old):
                    guard let new = snap?.decoded?.text else {
                        return snap == nil ? (DocumentChange(fileName: name, added: 0, deleted: LineDiff.lines(old).count, hasLineDiff: false), nil) : (nil, nil)
                    }
                    let d = LineDiff.diff(old: old, new: new)
                    return d.hasChanges ? (DocumentChange(fileName: name, added: d.addedCount, deleted: d.deletedCount, hasLineDiff: true), d) : (nil, nil)
                case .file(let date, let size):
                    guard let snap else { return (DocumentChange(fileName: name, added: 0, deleted: 0, hasLineDiff: false), nil) }
                    let changed = snap.modificationDate != date || snap.size != size
                    return changed ? (DocumentChange(fileName: name, added: 0, deleted: 0, hasLineDiff: false), nil) : (nil, nil)
                case .missing:
                    return snap == nil ? (nil, nil) : (DocumentChange(fileName: name, added: 0, deleted: 0, hasLineDiff: false), nil)
                }
            }.value
            guard gen == generation, !Task.isCancelled else { return }
            change = result.0
            diff = result.1
            if diff == nil { diffVisible = false }
        }
    }

    func toggleDiff() {
        guard diff != nil else { return }
        diffVisible.toggle()
    }
}
