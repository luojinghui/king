import AppKit
import Observation
import FileOneCore
import KingServices

/// One line in a transcript (spec/v7/13-ai.md §4.1, 14-agents.md §7).
struct AIItem: Identifiable, Equatable {
    enum Kind: Equatable {
        /// The user's message, with the agent / model / thinking level it was sent with.
        case user(meta: String)
        case assistant
        case thought
        case tool(ACPToolCall)
        case notice(isError: Bool)
        /// The agent overwrote the user's unsaved text in `file`; the text is kept at `backup` (spec 14 §3.1-4).
        case backup(file: String, backup: String)
    }

    let id = UUID()
    var kind: Kind
    var text: String
    var attachments: [AgentAttachment] = []
    var references: [AgentAnchor] = []
}

/// One conversation (spec/v7/14-agents.md): its place, transcript, CLI session and the files it changed.
/// Conversations run independently of what is on screen: leaving a document or folder never stops one.
@MainActor @Observable
final class AgentConversation: Identifiable {
    enum Phase: Equatable { case idle, queued, connecting, running, cancelling }

    let id: UUID
    var title: String { didSet { if title != oldValue, isSaved { scheduleSave() } } }
    private(set) var anchor: AgentAnchor
    let created: Date
    private(set) var updated: Date
    private(set) var status: AgentStatus
    /// Finished while nobody was looking (blue dot).
    var unread: Bool { didSet { if unread != oldValue, isSaved { saveSummary() } } }

    private(set) var phase: Phase = .idle
    private(set) var items: [AIItem] = [] {
        didSet { if hasOutput == items.isEmpty { hasOutput = !items.isEmpty } }
    }
    /// Kept separately so views that only need "is there output" don't redraw on every streamed chunk.
    private(set) var hasOutput = false

    // Composer state (per conversation, so switching places keeps half-typed messages).
    var draft = ""
    /// `@` references for the next message.
    var references: [AgentAnchor] = []
    /// Pasted / dropped attachments for the next message.
    var attachments: [AgentAttachment] = []
    /// Attachments still being written to disk.
    private(set) var attachmentsLoading = 0

    /// The provider this conversation talks to.
    private(set) var agent: AIAgentID
    private(set) var options: [ACPConfigOption] = []
    private(set) var commands: [ACPCommand] = []
    private(set) var warming = false

    /// Files changed so far (first touched first) and their diffs.
    private(set) var changes: [AgentFileChange] = []
    private(set) var diffs: [String: GitFileDiff] = [:]
    /// Working directory of the CLI session (decided when the first session starts).
    private(set) var cwd: URL?

    @ObservationIgnored private(set) var cliSession: AgentCLISession?
    /// Live session id, valid for `sessionClient`.
    @ObservationIgnored private(set) var sessionID: String?
    @ObservationIgnored private var sessionClient: ObjectIdentifier?
    @ObservationIgnored private var sessionTask: Task<Void, Error>?
    @ObservationIgnored private var turnTask: Task<Void, Never>?
    @ObservationIgnored private var cancelWatchdog: Task<Void, Never>?
    @ObservationIgnored private var diffTask: Task<Void, Never>?
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    /// Turns sent in the current CLI session (0 → the next prompt carries the earlier conversation).
    @ObservationIgnored private var sessionTurns = 0
    @ObservationIgnored private var pendingText: [(kind: AIItem.Kind, text: String)] = []
    @ObservationIgnored private var flushScheduled = false
    /// The current turn changed (or may have changed) files: refresh trees when it ends.
    @ObservationIgnored private var turnWrote = false
    /// Increases when a turn is abandoned so late callbacks are dropped.
    @ObservationIgnored private var generation = 0
    /// canonical path → state before the agent first touched it.
    @ObservationIgnored private var baselines: [String: Baseline] = [:]
    @ObservationIgnored private var baselineFiles: [String: String] = [:]
    @ObservationIgnored private var baselineOrder: [String] = []
    /// Written to the store at least once (blank conversations are not).
    @ObservationIgnored private(set) var isSaved = false

