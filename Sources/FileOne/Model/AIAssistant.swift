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
    /// Output panel height as a fraction of the main area (spec: about 1/3; dragged sizes are kept).
    var panelFraction: Double { didSet { defaults.set(panelFraction, forKey: "ai.panelFraction") } }
    /// The one-click tall size (4/5 of the main area).
    var panelLarge: Bool { didSet { defaults.set(panelLarge, forKey: "ai.panelLarge") } }
    static let largeFraction = 0.8
    static let fractionRange = 0.18...0.92
    var currentFraction: Double { panelLarge ? Self.largeFraction : panelFraction }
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
    private(set) var items: [AIItem] = [] {
        didSet { if hasOutput == items.isEmpty { hasOutput = !items.isEmpty } }
    }
    /// Kept separately so views that only need "is there output" don't redraw on every streamed chunk.
    private(set) var hasOutput = false
    /// Starting the CLI / creating the session in the background.
    private(set) var warming = false

    // MARK: History

    /// Past conversations (newest first, at most 10).
    private(set) var historyRecords: [AIHistoryRecord] = []
    /// A past conversation shown read-only in the panel.
    private(set) var viewingHistory: AIHistoryRecord?
    private(set) var historyItems: [AIItem] = []
    /// What the panel shows.
    var displayedItems: [AIItem] { viewingHistory == nil ? items : historyItems }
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
    @ObservationIgnored private let history = AIHistoryStore()
    @ObservationIgnored private var conversationID = UUID()
    /// Turns sent in the current agent session (0 → the next prompt carries the earlier conversation).
    @ObservationIgnored private var sessionTurns = 0
    /// Streamed text not yet shown; flushed at most every `flushInterval` so the UI isn't redrawn per token.
    @ObservationIgnored private var pendingText: [(kind: AIItem.Kind, text: String)] = []
    @ObservationIgnored private var flushScheduled = false
    /// The current turn changed (or may have changed) files: refresh trees when it ends.
    @ObservationIgnored private var turnWrote = false
    static let flushInterval: UInt64 = 80_000_000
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
        panelFraction = f > 0 ? min(max(f, Self.fractionRange.lowerBound), Self.fractionRange.upperBound) : 1.0 / 3.0
        panelLarge = d.bool(forKey: "ai.panelLarge")
        selectedAgent = AIAgentID(rawValue: d.string(forKey: "ai.agent") ?? "") ?? .codex
        overrides = (d.data(forKey: "ai.overrides")).flatMap { try? JSONDecoder().decode([AIAgentID: AIAgentOverride].self, from: $0) } ?? [:]
        preferences = (d.data(forKey: "ai.preferences")).flatMap { try? JSONDecoder().decode([AIAgentID: [String: String]].self, from: $0) } ?? [:]
        historyRecords = history.records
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
        saveHistory()
        flushText()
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
        viewingHistory = nil
        historyItems = []
        conversationID = UUID()
        sessionTurns = 0
    }

    /// 新对话: keeps the document and the agent, clears the panel (the old one goes to history).
    func newConversation() {
        if phase != .idle { stop() }
        let url = documentURL
        resetConversation()
        documentURL = url
        panelExpanded = false
        focusRequest += 1
        prewarm()
    }

    func selectAgent(_ id: AIAgentID) {
        guard id != selectedAgent else { return }
        if phase != .idle { stop() }
        selectedAgent = id
        session = nil
        sessionTask = nil
        options = []
        commands = []
        if hasOutput { appendItem(AIItem(kind: .notice(isError: false), text: "已切换到 \(id.title)，下一条消息会带上之前的对话。")) }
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
        guard isOpen, documentURL != nil, detectedOnce, currentStatus?.isReady == true, session == nil else { return }
        warming = true
        Task {
            _ = try? await ensureSession()
            warming = false
        }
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
            sessionTurns = 0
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
                appendItem(AIItem(kind: .notice(isError: true), text: "无法切换「\(option.name)」：\(error.localizedDescription)"))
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
        closeHistory()
        if let blocker = sendBlocker {
            appendItem(AIItem(kind: .notice(isError: true), text: blocker))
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
        let earlier = transcript()
        appendItem(AIItem(kind: .user(meta: meta), text: text))
        panelExpanded = true
        phase = .connecting
        turnWrote = false
        let gen = generation
        let ctx = context(for: url)
        let protectedNote = protectedPaths().contains(AIWritePolicy.canonical(url.path))
        turnTask = Task {
            do {
                let (c, sid) = try await ensureSession()
                guard gen == generation else { return }
                phase = .running
                // A fresh session (first message, or after switching CLI) gets the conversation so far.
                let carried = sessionTurns == 0 ? earlier : nil
                sessionTurns += 1
                let stop = try await c.prompt(session: sid, blocks: ctx.promptBlocks(userText: text, protectedNote: protectedNote,
                                                                                     earlierConversation: carried))
                guard gen == generation else { return }
                if stop == "cancelled" {
                    appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
                } else if stop == "max_tokens" || stop == "max_turn_requests" {
                    appendItem(AIItem(kind: .notice(isError: true), text: "输出达到上限，已停止。"))
                } else if stop == "refusal" {
                    appendItem(AIItem(kind: .notice(isError: true), text: "AI 拒绝了这个请求。"))
                }
            } catch {
                guard gen == generation, !(error is CancellationError) else { return }
                appendItem(AIItem(kind: .notice(isError: true), text: describe(error)))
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
            appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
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
            appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
            finishTurn()
        }
    }

    private func finishTurn() {
        flushText()
        cancelWatchdog?.cancel()
        phase = .idle
        saveHistory()
        turnTask = nil
        // Pick up the agent's changes: reload open documents; rebuild trees only when files may have changed.
        workspace.checkDiskChanges()
        if turnWrote {
            turnWrote = false
            if case .project(let id, _) = workspace.location {
                ProjectModels.shared.model(id, workspace: workspace).refresh()
            } else {
                workspace.libraryRoot.refresh()
            }
        }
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
            flushText()
            if let i = items.lastIndex(where: { if case .tool(let c) = $0.kind { return c.id == call.id }; return false }),
               case .tool(let old) = items[i].kind {
                let merged = old.merging(call)
                if merged.mayWrite { turnWrote = true }
                items[i].kind = .tool(merged)
                if merged.isFinished && merged.mayWrite { scheduleChangeRefresh() }
            } else {
                if call.mayWrite { turnWrote = true }
                appendItem(AIItem(kind: .tool(call), text: ""))
            }
        case .commands(let list): commands = list
        case .configOptions(let list): if !list.isEmpty { options = list }
        case .other: break
        }
    }

    private func appendText(_ t: String, kind: AIItem.Kind) {
        guard !t.isEmpty else { return }
        if let last = pendingText.indices.last, pendingText[last].kind == kind {
            pendingText[last].text += t
        } else {
            pendingText.append((kind, t))
        }
        guard !flushScheduled else { return }
        flushScheduled = true
        Task {
            try? await Task.sleep(nanoseconds: Self.flushInterval)
            flushText()
        }
    }

    /// Moves buffered chunks into `items` in one mutation.
    private func flushText() {
        flushScheduled = false
        guard !pendingText.isEmpty else { return }
        var list = items
        for p in pendingText {
            if let last = list.indices.last, list[last].kind == p.kind {
                list[last].text += p.text
            } else {
                list.append(AIItem(kind: p.kind, text: p.text))
            }
        }
        pendingText = []
        items = list
    }

    /// Appends a non-text item after any buffered text, keeping the order.
    private func appendItem(_ item: AIItem) {
        flushText()
        items.append(item)
    }

    // MARK: History

    /// The conversation so far as plain text (user / AI turns), for a new session after switching CLI.
    private func transcript(limit: Int = 8000) -> String? {
        var parts: [String] = []
        var agentName = selectedAgent.title
        for item in items {
            switch item.kind {
            case .user(let meta):
                agentName = meta.components(separatedBy: " · 思考").first ?? meta
                parts.append("用户：\(item.text)")
            case .assistant:
                parts.append("\(agentName)：\(item.text)")
            default: break
            }
        }
        guard !parts.isEmpty else { return nil }
        let text = parts.joined(separator: "\n\n")
        return text.count > limit ? "…" + String(text.suffix(limit)) : text
    }

    private func saveHistory() {
        guard let url = documentURL, items.contains(where: { if case .user = $0.kind { return true }; return false }) else { return }
        var metas: [String] = []
        for item in items {
            if case .user(let meta) = item.kind {
                let m = meta.components(separatedBy: " · 思考").first ?? meta
                if !metas.contains(m) { metas.append(m) }
            }
        }
        let firstUser = items.first { if case .user = $0.kind { return true }; return false }?.text ?? ""
        history.save(AIHistoryRecord(id: conversationID, updated: Date(), filePath: url.path,
                                     title: String(firstUser.prefix(80)), agents: metas,
                                     entries: AIHistoryRecord.entries(items)))
        historyRecords = history.records
    }

    func showHistory(_ record: AIHistoryRecord) {
        flushText()
        viewingHistory = record
        historyItems = record.items
        diffVisible = false
        panelExpanded = true
    }

    func closeHistory() {
        guard viewingHistory != nil else { return }
        viewingHistory = nil
        historyItems = []
    }

    func deleteHistory(_ id: UUID) {
        history.remove(id)
        historyRecords = history.records
        if viewingHistory?.id == id { closeHistory() }
    }

    func clearHistory() {
        history.clear()
        historyRecords = []
        closeHistory()
    }

    private func permission(_ call: ACPToolCall, options: [ACPPermissionOption], session sid: String) -> String? {
        let decision = AIWritePolicy.decide(call, protected: protectedPaths())
        if case .rejectProtected(let paths) = decision, sid == session?.id {
            let names = paths.map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: "、")
            appendItem(AIItem(kind: .notice(isError: true), text: "已阻止 AI 修改 \(names)：你有未保存的手动编辑，以手动编辑为准。"))
        }
        return AIWritePolicy.option(for: decision, in: options)
    }

    private func write(path: String, content: String) async throws {
        if case .rejectProtected = AIWritePolicy.decideWrite(path: path, protected: protectedPaths()) {
            let name = URL(fileURLWithPath: path).lastPathComponent
            appendItem(AIItem(kind: .notice(isError: true), text: "已阻止 AI 修改 \(name)：你有未保存的手动编辑，以手动编辑为准。"))
            throw AIError.rpc(code: -32000, message: "用户正在手动编辑 \(name)，修改被拒绝。请把建议写在回复里。")
        }
        let url = URL(fileURLWithPath: path)
        try await Task.detached {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        }.value
        turnWrote = true
        workspace.checkDiskChanges()
        scheduleChangeRefresh()
    }

    private func agentExited(_ agent: AIAgentID, code: Int32, stderr: String) {
        clients[agent] = nil
        guard session?.agent == agent else { return }
        session = nil
        if phase != .idle || code != 0 {
            let tail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").suffix(3).joined(separator: "\n")
            appendItem(AIItem(kind: .notice(isError: true), text: tail.isEmpty ? "\(agent.title) 已退出" : "\(agent.title) 已退出：\(tail)"))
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
