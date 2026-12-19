import AppKit
import Observation
import FileOneCore
import KingServices

/// The local AI hub (spec/v7/13-ai.md, 14-agents.md): detects the agent CLIs, keeps one process per CLI,
/// routes events to conversations by session id, owns the floating dock's state and every conversation
/// on disk. Conversations run in the background; leaving a place never stops them.
@MainActor @Observable
final class AIAssistant {
    static let shared = AIAssistant()

    // MARK: Dock state

    /// Dock visible (toolbar ✦ AI / ⌘J).
    private(set) var isOpen = false
    var panelExpanded = false
    /// Output panel height as a fraction of the main area (about 1/3; dragged sizes are kept).
    var panelFraction: Double { didSet { defaults.set(panelFraction, forKey: "ai.panelFraction") } }
    /// The one-click tall size (4/5 of the main area).
    var panelLarge: Bool { didSet { defaults.set(panelLarge, forKey: "ai.panelLarge") } }
    static let largeFraction = 0.8
    static let fractionRange = 0.18...0.92
    var currentFraction: Double { panelLarge ? Self.largeFraction : panelFraction }
    /// The dock conversation's diff replaces the content.
    var diffVisible = false
    /// Bumped to move keyboard focus into the input.
    private(set) var focusRequest = 0
    var inputFocused = false

    /// The conversation of the place on screen (spec 14 §4.1 「位置对话」).
    private(set) var dock: AgentConversation?
    /// The blank conversation of the 「新对话」 page.
    private(set) var newPage: AgentConversation?

    // MARK: Agents

    private(set) var statuses: [AIAgentStatus] = []
    private(set) var apiConfiguration: ChatAPIConfiguration?
    private(set) var apiLoadError: String?
    private(set) var loadedAPI = false
    private(set) var savingAPI = false
    @ObservationIgnored private let keychain = ChatAPIKeychain()
    private(set) var detecting = false
    private(set) var detectedOnce = false
    private(set) var searchPath: [String] = []
    /// Provider for new conversations (the last one picked).
    var selectedAgent: AIAgentID { didSet { defaults.set(selectedAgent.rawValue, forKey: "ai.agent") } }
    private(set) var overrides: [AIAgentID: AIAgentOverride]
    /// Options the user picked, per agent (option id → value), re-applied to new sessions.
    private(set) var preferences: [AIAgentID: [String: String]]

    // MARK: Conversations

    @ObservationIgnored let store = AgentStore()
    /// Index rows, newest first (sidebar, list).
    private(set) var summaries: [AgentSummary] = []
    /// Conversations executing or queued.
    private(set) var runningCount = 0
    /// Whether the most recently finished turn failed; the sidebar mascot only cheers for successes (spec 15 §3).
    private(set) var lastFinishFailed = false
    /// 「✓ 标题 · 查看」 after a background turn ends (spec §4.1).
    private(set) var toast: AgentToast?

    struct AgentToast: Equatable, Identifiable {
        let id = UUID()
        var conversation: UUID
        var title: String
        var failed: Bool
    }

    /// At most this many conversations execute at once; the rest queue (spec §4.1).
    static let concurrencyLimit = 4

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var clients: [AIAgentID: any AIAgentClient] = [:]
    @ObservationIgnored private var connecting: [AIAgentID: Task<any AIAgentClient, Error>] = [:]
    @ObservationIgnored private var loaded: [UUID: AgentConversation] = [:]
    /// session id → conversation id
    @ObservationIgnored private var owners: [String: UUID] = [:]
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    /// `searchPath` came from the login shell during this launch (not from the cache).
    @ObservationIgnored private var shellPathFresh = false
    @ObservationIgnored private var active = 0
    @ObservationIgnored private var waiting: [CheckedContinuation<Void, Never>] = []
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    private init() {
        let d = UserDefaults.standard
        let f = d.double(forKey: "ai.panelFraction")
        panelFraction = f > 0 ? min(max(f, Self.fractionRange.lowerBound), Self.fractionRange.upperBound) : 1.0 / 3.0
        panelLarge = d.bool(forKey: "ai.panelLarge")
        selectedAgent = AIAgentID(rawValue: d.string(forKey: "ai.agent") ?? "") ?? .codex
        overrides = (d.data(forKey: "ai.overrides")).flatMap { try? JSONDecoder().decode([AIAgentID: AIAgentOverride].self, from: $0) } ?? [:]
        preferences = (d.data(forKey: "ai.preferences")).flatMap { try? JSONDecoder().decode([AIAgentID: [String: String]].self, from: $0) } ?? [:]
        store.markRunningInterrupted()
        migrateLegacyHistory()
        summaries = store.summaries
    }

