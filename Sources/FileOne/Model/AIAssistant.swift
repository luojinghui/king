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
    /// The default service and model, and those picked in projects and the space.
    private(set) var choices: AIModelChoices {
        didSet {
            guard choices != oldValue, let data = try? JSONEncoder().encode(choices) else { return }
            defaults.set(data, forKey: "ai.modelChoices")
        }
    }
    /// Increases when the catalog learned something (Settings lists its models).
    private(set) var catalogRevision = 0
    private(set) var overrides: [AIAgentID: AIAgentOverride]

    // MARK: Conversations

    @ObservationIgnored let store = AgentStore()
    /// Models, thinking levels, commands and detected CLIs of earlier sessions, also across launches.
    @ObservationIgnored private let catalog = AgentModelCatalog()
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
    /// Identifies each CLI's current process, so a late exit of a replaced one is ignored.
    @ObservationIgnored private var clientTokens: [AIAgentID: UUID] = [:]
    /// What each current process was started from.
    @ObservationIgnored private var clientStatuses: [AIAgentID: AIAgentStatus] = [:]
    /// Versions read from the CLIs during this launch (not from the cache).
    @ObservationIgnored private var confirmedVersions: [AIAgentID: String] = [:]
    /// CLIs that changed on disk while a turn was running; restarted when it ends.
    @ObservationIgnored private var restartPending: Set<AIAgentID> = []
    @ObservationIgnored private var recentExits: [AIAgentID: [Date]] = [:]
    /// Preferred models already reported as gone.
    @ObservationIgnored private var reportedMissing: Set<String> = []
    @ObservationIgnored private var loaded: [UUID: AgentConversation] = [:]
    /// session id → conversation id
    @ObservationIgnored private var owners: [String: UUID] = [:]
    @ObservationIgnored private var detectTask: Task<Void, Never>?
    @ObservationIgnored private var apiTask: Task<Void, Never>?
    @ObservationIgnored private var lastDetection = Date.distantPast
    /// New conversations look for CLI upgrades again after this long.
    private static let detectionLifetime: TimeInterval = 30 * 60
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
        overrides = (d.data(forKey: "ai.overrides")).flatMap { try? JSONDecoder().decode([AIAgentID: AIAgentOverride].self, from: $0) } ?? [:]
        // King 1.12 and earlier remembered one choice for everything: it becomes the default.
        choices = d.data(forKey: "ai.modelChoices").flatMap { try? JSONDecoder().decode(AIModelChoices.self, from: $0) }
            ?? AIModelChoices(default: .init(
                agent: d.string(forKey: "ai.agent").flatMap(AIAgentID.init),
                options: d.data(forKey: "ai.preferences").flatMap { try? JSONDecoder().decode([AIAgentID: [String: String]].self, from: $0) } ?? [:]))
        // Start from what the last run found; detection confirms it in the background.
        if let path = d.stringArray(forKey: "ai.searchPath") {
            searchPath = AIDiscoveryService.merge(path, AIDiscoveryService.fallbackFolders)
            statuses = catalog.statuses
        }
        store.markRunningInterrupted()
        migrateLegacyHistory()
        summaries = store.summaries
    }

    /// Shortly after launch: starts the default CLI and a session for the first new conversation, so its slow
    /// first start (up to 15 s for some CLIs) happens before anyone waits for it. Does nothing until AI was used once.
    func warmUpAfterLaunch() {
        guard !summaries.isEmpty || catalog.entry(agent(in: nil)) != nil else { return }
        Task {
            try? await Task.sleep(nanoseconds: 800_000_000)
            newPageConversation().prewarm()
            detectIfNeeded()
        }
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
        setDock(recentConversation(at: anchor) ?? AgentConversation(anchor: anchor, agent: agent(in: scope(for: anchor))))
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
        revalidateIfStale()
        let c = AgentConversation(anchor: anchor, agent: agent(in: scope(for: anchor)))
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
        revalidateIfStale()
        if let c = newPage, c.isBlank {
            // It may have been prepared before the default changed.
            c.adoptChoice()
            return c
        }
        let c = AgentConversation(anchor: .none, agent: agent(in: nil))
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
        if restartPending.contains(c.agent) { restartWhenIdle(c.agent) }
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
            if lib.contains(url) { return L("Space (\(lib.rootURL.path))", zh: "空间（\(lib.rootURL.path)）") }
            if let p = workspace.projectContaining(url) { return L("Project \"\(p.name)\" (\(p.rootURL.path))", zh: "项目「\(p.name)」（\(p.rootURL.path)）") }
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
    func status(_ id: AIAgentID) -> AIAgentStatus? {
        id == .api ? apiStatus : statuses.first { $0.id == id }
    }

    func saveAPI(_ configuration: ChatAPIConfiguration?) async throws {
        guard !savingAPI, !busyConversations.contains(where: { $0.agent == .api }) else {
            throw AIError.rpc(code: -1, message: L("Wait for the API request to finish or stop generating before changing settings.", zh: "请等待 API 请求结束或停止生成后再修改配置。"))
        }
        savingAPI = true
        defer { savingAPI = false }
        try await keychain.save(configuration)
        restartClient(.api)
        apiConfiguration = configuration
        apiLoadError = nil
        // 「保存并使用」 makes it the default; projects keep their own choice.
        if configuration != nil {
            choices.defaultAgent = .api
        } else if choices.defaultAgent == .api {
            choices.defaultAgent = nil
        }
        adoptChoices()
    }

    /// Explicit connection check. Never sends any conversation content or changes the active client.
    func testAPI(_ configuration: ChatAPIConfiguration) async throws {
        let client = ChatAPIClient(configuration: configuration, handlers: handlers(for: .api))
        defer { client.shutdown() }
        let stop = try await client.prompt(session: UUID().uuidString, blocks: [
            .object(["type": .string("text"), "text": .string("Reply with OK.")])
        ])
        guard stop == "end_turn" else { throw AIError.rpc(code: -1, message: L("The test request did not complete successfully.", zh: "测试请求未成功完成。")) }
    }

    func detectIfNeeded() {
        if !detectedOnce && !detecting { detect() }
    }

    private func revalidateIfStale() {
        if detectedOnce, !detecting, Date().timeIntervalSince(lastDetection) > Self.detectionLifetime { detect() }
    }

    /// Reads the API configuration once; a failed attempt is repeated by the next detection.
    private func loadAPI() async {
        if let t = apiTask { await t.value; return }
        guard !loadedAPI || apiLoadError != nil else { return }
        let t = Task {
            do {
                apiConfiguration = try await keychain.load()
                apiLoadError = nil
            } catch {
                apiLoadError = error.localizedDescription
            }
            loadedAPI = true
            apiTask = nil
            if detectedOnce { adoptChoices() }
        }
        apiTask = t
        await t.value
    }

    /// Detects the CLIs. The login-shell PATH is slow (seconds with nvm / oh-my-zsh), so it is cached:
    /// detection runs on the cached PATH right away and the shell is asked again in the background once per launch.
    /// A CLI is usable as soon as its executable is found; versions and the keychain don't hold it up.
    func detect() {
        detecting = true
        let overrides = self.overrides
        let cached = shellPathFresh ? searchPath : defaults.stringArray(forKey: "ai.searchPath")
        detectTask?.cancel()
        detectTask = Task {
            let api = Task { await loadAPI() }
            let result = await Task.detached(priority: .userInitiated) {
                AIDiscoveryService.detectAll(path: cached, overrides: overrides, withVersions: false)
            }.value
            guard !Task.isCancelled else { return }
            if cached == nil { rememberShellPath(result.path) }
            apply(result)
            // Moving to another provider needs to know whether the API is one of them.
            let wanted = [agent(in: nil)] + [dock, newPage].compactMap { $0 }.map(\.agent)
            if wanted.contains(where: { status($0)?.isReady != true }) {
                await api.value
                guard !Task.isCancelled else { return }
            }
            settle()
            if !shellPathFresh { refreshShellPath() }
            let versions = await Task.detached(priority: .utility) {
                AIDiscoveryService.versions(of: result.agents, path: result.path)
            }.value
            guard !Task.isCancelled else { return }
            apply(versions)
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
        // Keep the known version of an unchanged CLI until it is read again.
        setStatuses(result.agents.map { s in
            var s = s
            if let old = statuses.first(where: { $0.id == s.id }), old.launchesSame(as: s) { s.version = old.version }
            return s
        })
        // A process started from another executable or other arguments is outdated.
        for s in statuses {
            guard let running = clientStatuses[s.id] else { continue }
            if !s.isReady { restartClient(s.id) } else if !running.launchesSame(as: s) { restartWhenIdle(s.id) }
        }
    }

    /// Versions read just now. A CLI upgraded while its process runs is restarted, which also updates its models.
    private func apply(_ versions: [AIAgentID: String]) {
        setStatuses(statuses.map { s in
            var s = s
            if let v = versions[s.id] { s.version = v }
            return s
        })
        for (id, v) in versions {
            let old = confirmedVersions.updateValue(v, forKey: id)
            if let old, old != v { restartWhenIdle(id) }
        }
    }

    private func setStatuses(_ list: [AIAgentStatus]) {
        if statuses != list { statuses = list }
        catalog.setStatuses(list)
    }

    /// Detection is far enough to choose: moves off providers that aren't available and connects what is on screen.
    private func settle() {
        detecting = false
        detectedOnce = true
        lastDetection = Date()
        if let gone = unavailableAgent(in: nil) {
            KingLog.info("ai", "\(gone.rawValue) is not available, using \(agent(in: nil).rawValue)")
        }
        adoptChoices()
        prewarmBlank()
    }

    private func prewarmBlank() {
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

    // MARK: Model catalog

    /// What a new conversation with this CLI will offer once `wanted` is applied, known from earlier sessions
    /// (empty before the first one).
    func cachedOptions(for id: AIAgentID, wanted: [String: String]) -> [ACPConfigOption] {
        catalog.entry(id)?.resolved(preferences: wanted) ?? []
    }

    func cachedCommands(for id: AIAgentID) -> [ACPCommand] { catalog.entry(id)?.commands ?? [] }

    /// `options` with `value` picked, before the CLI confirmed it.
    func picking(_ value: String, for option: ACPConfigOption, in options: [ACPConfigOption], agent: AIAgentID) -> [ACPConfigOption] {
        if option.category == "model" {
            return (catalog.entry(agent) ?? AgentCatalogEntry()).switching(options, model: option, to: value)
        }
        return options.map { o in
            var o = o
            if o.id == option.id { o.currentValue = value }
            return o
        }
    }

    func recordOptions(_ options: [ACPConfigOption], isDefault: Bool = false, for id: AIAgentID) {
        guard id != .api, !options.isEmpty else { return }
        let old = catalog.entry(id)
        catalog.record(options, isDefault: isDefault, for: id)
        if catalog.entry(id) != old { catalogRevision += 1 }
    }

    func recordCommands(_ commands: [ACPCommand], for id: AIAgentID) {
        guard id != .api else { return }
        catalog.record(commands: commands, for: id)
    }

    /// The wanted model when the CLI no longer offers it. Reported once per launch; the choice itself is
    /// kept in case the model comes back.
    func missingPreferredModel(in options: [ACPConfigOption], wanted: [String: String], agent: AIAgentID) -> String? {
        guard let v = wanted["model"], let m = options.first(where: { $0.category == "model" }),
              !m.choices.isEmpty, !m.choices.contains(where: { $0.value == v }),
              reportedMissing.insert("\(agent.rawValue)/\(v)").inserted else { return nil }
        return v
    }

    /// Model choices are stored under "model" so they survive the legacy / config-option split.
    static func preferenceKey(_ option: ACPConfigOption) -> String { option.category == "model" ? "model" : option.id }

    // MARK: Model choices (spec 13 §1.2)

    /// Where a choice made at this place is remembered: its project, else the space. nil for the 「新对话」 page
    /// and loose files, where it only counts for that conversation.
    func scope(for a: AgentAnchor) -> String? {
        switch a.kind {
        case .none: return nil
        case .smart, .webPage: return AIModelChoices.spaceScope
        case .project: return a.projectID.flatMap(workspace.project).map { AIModelChoices.projectScope($0.id) }
        case .document, .folder:
            guard let u = a.url else { return nil }
            if let p = workspace.projectContaining(u) { return AIModelChoices.projectScope(p.id) }
            return workspace.libraryRoot.contains(u) ? AIModelChoices.spaceScope : nil
        }
    }

    /// Whether a service can be used, as far as known: nothing is ruled out before detection finished.
    func isUsable(_ id: AIAgentID) -> Bool {
        status(id)?.isReady == true || !detectedOnce || (id == .api && !loadedAPI)
    }

    /// The service for new conversations in a scope. An unavailable one is replaced for now; the choice is kept.
    func agent(in scope: String?) -> AIAgentID {
        let wanted = choices.agent(in: scope)
        if let wanted, isUsable(wanted) { return wanted }
        return readyAgents.first?.id ?? wanted ?? .codex
    }

    /// The chosen service of a scope while it can't be used.
    func unavailableAgent(in scope: String?) -> AIAgentID? {
        choices.agent(in: scope).flatMap { isUsable($0) ? nil : $0 }
    }

    func rememberChoice(_ agent: AIAgentID, options: [String: String], in scope: String) {
        choices.remember(agent, options: options, in: scope)
        adoptChoices()
    }

    func forgetChoice(in scope: String) {
        choices.forget(scope)
        adoptChoices()
    }

    func setDefaultAgent(_ id: AIAgentID?) {
        choices.defaultAgent = id
        adoptChoices()
        loadDefaultModels()
    }

    func setDefaultOption(_ value: String?, for option: ACPConfigOption, agent: AIAgentID) {
        choices.setDefault(value, option: Self.preferenceKey(option), for: agent)
        adoptChoices()
    }

    func resetDefaultOptions(for id: AIAgentID) {
        choices.resetDefaultOptions(for: id)
        adoptChoices()
    }

    /// Settings lists the default service's models: connects once when they were never seen.
    func loadDefaultModels() {
        let id = agent(in: nil)
        guard id != .api, status(id)?.isReady == true, catalog.entry(id) == nil else { return }
        newPageConversation().prewarm()
    }

    /// Conversations without a message yet take over what was chosen since.
    private func adoptChoices() {
        for c in [dock, newPage].compactMap({ $0 }) { c.adoptChoice() }
    }

    /// Applies the wanted model / thinking level to a session; returns the resulting options.
    func applyPreferences(_ wanted: [String: String], client c: any AIAgentClient, session sid: String,
                          options: [ACPConfigOption]) async -> [ACPConfigOption] {
        var options = options
        // The model first: the thinking levels on offer depend on it.
        let wanted = wanted.sorted { a, b in a.key == "model" && b.key != "model" }
        for (optionID, value) in wanted {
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
        ["none": L("Close", zh: "关闭"), "minimal": L("Minimal", zh: "极低"), "low": L("Low", zh: "低"), "medium": L("Medium", zh: "中"), "high": L("High", zh: "高"), "xhigh": L("Extra High", zh: "超高"), "max": L("Max", zh: "最高"), "ultra": L("Ultra", zh: "极致"), "persistent": L("Persistent", zh: "持续")][c.value.lowercased()] ?? c.name
    }

    // MARK: Clients

    func client(for status: AIAgentStatus, cwd: URL) async throws -> any AIAgentClient {
        if let c = clients[status.id], c.isRunning { return c }
        if let t = connecting[status.id] { return try await t.value }
        let path = searchPath
        let id = status.id
        let token = UUID()
        clientTokens[id] = token
        clientStatuses[id] = status
        let task = Task<any AIAgentClient, Error> {
            defer { if clientTokens[id] == token { connecting[id] = nil } }
            let started = Date()
            let c = try await AIAgentClients.start(status, cwd: cwd, path: path, handlers: handlers(for: id, token: token),
                                                   configuration: id == .api ? apiConfiguration : nil)
            // Restarted meanwhile (new path or arguments): this process is not wanted any more.
            guard clientTokens[id] == token else { c.shutdown(); throw CancellationError() }
            clients[id] = c
            KingLog.info("ai", "\(id.rawValue) connected in \(Self.seconds(since: started))")
            return c
        }
        connecting[id] = task
        return try await task.value
    }

    static func seconds(since d: Date) -> String { String(format: "%.2fs", Date().timeIntervalSince(d)) }

    func liveClient(_ id: AIAgentID) -> (any AIAgentClient)? { clients[id] }

    /// Ends a CLI process; its conversations reconnect (and resume their sessions) on the next message.
    func restartClient(_ id: AIAgentID) {
        clients[id]?.shutdown()
        clients[id] = nil
        connecting[id] = nil
        clientTokens[id] = nil
        clientStatuses[id] = nil
        restartPending.remove(id)
        for c in openConversations where c.agent == id { c.sessionLost() }
    }

    /// Restarts a CLI that changed on disk, after its running turns, and reconnects what is on screen.
    private func restartWhenIdle(_ id: AIAgentID) {
        guard clientStatuses[id] != nil else { return }
        guard !busyConversations.contains(where: { $0.agent == id }) else { restartPending.insert(id); return }
        KingLog.info("ai", "\(id.rawValue) changed on disk, restarting")
        restartClient(id)
        prewarmBlank()
    }

    private var openConversations: [AgentConversation] {
        var list = Array(loaded.values)
        for c in [dock, newPage].compactMap({ $0 }) where !list.contains(where: { $0 === c }) { list.append(c) }
        return list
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
        clientTokens = [:]
        clients.values.forEach { $0.shutdown() }
        clients = [:]
        // Also the ones that are still connecting.
        AgentProcess.terminateAll()
    }

    nonisolated private func handlers(for agent: AIAgentID, token: UUID = UUID()) -> AIAgentHandlers {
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
                Task { @MainActor in AIAssistant.shared.agentExited(agent, token: token, code: code, stderr: stderr) }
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

    /// A CLI process ended on its own (not through `restartClient`).
    private func agentExited(_ agent: AIAgentID, token: UUID, code: Int32, stderr: String) {
        guard clientTokens[agent] == token else { return }
        let wasConnected = clients[agent] != nil
        KingLog.warn("ai", "\(agent.rawValue) exited (\(code)): \(stderr.suffix(300))")
        clients[agent] = nil
        clientTokens[agent] = nil
        clientStatuses[agent] = nil
        connecting[agent] = nil
        for c in openConversations where c.agent == agent {
            if c.sessionID != nil { c.clientExited(code: code, stderr: stderr) } else { c.sessionLost() }
        }
        // Reconnect quietly, unless it keeps dying.
        guard wasConnected else { return }
        let recent = (recentExits[agent] ?? []).filter { Date().timeIntervalSince($0) < 300 } + [Date()]
        recentExits[agent] = recent
        guard recent.count <= 3 else { return }
        Task {
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            prewarmBlank()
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
                ? AgentAnchor(kind: .webPage, path: r.filePath, name: L("Web Page", zh: "网页"))
                : AgentAnchor(kind: .document, path: url.path, name: url.lastPathComponent)
            let summary = AgentSummary(id: r.id, title: r.title.isEmpty ? url.lastPathComponent : String(r.title.prefix(40)),
                                       anchor: anchor, created: r.updated, updated: r.updated)
            store.save(AgentRecord(summary: summary, entries: r.entries.map(\.agentEntry)))
        }
        store.flush()
        try? FileManager.default.removeItem(at: file)
    }
}