    static let flushInterval: UInt64 = 80_000_000

    enum Baseline {
        case text(String)
        case file(Date?, Int64)
        case missing
    }

    init(anchor: AgentAnchor, agent: AIAgentID) {
        id = UUID()
        self.anchor = anchor
        self.agent = agent
        created = Date()
        updated = created
        status = .idle
        unread = false
        title = ""
    }

    /// A conversation from disk.
    init(record r: AgentRecord, store: AgentStore) {
        id = r.summary.id
        anchor = r.summary.anchor
        created = r.summary.created
        updated = r.summary.updated
        status = r.summary.status == .running ? .interrupted : r.summary.status
        unread = r.summary.unread
        title = r.summary.title
        agent = r.cliSession?.agent ?? AIAssistant.shared.selectedAgent
        cliSession = r.cliSession
        cwd = r.cwd.map { URL(fileURLWithPath: $0) }
        changes = r.files
        items = r.entries.map(Self.item)
        isSaved = true
        baselineFiles = r.baselines ?? [:]
        let folder = store.baselinesFolder(r.summary.id)
        for f in r.files {
            baselineOrder.append(f.path)
            if let name = baselineFiles[f.path], let t = try? String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) {
                baselines[f.path] = .text(t)
            }
        }
        if !baselines.isEmpty { refreshChanges() }
    }

    private var hub: AIAssistant { AIAssistant.shared }
    private var workspace: Workspace { Workspace.shared }

    /// No message was sent yet.
    var isBlank: Bool { !items.contains { if case .user = $0.kind { return true }; return false } }
    var isBusy: Bool { phase != .idle }
    var displayTitle: String { title.isEmpty ? "新对话" : title }

    // MARK: Anchor

    /// A blank conversation follows the place it is shown in.
    func reanchor(_ a: AgentAnchor) {
        guard isBlank, phase == .idle, a != anchor else { return }
        // A session in another working directory is dropped; the next message starts one in the right place.
        if let cwd, hub.workingDirectory(anchor: a, references: references) != cwd {
            dropSession()
            self.cwd = nil
        }
        anchor = a
    }

    /// Follows a rename or move of the anchor or of touched files.
    func replacePath(_ old: String, with new: String) {
        let moved = anchor.replacingPath(old, with: new)
        if moved != anchor { anchor = moved; if isSaved { saveSummary() } }
        references = references.map { $0.replacingPath(old, with: new) }
    }

    // MARK: Agent & options

    func selectAgent(_ id: AIAgentID) {
        guard id != agent, phase == .idle else { return }
        agent = id
        dropSession()
        options = []
        commands = []
        if hasOutput { appendItem(AIItem(kind: .notice(isError: false), text: "已切换到 \(id.title)，下一条消息会带上之前的对话。")) }
        prewarm()
    }

    var modelOption: ACPConfigOption? { options.first { $0.category == "model" } }
    var thoughtOption: ACPConfigOption? { options.first { $0.category == "thought_level" } }
    var thoughtLabel: String? { thoughtOption?.currentChoice.map(AIAssistant.thoughtTitle) }

    /// 「GPT-5.5 · 中」, or the CLI name before connecting.
    var modelLabel: String {
        if agent == .api { return hub.apiConfiguration.map { "API · \($0.model)" } ?? agent.title }
        let name = modelOption?.currentChoice?.name ?? agent.title
        return [name, thoughtLabel].compactMap { $0 }.joined(separator: " · ")
    }

    func choose(_ value: String, for option: ACPConfigOption) {
        hub.rememberPreference(value, for: option, agent: agent)
        setLocal(option.id, value)
        guard let sid = sessionID, let c = hub.liveClient(agent), ObjectIdentifier(c) == sessionClient else { return }
        Task {
            do {
                if let updated = try await c.setOption(session: sid, option: option, value: value), sessionID == sid {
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

    // MARK: Session

    /// Starts the CLI and a session in the background so `/` commands and the model list are ready.
    func prewarm() {
        guard agent != .api, sessionID == nil, sessionTask == nil, hub.detectedOnce, hub.status(agent)?.isReady == true else { return }
        warming = true
        Task {
            _ = try? await ensureSession()
            warming = false
        }
    }

    private func dropSession() {
        if let sid = sessionID { hub.unregister(session: sid) }
        sessionID = nil
        sessionClient = nil
        sessionTask = nil
    }

    /// The live session; resumes the saved CLI session or starts a new one (spec §8).
    @discardableResult
    private func ensureSession() async throws -> (any AIAgentClient, String) {
        guard let status = hub.status(agent), status.isReady else {
            throw AIError.notInstalled(hub.status(agent).map { AIAgentSpec.spec($0.id).installHint } ?? "请在「设置 → AI」中配置 API 或本机 CLI")
        }
        let cwd = self.cwd ?? hub.workingDirectory(anchor: anchor, references: references)
        let c = try await hub.client(for: status, cwd: cwd)
        guard agent == status.id else { throw CancellationError() }
        if let sid = sessionID, sessionClient == ObjectIdentifier(c), c.isRunning { return (c, sid) }
        if let t = sessionTask {
            try await t.value
            if let sid = sessionID, let live = hub.liveClient(agent), sessionClient == ObjectIdentifier(live) { return (live, sid) }
        }
        let agentID = status.id
        let saved = cliSession
        let task = Task<Void, Error> {
            var session: AIAgentSession?
            var resumed = false
            if let saved, saved.agent == agentID, !isBlank {
                session = try? await c.resumeSession(id: saved.id, cwd: cwd)
                resumed = session != nil
            }
            let s: AIAgentSession
            if let session { s = session } else { s = try await c.newSession(cwd: cwd) }
            guard agent == agentID else { return }
            if let old = sessionID { hub.unregister(session: old) }
            self.cwd = cwd
            sessionID = s.id
            sessionClient = ObjectIdentifier(c)
            hub.register(session: s.id, for: self)
            cliSession = AgentCLISession(agent: agentID, id: s.id)
            // A resumed session remembers the conversation; a new one gets it in the first prompt.
            sessionTurns = resumed ? 1 : 0
            options = s.options
            if commands.isEmpty || !s.commands.isEmpty { commands = s.commands }
            let updated = await hub.applyPreferences(client: c, session: s.id, agent: agentID, options: options)
            if sessionID == s.id { options = updated }
        }
        sessionTask = task
        defer { if sessionTask == task { sessionTask = nil } }
        try await task.value
        guard let sid = sessionID, sessionClient == ObjectIdentifier(c) else { throw CancellationError() }
        return (c, sid)
    }

    /// The client process went away.
    func clientExited(code: Int32, stderr: String) {
        sessionID = nil
        sessionClient = nil
        guard phase != .idle || code != 0 else { return }
        let tail = stderr.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: "\n").suffix(3).joined(separator: "\n")
        appendItem(AIItem(kind: .notice(isError: true), text: tail.isEmpty ? "\(agent.title) 已退出" : "\(agent.title) 已退出：\(tail)"))
        if phase != .idle {
            generation += 1
            finishTurn(failed: true)
        }
    }

    // MARK: Attachments

    func addAttachment(_ a: AgentAttachment) {
        guard attachments.count < 10 else { return }
        attachments.append(a)
    }

    func removeAttachment(_ id: UUID) { attachments.removeAll { $0.id == id } }

    func beginAttachmentLoad() { attachmentsLoading += 1 }
    func endAttachmentLoad() { attachmentsLoading = max(0, attachmentsLoading - 1) }

    func addReference(_ a: AgentAnchor) {
        guard !references.contains(a) else { return }
        references.append(a)
    }

    func removeReference(_ a: AgentAnchor) { references.removeAll { $0 == a } }

    // MARK: Sending

    var canSend: Bool {
        phase == .idle && attachmentsLoading == 0 && (agent != .api || !hub.savingAPI) && hub.status(agent)?.isReady == true
            && (!draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty)
    }

    func send() {
        guard canSend else { return }
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        let refs = references
        let atts = attachments
        // Only local agents edit files. API mode reads explicit attachments and references from disk.
        if agent != .api {
            var involved = refs.compactMap(\.url)
            if let u = anchor.url { involved.append(u) }
            if let a = workspace.active, workspace.aiAnchor?.placeKey == anchor.placeKey { involved.append(a.url) }
            workspace.flushDraftsForAI(involved)
            for u in involved where !FileService.isDirectory(u) && anchor.kind != .webPage { captureBaseline(u.path) }
        }

        let earlier = transcript()
        draft = ""
        references = []
        attachments = []
        var meta = agent.title
        if let m = agent == .api ? hub.apiConfiguration?.model : modelOption?.currentChoice?.name { meta += " · \(m)" }
        if let t = thoughtLabel { meta += " · 思考：\(t)" }
        appendItem(AIItem(kind: .user(meta: meta), text: text, attachments: atts, references: refs))
        if title.isEmpty {
            let first = text.split(separator: "\n").first.map(String.init) ?? ""
            title = first.isEmpty ? (atts.first?.name ?? "新对话") : String(first.prefix(40))
        }
        unread = false
        status = .running
        phase = .queued
        turnWrote = false
        touch()
        saveNow()
        hub.conversationStarted(self)

        let gen = generation
        let prompt = text.isEmpty ? "请看附件。" : text
        let page = agent != .api && anchor.kind == .webPage ? anchor.pageID.flatMap(workspace.browser.page) : nil
        turnTask = Task {
            var failed = false
            await hub.acquireSlot()
            defer { hub.releaseSlot() }
            guard gen == generation else { return }
            do {
                phase = .connecting
                if let page { await page.writeSnapshot() }
                let (c, sid) = try await ensureSession()
                guard gen == generation else { return }
                phase = .running
                let ctx = AgentContext(anchor: hub.place(for: anchor), references: refs.compactMap { hub.place(for: $0) },
                                       attachments: atts, supportsImages: c.supportsImages)
                let blocks: [JSONValue]
                if agent == .api {
                    blocks = try await Task.detached(priority: .userInitiated) {
                        try ctx.apiPromptBlocks(userText: prompt, earlierConversation: earlier)
                    }.value
                    try Task.checkCancellation()
                } else {
                    blocks = ctx.promptBlocks(userText: prompt, earlierConversation: sessionTurns == 0 ? earlier : nil)
                    sessionTurns += 1
                }
                let stop = try await c.prompt(session: sid, blocks: blocks)
                guard gen == generation else { return }
                if stop == "cancelled" {
                    appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
                } else if stop == "max_tokens" || stop == "max_turn_requests" {
                    appendItem(AIItem(kind: .notice(isError: true), text: "输出达到上限，已停止。"))
                } else if stop == "refusal" {
                    appendItem(AIItem(kind: .notice(isError: true), text: "AI 拒绝了这个请求。"))
                }
            } catch {
                guard gen == generation else { return }
                if error is CancellationError || phase == .cancelling {
                    appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
                } else {
                    appendItem(AIItem(kind: .notice(isError: true), text: describe(error)))
                    failed = true
                }
            }
            guard gen == generation else { return }
            finishTurn(failed: failed)
        }
    }

    /// 「继续」 after an interruption (spec §4.3).
    func resumeInterrupted() {
        guard phase == .idle else { return }
        draft = "上次任务被中断，请检查文件现状后继续完成。"
        send()
    }

    func stop() {
        switch phase {
        case .idle, .cancelling: return
        case .queued, .connecting:
            turnTask?.cancel()
            generation += 1
            appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
            finishTurn(failed: false)
            return
        case .running: break
        }
        guard let sid = sessionID, let c = hub.liveClient(agent) else {
            generation += 1
            finishTurn(failed: false)
            return
        }
        phase = .cancelling
        c.cancel(session: sid)
        if agent == .api { turnTask?.cancel() }
        let gen = generation
        cancelWatchdog = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            guard gen == generation, phase == .cancelling else { return }
            // The agent ignored the cancel: stop the process; it restarts on the next message.
            if agent != .api { hub.restartClient(agent) }
            generation += 1
            appendItem(AIItem(kind: .notice(isError: false), text: "已停止"))
            finishTurn(failed: false)
        }
    }

    /// Quitting King: mark the turn interrupted without waiting for the agent.
    func interruptForQuit() {
        guard phase != .idle else { return }
        generation += 1
        turnTask?.cancel()
        flushText()
        phase = .idle
        status = .interrupted
        saveNow()
    }

    private func finishTurn(failed: Bool) {
        flushText()
        cancelWatchdog?.cancel()
        phase = .idle
        turnTask = nil
        status = failed ? .failed : .idle
        touch()
        // Pick up the agent's changes: reload open documents; rebuild trees only when files may have changed.
        workspace.checkDiskChanges()
        workspace.autoNameOpenDocuments()
        if turnWrote {
            turnWrote = false
            workspace.refreshAfterAgentWrite()
        }
        refreshChanges()
        hub.conversationFinished(self, failed: failed)
        saveNow()
    }

    private func describe(_ error: Error) -> String {
        let msg = error.localizedDescription
        if agent == .api { return msg }
        if msg.lowercased().contains("auth") || msg.contains("登录") {
            return "\(agent.title) 需要先登录：在终端运行 \(AIAgentSpec.spec(agent).loginCommand)"
        }
        return msg
    }

    // MARK: Agent events

    func receive(_ update: ACPUpdate) {
        switch update {
        case .message(let t): appendText(t, kind: .assistant)
        case .thought(let t): appendText(t, kind: .thought)
        case .toolCall(let call), .toolCallUpdate(let call):
            flushText()
            if let i = items.lastIndex(where: { if case .tool(let c) = $0.kind { return c.id == call.id }; return false }),
               case .tool(let old) = items[i].kind {
                let merged = old.merging(call)
                if merged.mayWrite { noteWrite(merged.paths) }
                items[i].kind = .tool(merged)
                if merged.isFinished && merged.mayWrite {
                    workspace.checkDiskChanges()
                    workspace.refreshAfterAgentWrite()
                    scheduleChangeRefresh()
                }
            } else {
                if call.mayWrite { noteWrite(call.paths) }
                appendItem(AIItem(kind: .tool(call), text: ""))
            }
        case .commands(let list): commands = list
        case .configOptions(let list): if !list.isEmpty { options = list }
        case .other: break
        }
    }

    private func noteWrite(_ paths: [String]) {
        turnWrote = true
        for p in paths { captureBaseline(p) }
    }

    /// Paths with a write in progress (autosave pauses for them, spec §3.1-5).
    var writingPaths: Set<String> {
        guard phase == .running || phase == .cancelling else { return [] }
        var out: Set<String> = []
        for item in items.suffix(40) {
            if case .tool(let c) = item.kind, c.mayWrite, !c.isFinished { c.paths.forEach { out.insert(AIWritePolicy.canonical($0)) } }
        }
        return out
    }

    /// `fs/write_text_file` from an ACP agent.
    func write(path: String, content: String) async throws {
        captureBaseline(path)
        let url = URL(fileURLWithPath: path)
        try await Task.detached {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(content.utf8).write(to: url, options: .atomic)
        }.value
        turnWrote = true
        workspace.checkDiskChanges()
        scheduleChangeRefresh()
    }

    /// The agent overwrote unsaved text: keep it and offer 「恢复」 (spec §3.1-4).
    func recordOverwrite(file: URL, draft: String, newText: String) {
        let lost = LineDiff.diff(old: newText, new: draft)
        var chars = 0
        for (line, kind) in zip(lost.lines, lost.kinds) where kind == .added { chars += line.count }
        guard chars > 0 else { return }
        let folder = hub.store.attachmentsFolder(id)
        let backup = folder.appendingPathComponent("backup-\(UUID().uuidString.prefix(8))-\(file.lastPathComponent).txt")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? Data(draft.utf8).write(to: backup, options: .atomic)
        appendItem(AIItem(kind: .backup(file: file.path, backup: backup.path), text: "覆盖了你刚输入的 \(chars) 字"))
        scheduleSave()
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
        scheduleSave()
    }

    /// Appends a non-text item after any buffered text, keeping the order.
    private func appendItem(_ item: AIItem) {
        flushText()
        items.append(item)
        scheduleSave()
    }

    // MARK: Summary line (spec §4.2)

    enum Summary: Equatable {
        case working(verb: String, target: String?)
        case changed(name: String, added: Int, deleted: Int, lineDiff: Bool)
        case changedMany(count: Int, added: Int, deleted: Int)
        case title(String)
    }

    var summary: Summary {
        if isBusy, let call = items.last(where: { if case .tool = $0.kind { return true }; return false }),
           case .tool(let c) = call.kind, !c.isFinished {
            return .working(verb: AIToolRow.doing(c), target: c.paths.first.map { URL(fileURLWithPath: $0).lastPathComponent })
        }
        if changes.count == 1, let c = changes.first {
            return .changed(name: URL(fileURLWithPath: c.path).lastPathComponent, added: c.added, deleted: c.deleted, lineDiff: c.hasLineDiff)
        }
        if changes.count > 1 {
            return .changedMany(count: changes.count, added: changes.reduce(0) { $0 + $1.added }, deleted: changes.reduce(0) { $0 + $1.deleted })
        }
        return .title(displayTitle)
    }

    /// The file the dock's diff shows: the anchor document when it changed, else the first changed file.
    var primaryDiffPath: String? {
        if let p = anchor.url.map({ AIWritePolicy.canonical($0.path) }), diffs[p] != nil { return p }
        return changes.first { diffs[$0.path] != nil }?.path
    }

    // MARK: Changes

    private func captureBaseline(_ path: String) {
        let p = AIWritePolicy.canonical(path)
        guard baselines[p] == nil else { return }
        let url = URL(fileURLWithPath: p)
        let b: Baseline
        if let snap = try? FileService.load(url) {
            if let text = snap.decoded?.text { b = .text(text) } else { b = .file(snap.modificationDate, snap.size) }
        } else {
            b = .missing
        }
        baselines[p] = b
        baselineOrder.append(p)
        if case .text(let t) = b, t.utf8.count <= 2_000_000 {
            let folder = hub.store.baselinesFolder(id)
            let name = UUID().uuidString + ".txt"
            baselineFiles[p] = name
            Task.detached(priority: .utility) {
                try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                try? Data(t.utf8).write(to: folder.appendingPathComponent(name), options: .atomic)
            }
        }
    }

    private func scheduleChangeRefresh() {
        diffTask?.cancel()
        diffTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            refreshChanges()
        }
    }

    /// Compares every touched file with its state before the agent first changed it.
    func refreshChanges() {
        let order = baselineOrder
        let base = baselines
        diffTask?.cancel()
        diffTask = Task {
            let result: [(AgentFileChange, GitFileDiff?)] = await Task.detached(priority: .userInitiated) {
                var out: [(AgentFileChange, GitFileDiff?)] = []
                for path in order {
                    guard let b = base[path] else { continue }
                    let url = URL(fileURLWithPath: path)
                    let snap = try? FileService.load(url)
                    switch b {
                    case .text(let old):
                        guard let new = snap?.decoded?.text else {
                            if snap == nil { out.append((AgentFileChange(path: path, added: 0, deleted: LineDiff.lines(old).count, hasLineDiff: false), nil)) }
                            continue
                        }
                        let d = LineDiff.diff(old: old, new: new)
                        if d.hasChanges { out.append((AgentFileChange(path: path, added: d.addedCount, deleted: d.deletedCount, hasLineDiff: true), d)) }
                    case .file(let date, let size):
                        if let snap {
                            if snap.modificationDate != date || snap.size != size {
                                out.append((AgentFileChange(path: path, added: 0, deleted: 0, hasLineDiff: false), nil))
                            }
                        } else {
                            out.append((AgentFileChange(path: path, added: 0, deleted: 0, hasLineDiff: false), nil))
                        }
                    case .missing:
                        if let new = snap?.decoded?.text {
                            let d = LineDiff.diff(old: "", new: new)
                            out.append((AgentFileChange(path: path, added: d.addedCount, deleted: 0, hasLineDiff: true), d))
                        } else if snap != nil {
                            out.append((AgentFileChange(path: path, added: 0, deleted: 0, hasLineDiff: false), nil))
                        }
                    }
                }
                return out
            }.value
            guard !Task.isCancelled else { return }
            let newChanges = result.map(\.0)
            var newDiffs: [String: GitFileDiff] = [:]
            for (c, d) in result { if let d { newDiffs[c.path] = d } }
            if newChanges != changes { changes = newChanges; if isSaved { scheduleSave() } }
            if newDiffs != diffs { diffs = newDiffs }
        }
    }

    // MARK: Transcript & persistence

    /// The conversation so far as plain text (user / AI turns), for a new session.
    private func transcript(limit: Int = 8000) -> String? {
        var parts: [String] = []
        var agentName = agent.title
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

    private func touch() { updated = Date() }

    var summaryRow: AgentSummary {
        AgentSummary(id: id, title: displayTitle, status: status, unread: unread, anchor: anchor,
                     created: created, updated: updated, filesChanged: changes.count)
    }

    var record: AgentRecord {
        AgentRecord(summary: summaryRow, cwd: cwd?.path, cliSession: cliSession,
                    entries: items.map(Self.entry), files: changes, baselines: baselineFiles.isEmpty ? nil : baselineFiles)
    }

    /// Streamed output is saved at most every 2 s (spec §5.2).
    private func scheduleSave() {
        guard !isBlank, saveTask == nil else { return }
        saveTask = Task {
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            saveTask = nil
            saveNow()
        }
    }

    func saveNow() {
        guard !isBlank else { return }
        saveTask?.cancel()
        saveTask = nil
        isSaved = true
        hub.save(self)
    }

    private func saveSummary() { hub.saveSummary(self) }

    static func entry(_ item: AIItem) -> AgentEntry {
        let atts = item.attachments.isEmpty ? nil : item.attachments
        let refs = item.references.isEmpty ? nil : item.references
        switch item.kind {
        case .user(let meta): return AgentEntry(role: .user, text: item.text, meta: meta, attachments: atts, references: refs)
        case .assistant: return AgentEntry(role: .assistant, text: item.text)
        case .thought: return AgentEntry(role: .thought, text: item.text)
        case .notice(let err): return AgentEntry(role: .notice, text: item.text, isError: err)
        case .backup(let file, let backup): return AgentEntry(role: .backup, text: item.text, backupFile: file, backupPath: backup)
        case .tool(let c):
            return AgentEntry(role: .tool, text: "", toolKind: c.kind,
                              toolStatus: c.status == "failed" ? "failed" : "completed", toolTitle: c.title, toolPaths: c.paths)
        }
    }

    static func item(_ e: AgentEntry) -> AIItem {
        switch e.role {
        case .user: return AIItem(kind: .user(meta: e.meta ?? ""), text: e.text, attachments: e.attachments ?? [], references: e.references ?? [])
        case .assistant: return AIItem(kind: .assistant, text: e.text)
        case .thought: return AIItem(kind: .thought, text: e.text)
        case .notice: return AIItem(kind: .notice(isError: e.isError ?? false), text: e.text)
        case .backup: return AIItem(kind: .backup(file: e.backupFile ?? "", backup: e.backupPath ?? ""), text: e.text)
        case .tool:
            return AIItem(kind: .tool(ACPToolCall(id: UUID().uuidString, title: e.toolTitle, kind: e.toolKind,
                                                  status: e.toolStatus, paths: e.toolPaths ?? [])), text: "")
        }
    }
}