    private var workspace: Workspace { Workspace.shared }

    // MARK: Opening

    func toggle() {
        if workspace.aiAnchor == nil { workspace.go(.agent(nil)); return }
        if isOpen { close() } else { open() }
    }

    /// Set when the dock should take focus as soon as its input appears.
    var pendingFocus = false

    /// Shows the dock for the place on screen; where there is none (Agents pages), opens 「新对话」.
    func open() {
        guard let anchor = workspace.aiAnchor else {
            workspace.go(.agent(nil))
            return
        }
        isOpen = true
        focusRequest += 1
        pendingFocus = true
        detectIfNeeded()
        placeDidChange(anchor)
        dock?.prewarm()
    }

    /// Hides the dock; running turns keep going.
    func close() {
        isOpen = false
        panelExpanded = false
        diffVisible = false
        inputFocused = false
    }

    func focusInput() { focusRequest += 1 }

    var isBusy: Bool { runningCount > 0 }

    /// esc: close the diff, else stop the dock's turn, else give focus back. Returns whether it was handled.
    func handleEscape() -> Bool {
        if diffVisible { diffVisible = false; return true }
        if inputFocused, let d = dock, d.isBusy { d.stop(); return true }
        if inputFocused {
            inputFocused = false
            workspace.window?.makeFirstResponder(nil)
            return true
        }
        return false
    }

    // MARK: Places

    /// The place on screen changed: the dock shows that place's conversation (spec 14 §4.1).
    func placeDidChange(_ anchor: AgentAnchor?) {
        diffVisible = false
        guard let anchor else { return }
        if let d = dock, d.anchor.placeKey == anchor.placeKey {
            if d.isBlank { d.reanchor(anchor) }
            return
        }
        // A blank dock conversation simply moves along.
        if let d = dock, d.isBlank, !d.isBusy, d.draft.isEmpty, d.attachments.isEmpty {
            if let existing = recentConversation(at: anchor) { setDock(existing) } else { d.reanchor(anchor) }
            return
        }
        setDock(recentConversation(at: anchor) ?? AgentConversation(anchor: anchor, agent: selectedAgent))
    }

    /// The conversation shown at a place: running, unread, or updated in the last 24 hours.
    private func recentConversation(at anchor: AgentAnchor) -> AgentConversation? {
        let key = anchor.placeKey
        let cutoff = Date().addingTimeInterval(-24 * 3600)
        guard let s = summaries.first(where: { $0.anchor.placeKey == key && ($0.status == .running || $0.unread || $0.updated > cutoff) })
        else { return nil }
        return conversation(s.id)
    }

    private func setDock(_ c: AgentConversation) {
        dock = c
        panelExpanded = isOpen && c.hasOutput && (c.isBusy || c.unread)
        if isOpen { c.unread = false }
        if isOpen { c.prewarm() }
    }

    /// Shows a conversation in the dock at its own place (「来自 xx ↗」, 「在原位置继续」, spec 14 §9.3).
    func continueInPlace(_ c: AgentConversation) {
        if let loc = workspace.location(for: c.anchor) { workspace.go(loc) }
        isOpen = true
        setDock(c)
        panelExpanded = true
        c.unread = false
        focusRequest += 1
    }

    /// 「新对话」 in the dock: a fresh conversation at the same place.
    func newDockConversation() {
        guard let anchor = workspace.aiAnchor ?? dock?.anchor else { return }
        diffVisible = false
        let c = AgentConversation(anchor: anchor, agent: selectedAgent)
        dock = c
        panelExpanded = false
        focusRequest += 1
        c.prewarm()
    }

    /// Picks a conversation from the dock's history menu: here → the dock; elsewhere → its page.
    func openFromHistory(_ id: UUID) {
        guard let c = conversation(id) else { return }
        if let a = workspace.aiAnchor, a.placeKey == c.anchor.placeKey {
            setDock(c)
            panelExpanded = true
            c.unread = false
        } else {
            workspace.go(.agent(id))
        }
    }

    /// The blank conversation behind the 「新对话」 page.
    func newPageConversation() -> AgentConversation {
        if let c = newPage, c.isBlank { return c }
        let c = AgentConversation(anchor: .none, agent: selectedAgent)
        newPage = c
        return c
    }

    /// The 「新对话」 page sent its first message: it becomes a regular conversation page.
    func newPageDidStart(_ c: AgentConversation) {
        guard newPage === c else { return }
        newPage = nil
        workspace.replaceLocation(.agent(c.id))
    }

    // MARK: Conversations

    /// A conversation by id, loaded from disk on first use.
    func conversation(_ id: UUID) -> AgentConversation? {
        if let c = loaded[id] { return c }
        if dock?.id == id { return dock }
        if newPage?.id == id { return newPage }
        guard let r = store.load(id) else { return nil }
        let c = AgentConversation(record: r, store: store)
        loaded[id] = c
        return c
    }

    func save(_ c: AgentConversation) {
        loaded[c.id] = c
        store.save(c.record)
        summaries = store.summaries
    }

    func saveSummary(_ c: AgentConversation) {
        guard store.summary(c.id) != nil else { return }
        store.update(c.summaryRow)
        summaries = store.summaries
    }

    func rename(_ id: UUID, to title: String) {
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let c = conversation(id) else { return }
        c.title = t
        c.saveNow()
    }

    func delete(_ id: UUID) {
        if let c = loaded[id] ?? (dock?.id == id ? dock : nil) {
            c.stop()
            if let sid = c.sessionID { unregister(session: sid) }
        }
        loaded[id] = nil
        store.delete(id)
        summaries = store.summaries
        if dock?.id == id { dock = nil; if let a = workspace.aiAnchor { placeDidChange(a) } }
        if case .agent(id) = workspace.location { workspace.replaceLocation(.agents) }
    }

    func stopConversation(_ id: UUID) { conversation(id)?.stop() }

    func markRead(_ id: UUID) {
        guard let c = conversation(id), c.unread else { return }
        c.unread = false
    }

    /// Whether the user is looking at the conversation right now (no blue dot, no toast).
    private func isVisible(_ c: AgentConversation) -> Bool {
        guard NSApp.isActive else { return false }
        if case .agent(c.id) = workspace.location { return true }
        return isOpen && panelExpanded && dock === c && workspace.aiAnchor != nil
    }

    func conversationStarted(_ c: AgentConversation) {
        loaded[c.id] = c
        runningCount = busyConversations.count
        newPageDidStart(c)
    }

    func conversationFinished(_ c: AgentConversation, failed: Bool) {
        lastFinishFailed = failed
        runningCount = busyConversations.count
        if !isVisible(c) {
            c.unread = true
            showToast(AgentToast(conversation: c.id, title: c.displayTitle, failed: failed))
        }
    }

    private func showToast(_ t: AgentToast) {
        toast = t
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 4_000_000_000)
            guard !Task.isCancelled else { return }
            toast = nil
        }
    }

    func dismissToast() { toast = nil }

    /// Paths of rename / move: anchors and references follow.
    func documentDidMove(from old: URL, to new: URL) {
        let o = old.standardizedFileURL.path, n = new.standardizedFileURL.path
        for c in loaded.values { c.replacePath(o, with: n) }
        if let d = dock, loaded[d.id] == nil { d.replacePath(o, with: n) }
        for s in summaries where s.anchor.path == o || (s.anchor.path?.hasPrefix(o + "/") ?? false) {
            var row = s
            row.anchor = s.anchor.replacingPath(o, with: n)
            store.update(row)
        }
        summaries = store.summaries
    }

    /// Quitting: running turns become 「中断」 (spec §4.3).
    func interruptAllForQuit() {
        for c in loaded.values where c.isBusy { c.interruptForQuit() }
        if let d = dock, d.isBusy { d.interruptForQuit() }
        shutdownAll()
        store.flush()
    }

    /// Paths an agent is writing right now (autosave pauses for them).
    func isAgentWriting(_ url: URL) -> Bool {
        let p = AIWritePolicy.canonical(url.path)
        return busyConversations.contains { $0.writingPaths.contains(p) }
    }

    var busyConversations: [AgentConversation] {
        var list = Array(loaded.values.filter(\.isBusy))
        if let d = dock, d.isBusy, !list.contains(where: { $0 === d }) { list.append(d) }
        return list
    }

    /// The agent changed a file the user had unsaved text in: the running conversation keeps a backup.
    func agentOverwrote(_ url: URL, draft: String, newText: String) {
        let p = AIWritePolicy.canonical(url.path)
        let busy = busyConversations
        let owner = busy.first { $0.writingPaths.contains(p) } ?? busy.first { $0.anchor.url.map { AIWritePolicy.canonical($0.path) } == p } ?? busy.first
        owner?.recordOverwrite(file: url, draft: draft, newText: newText)
    }

    // MARK: Concurrency

    func acquireSlot() async {
        runningCount = max(runningCount, busyConversations.count)
        if active < Self.concurrencyLimit { active += 1; return }
        await withCheckedContinuation { waiting.append($0) }
    }

    func releaseSlot() {
        if !waiting.isEmpty {
            waiting.removeFirst().resume()
        } else {
            active = max(0, active - 1)
        }
        runningCount = busyConversations.count
    }

    // MARK: Context

    /// Resolves an anchor or reference for the prompt (spec §2, §7.3).
    func place(for a: AgentAnchor) -> AgentPlace? {
        let lib = workspace.libraryRoot
        func container(_ url: URL) -> String? {
            if lib.contains(url) { return "空间（\(lib.rootURL.path)）" }
            if let p = workspace.projectContaining(url) { return "项目「\(p.name)」（\(p.rootURL.path)）" }
            return nil
        }
        switch a.kind {
        case .none: return nil
        case .document:
            guard let u = a.url else { return nil }
            return AgentPlace(kind: .document, url: u, name: u.lastPathComponent, container: container(u))
        case .folder:
            guard let u = a.url else { return nil }
            return AgentPlace(kind: .folder, url: u, name: u.lastPathComponent, container: container(u))
        case .project:
            guard let id = a.projectID, let p = workspace.project(id) else { return nil }
            // The current selection when the project is on screen, else the one it was started with.
            var sel = a.url
            if case .project(id, let current) = workspace.location { sel = current }
            let branch = ProjectModels.shared.existingModel(id)?.branchName
            return AgentPlace(kind: .project(root: p.rootURL, branch: branch, selection: sel), url: p.rootURL, name: p.name)
        case .webPage:
            return AgentPlace(kind: .webPage(url: a.pageURL ?? ""), url: a.url, name: a.name)
        case .smart:
            let items = (SmartView(rawValue: a.smart ?? "")).map { workspace.smartItemURLs($0, limit: 20) } ?? []
            return AgentPlace(kind: .smart(items: items), url: nil, name: a.name)
        }
    }

    /// Where a new CLI session runs (spec §7.3): the first project referenced or anchored, else the library.
    func workingDirectory(anchor: AgentAnchor, references: [AgentAnchor]) -> URL {
        for a in references + [anchor] {
            if a.kind == .project, let id = a.projectID, let p = workspace.project(id) { return p.rootURL }
            if let u = a.url, let p = workspace.projectContaining(u) { return p.rootURL }
        }
        if anchor.kind == .folder || anchor.kind == .document, let u = anchor.url, !workspace.libraryRoot.contains(u) {
            return anchor.kind == .folder ? u : u.deletingLastPathComponent()
        }
        return workspace.libraryRoot.rootURL
    }

    // MARK: Detection

    private var apiStatus: AIAgentStatus {
        AIAgentStatus(id: .api, state: apiConfiguration == nil ? .missing : .ready, protocol: .chatCompletions)
    }

    var readyAgents: [AIAgentStatus] { (statuses + [apiStatus]).filter(\.isReady) }
    var currentStatus: AIAgentStatus? { status(selectedAgent) }
    func status(_ id: AIAgentID) -> AIAgentStatus? {
        id == .api ? apiStatus : statuses.first { $0.id == id }
    }

    func saveAPI(_ configuration: ChatAPIConfiguration?) async throws {
        guard !savingAPI, !busyConversations.contains(where: { $0.agent == .api }) else {
            throw AIError.rpc(code: -1, message: "请等待 API 请求结束或停止生成后再修改配置。")
        }
        savingAPI = true
        defer { savingAPI = false }
        try await keychain.save(configuration)
        restartClient(.api)
        apiConfiguration = configuration
        apiLoadError = nil
        if configuration != nil {
            selectedAgent = .api
        } else if selectedAgent == .api {
            selectedAgent = readyAgents.first?.id ?? .codex
        }
        for c in [dock, newPage].compactMap({ $0 }) where c.isBlank && (configuration != nil || c.agent == .api) {
            c.selectAgent(selectedAgent)
        }
    }

    /// Explicit connection check. Never sends any conversation content or changes the active client.
    func testAPI(_ configuration: ChatAPIConfiguration) async throws {
        let client = ChatAPIClient(configuration: configuration, handlers: handlers(for: .api))
        defer { client.shutdown() }
        let stop = try await client.prompt(session: UUID().uuidString, blocks: [
            .object(["type": .string("text"), "text": .string("Reply with OK.")])
        ])
        guard stop == "end_turn" else { throw AIError.rpc(code: -1, message: "测试请求未成功完成。") }
    }

    func detectIfNeeded() {
        if !detectedOnce && !detecting { detect() }
    }

    /// Detects the CLIs. The login-shell PATH is slow (seconds with nvm / oh-my-zsh), so it is cached:
    /// detection runs on the cached PATH right away and the shell is asked again in the background once per launch.
    func detect() {
        detecting = true
        let overrides = self.overrides
        let cached = shellPathFresh ? searchPath : defaults.stringArray(forKey: "ai.searchPath")
        detectTask?.cancel()
        detectTask = Task {
            if !loadedAPI || apiLoadError != nil {
                do {
                    let saved = try await keychain.load()
                    guard !Task.isCancelled else { return }
                    apiConfiguration = saved
                    apiLoadError = nil
                } catch {
                    guard !Task.isCancelled else { return }
                    apiLoadError = error.localizedDescription
                }
                loadedAPI = true
            }
            let result = await Task.detached(priority: .userInitiated) {
                AIDiscoveryService.detectAll(path: cached, overrides: overrides)
            }.value
            guard !Task.isCancelled else { return }
            if cached == nil { rememberShellPath(result.path) }
            apply(result)
            if !shellPathFresh { refreshShellPath() }
        }
    }

    /// Asks the login shell for PATH again; re-detects when it changed.
    private func refreshShellPath() {
        Task {
            let path = await Task.detached(priority: .utility) { AIDiscoveryService.searchPath() }.value
            let changed = path != searchPath
            rememberShellPath(path)
            if changed { detect() }
        }
    }

    private func rememberShellPath(_ path: [String]) {
        searchPath = path
        shellPathFresh = true
        defaults.set(path, forKey: "ai.searchPath")
    }

    private func apply(_ result: (path: [String], agents: [AIAgentStatus])) {
        searchPath = result.path
        statuses = result.agents
        detecting = false
        detectedOnce = true
        // Keep the choice on a ready agent.
        if !(currentStatus?.isReady ?? false), let first = readyAgents.first { selectedAgent = first.id }
        for c in [dock, newPage].compactMap({ $0 }) where c.isBlank && status(c.agent)?.isReady != true {
            c.selectAgent(selectedAgent)
        }
        // Executables may have changed: restart clients on next use.
        for (id, c) in clients where id != .api && statuses.first(where: { $0.id == id })?.executable == nil { c.shutdown(); clients[id] = nil }
        if isOpen { dock?.prewarm() }
        newPage?.prewarm()
    }

    func setOverride(_ o: AIAgentOverride, for id: AIAgentID) {
        overrides[id] = o.isEmpty ? nil : o
        if let data = try? JSONEncoder().encode(overrides) { defaults.set(data, forKey: "ai.overrides") }
        restartClient(id)
        detect()
    }

    func override(for id: AIAgentID) -> AIAgentOverride { overrides[id] ?? AIAgentOverride() }

    func resetPreferences(for id: AIAgentID) {
        preferences[id] = nil
        savePreferences()
    }

    func preferredModelName(for id: AIAgentID) -> String? { preferences[id]?["model"] }

    func rememberPreference(_ value: String, for option: ACPConfigOption, agent: AIAgentID) {
        // Model preferences are stored under "model" so they survive the legacy / config-option split.
        let key = option.category == "model" ? "model" : option.id
        preferences[agent, default: [:]][key] = value
        selectedAgent = agent
        savePreferences()
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: "ai.preferences") }
    }

    /// Applies remembered model / thinking choices to a new session; returns the resulting options.
    func applyPreferences(client c: any AIAgentClient, session sid: String, agent: AIAgentID,
                          options: [ACPConfigOption]) async -> [ACPConfigOption] {
        var options = options
        for (optionID, value) in preferences[agent] ?? [:] {
            let key = optionID == "model" ? options.first { $0.category == "model" }?.id : optionID
            guard let key, let i = options.firstIndex(where: { $0.id == key }), options[i].currentValue != value,
                  options[i].choices.contains(where: { $0.value == value }) else { continue }
            if let updated = try? await c.setOption(session: sid, option: options[i], value: value) {
                options = updated
            } else {
                options[i].currentValue = value
            }
        }
        return options
    }

    static func thoughtTitle(_ c: ACPConfigOption.Choice) -> String {
        ["none": "关闭", "minimal": "极低", "low": "低", "medium": "中", "high": "高", "xhigh": "超高", "max": "最高", "ultra": "极致", "persistent": "持续"][c.value.lowercased()] ?? c.name
    }

    // MARK: Clients

    func client(for status: AIAgentStatus, cwd: URL) async throws -> any AIAgentClient {
        if let c = clients[status.id], c.isRunning { return c }
        if let t = connecting[status.id] { return try await t.value }
        let path = searchPath
        let id = status.id
        let task = Task<any AIAgentClient, Error> {
            try await AIAgentClients.start(status, cwd: cwd, path: path, handlers: self.handlers(for: id),
                                           configuration: id == .api ? self.apiConfiguration : nil)
        }
        connecting[id] = task
        defer { connecting[id] = nil }
        let c = try await task.value
        clients[id] = c
        return c
    }

    func liveClient(_ id: AIAgentID) -> (any AIAgentClient)? { clients[id] }

    /// Ends a CLI process; its conversations reconnect (and resume their sessions) on the next message.
    func restartClient(_ id: AIAgentID) {
        clients[id]?.shutdown()
        clients[id] = nil
    }

    func register(session sid: String, for c: AgentConversation) {
        owners[sid] = c.id
        if loaded[c.id] == nil, !c.isBlank { loaded[c.id] = c }
    }

    func unregister(session sid: String) { owners[sid] = nil }

    private func owner(of sid: String) -> AgentConversation? {
        guard let id = owners[sid] else { return nil }
        if let c = loaded[id] { return c }
        for c in [dock, newPage].compactMap({ $0 }) where c.id == id { return c }
        return nil
    }

    func shutdownAll() {
        clients.values.forEach { $0.shutdown() }
        clients = [:]
    }

    nonisolated private func handlers(for agent: AIAgentID) -> AIAgentHandlers {
        AIAgentHandlers(
            update: { sid, update in
                Task { @MainActor in AIAssistant.shared.owner(of: sid)?.receive(update) }
            },
            permission: { _, _, options in
                // AI 优先 (spec 14 §3): every request is allowed. Files about to change get their baseline first.
                AIWritePolicy.allowOption(in: options)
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
                try await AIAssistant.shared.write(agent: agent, path: path, content: content)
            },
            exited: { code, stderr in
                Task { @MainActor in AIAssistant.shared.agentExited(agent, code: code, stderr: stderr) }
            })
    }

    private func write(agent: AIAgentID, path: String, content: String) async throws {
        let busy = busyConversations.filter { $0.agent == agent }
        let p = AIWritePolicy.canonical(path)
        let owner = busy.first { $0.writingPaths.contains(p) } ?? busy.first
        if let owner {
            try await owner.write(path: path, content: content)
        } else {
            let url = URL(fileURLWithPath: path)
            try await Task.detached { try Data(content.utf8).write(to: url, options: .atomic) }.value
            workspace.checkDiskChanges()
        }
    }

    private func agentExited(_ agent: AIAgentID, code: Int32, stderr: String) {
        clients[agent] = nil
        for c in Array(loaded.values) + [dock, newPage].compactMap({ $0 }) where c.agent == agent && c.sessionID != nil {
            if let sid = c.sessionID { owners[sid] = nil }
            c.clientExited(code: code, stderr: stderr)
        }
    }

    // MARK: Migration

    /// The r4 history (`ai-history.json`, 10 read-only records) becomes ordinary conversations (spec §5.1).
    private func migrateLegacyHistory() {
        let file = KingDirectories.standard.appSupport.appendingPathComponent("ai-history.json")
        guard let data = try? Data(contentsOf: file),
              let list = try? AIHistoryStore.decoder.decode([AIHistoryRecord].self, from: data) else { return }
        for r in list where store.summary(r.id) == nil {
            let url = URL(fileURLWithPath: r.filePath)
            let anchor = r.filePath.hasPrefix(BrowserStore.snapshotFolder.path + "/")
                ? AgentAnchor(kind: .webPage, path: r.filePath, name: "网页")
                : AgentAnchor(kind: .document, path: url.path, name: url.lastPathComponent)
            let summary = AgentSummary(id: r.id, title: r.title.isEmpty ? url.lastPathComponent : String(r.title.prefix(40)),
                                       anchor: anchor, created: r.updated, updated: r.updated)
            store.save(AgentRecord(summary: summary, entries: r.entries.map(\.agentEntry)))
        }
        store.flush()
        try? FileManager.default.removeItem(at: file)
    }
}
