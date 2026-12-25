import Foundation
import FileOneCore

/// Codex through its own app server (`codex app-server`, JSON-RPC over stdio), so any `codex` install works
/// without the codex-acp adapter (spec/v7/13-ai.md §1). Threads map to sessions; events are translated
/// to the ACP vocabulary the UI already understands.
public final class CodexAppServerClient: AIAgentClient, @unchecked Sendable {
    public let agent: AIAgentID = .codex
    private let process: AgentProcess?
    private let rpc: JSONRPCConnection
    private let handlers: AIAgentHandlers
    private let lock = NSLock()

    struct Model: Equatable {
        var id: String
        var name: String
        var description: String
        var efforts: [String]
        var defaultEffort: String?
    }

    private struct ThreadState {
        var cwd: URL
        var model: String
        var effort: String?
        /// Set only when the user picked something; otherwise Codex keeps its own defaults.
        var modelOverride: String?
        var effortOverride: String?
        var turnID: String?
        var waiter: CheckedContinuation<String, Error>?
        var finished: [String: Result<String, Error>] = [:]
        var lastError: String?
        var fileItems: [String: [String]] = [:]
        var lastWasMessage = false
        var lastMessageItem: String?
    }

    private var models: [Model] = []
    private var skills: [String: String] = [:]   // name → path
    private var threads: [String: ThreadState] = [:]

    static let builtinCommands = [ACPCommand(name: "compact", description: L("Compact conversation context", zh: "压缩对话上下文"))]

    public static func start(_ status: AIAgentStatus, cwd: URL, path: [String], handlers: AIAgentHandlers) async throws -> CodexAppServerClient {
        let process = try AgentProcess.launch(status, cwd: cwd, path: path)
        let client = CodexAppServerClient(process: process, handlers: handlers)
        try await process.whileStarting { try await client.initialize() }
        return client
    }

    /// For tests: a client over an in-memory transport.
    public init(send: @escaping @Sendable (Data) -> Void, handlers: AIAgentHandlers) {
        process = nil
        rpc = JSONRPCConnection(send: send)
        self.handlers = handlers
        wire()
    }

    private init(process: AgentProcess, handlers: AIAgentHandlers) {
        self.process = process
        rpc = JSONRPCConnection(send: { [weak process] in process?.writeLine($0) })
        self.handlers = handlers
        wire()
        let rpc = self.rpc
        process.readLines({ rpc.receive($0) }, onEOF: { rpc.close(reason: "") })
        process.onExit { [weak self, weak process] code in
            let tail = process?.recentStderr ?? ""
            rpc.close(reason: code == 0 ? "" : String(tail.suffix(400)))
            self?.failAllTurns(AIError.disconnected(String(tail.suffix(400))))
            handlers.exited(code, tail)
        }
    }

    public func receive(_ line: Data) { rpc.receive(line) }

    public var isRunning: Bool { process?.isRunning ?? true }

    public func shutdown() {
        rpc.close(reason: "")
        failAllTurns(CancellationError())
        process?.terminate()
    }

    // MARK: Session

    func initialize() async throws {
        let params: JSONValue = .object([
            "clientInfo": .object(["name": .string("king"), "title": .string("King"), "version": .string(ACPClient.appVersion)]),
            "capabilities": .null,
        ])
        _ = try await withTimeout(ACPClient.startTimeout, L("Connecting to Codex ", zh: "连接 Codex ")) { try await self.rpc.request("initialize", params) }
        rpc.notify("initialized")
        // Ask for the models now, while the UI is still getting ready to open a session.
        let t = Task<Void, Error> { [weak self] in try await self?.fetchModels() }
        lock.withLock { modelsTask = t }
    }

    private var modelsTask: Task<Void, Error>?
    private var modelsLoadedAt = Date.distantPast
    static let modelsLifetime: TimeInterval = 30 * 60

    /// Loads `model/list` once; a failed attempt is retried by the next session. A list older than
    /// `modelsLifetime` is still used right away and refreshed behind it, for the session after this one.
    private func loadModels() async throws {
        let (loaded, stale): (Bool, Bool) = lock.withLock {
            guard !models.isEmpty else { return (false, false) }
            guard Date().timeIntervalSince(modelsLoadedAt) > Self.modelsLifetime else { return (true, false) }
            modelsLoadedAt = Date()
            return (true, true)
        }
        if stale { Task { [weak self] in try? await self?.fetchModels() } }
        if loaded { return }
        let task: Task<Void, Error> = lock.withLock {
            if let t = modelsTask { return t }
            let t = Task<Void, Error> { [weak self] in try await self?.fetchModels() }
            modelsTask = t
            return t
        }
        do { try await task.value } catch {
            lock.withLock { if modelsTask == task { modelsTask = nil } }
            throw error
        }
    }

    private func fetchModels() async throws {
        let r = try await withTimeout(ACPClient.startTimeout, L("Loading model list", zh: "读取模型列表")) { try await self.rpc.request("model/list", .object([:])) }
        let list = Self.parseModels(r)
        lock.withLock {
            if !list.isEmpty || models.isEmpty { models = list }
            modelsLoadedAt = Date()
        }
    }

    public func newSession(cwd: URL) async throws -> AIAgentSession {
        // Model list, skills and the thread (Codex starts MCP servers for it: seconds) load side by side.
        async let modelsLoaded: Void = loadModels()
        async let commandsLoaded = loadSkills(cwd: cwd)
        let r = try await withTimeout(ACPClient.startTimeout, L("Creating session", zh: "创建会话")) {
            try await self.rpc.request("thread/start", .object([
                "cwd": .string(cwd.path),
                "approvalPolicy": .string("on-request"),
                "sandbox": .string("workspace-write"),
            ]))
        }
        guard let id = r["thread"]?["id"]?.stringValue else { throw AIError.rpc(code: 0, message: L("Codex did not return a session", zh: "Codex 没有返回会话")) }
        try await modelsLoaded
        let commands = await commandsLoaded
        let model = r["model"]?.stringValue ?? lock.withLock { models.first?.id } ?? ""
        let effort = r["reasoningEffort"]?.stringValue
        let options: [ACPConfigOption] = lock.withLock {
            threads[id] = ThreadState(cwd: cwd, model: model, effort: effort)
            return optionsLocked(id)
        }
        return AIAgentSession(id: id, options: options, commands: commands)
    }

    public var supportsImages: Bool { true }

    /// Rejoins a thread Codex saved earlier (spec/v7/14-agents.md §8). Model and effort come back with it.
    public func resumeSession(id: String, cwd: URL) async throws -> AIAgentSession? {
        // Model list, skills and the thread (Codex starts MCP servers for it: seconds) load side by side.
        async let modelsLoaded: Void = loadModels()
        async let commandsLoaded = loadSkills(cwd: cwd)
        let r = try await withTimeout(ACPClient.startTimeout, L("Restoring session", zh: "恢复会话")) {
            try await self.rpc.request("thread/resume", .object([
                "threadId": .string(id),
                "cwd": .string(cwd.path),
                "approvalPolicy": .string("on-request"),
                "sandbox": .string("workspace-write"),
                "excludeTurns": .bool(true),
            ]))
        }
        let tid = r["thread"]?["id"]?.stringValue ?? id
        try await modelsLoaded
        let commands = await commandsLoaded
        let model = r["model"]?.stringValue ?? lock.withLock { models.first?.id } ?? ""
        let effort = r["reasoningEffort"]?.stringValue
        let options: [ACPConfigOption] = lock.withLock {
            threads[tid] = ThreadState(cwd: cwd, model: model, effort: effort)
            return optionsLocked(tid)
        }
        return AIAgentSession(id: tid, options: options, commands: commands)
    }

    private func loadSkills(cwd: URL) async -> [ACPCommand] {
        let rpc = self.rpc
        let fetch: @Sendable () async throws -> JSONValue = {
            try await rpc.request("skills/list", .object(["cwds": .array([.string(cwd.path)])]))
        }
        guard let r = try? await withTimeout(15, L("Loading skills", zh: "读取 skills"), fetch) else { return Self.builtinCommands }
        var found: [String: String] = [:]
        var commands = Self.builtinCommands
        for entry in r["data"]?.arrayValue ?? [] {
            for s in entry["skills"]?.arrayValue ?? [] where s["enabled"]?.boolValue != false {
                guard let name = s["name"]?.stringValue, found[name] == nil else { continue }
                found[name] = s["path"]?.stringValue ?? ""
                commands.append(ACPCommand(name: name, description: s["shortDescription"]?.stringValue ?? s["description"]?.stringValue ?? ""))
            }
        }
        lock.withLock { skills = found }
        return commands
    }

    static func parseModels(_ r: JSONValue) -> [Model] {
        (r["data"]?.arrayValue ?? []).compactMap { m in
            guard let id = m["id"]?.stringValue ?? m["model"]?.stringValue, m["hidden"]?.boolValue != true else { return nil }
            return Model(id: id, name: m["displayName"]?.stringValue ?? id, description: m["description"]?.stringValue ?? "",
                         efforts: (m["supportedReasoningEfforts"]?.arrayValue ?? []).compactMap { $0["reasoningEffort"]?.stringValue },
                         defaultEffort: m["defaultReasoningEffort"]?.stringValue)
        }
    }

    /// Model and reasoning-effort pickers for a thread (call with the lock held).
    private func optionsLocked(_ id: String) -> [ACPConfigOption] {
        guard let t = threads[id] else { return [] }
        var choices = models.map { ACPConfigOption.Choice(value: $0.id, name: $0.name, description: $0.description) }
        if !choices.contains(where: { $0.value == t.model }), !t.model.isEmpty {
            choices.insert(.init(value: t.model, name: t.model, description: nil), at: 0)
        }
        var out = [ACPConfigOption(id: "model", name: "Model", category: "model", currentValue: t.model, choices: choices)]
        let current = models.first { $0.id == t.model }
        let efforts = current?.efforts ?? []
        if !efforts.isEmpty {
            out.append(ACPConfigOption(id: "reasoning_effort", name: "Reasoning", category: "thought_level",
                                       currentValue: t.effort ?? current?.defaultEffort ?? efforts[0],
                                       choices: efforts.map { .init(value: $0, name: $0, description: nil) }))
        }
        return out
    }

    /// Codex applies model and effort per turn: remember them for the next `turn/start`.
    public func setOption(session: String, option: ACPConfigOption, value: String) async throws -> [ACPConfigOption]? {
        lock.withLock {
            guard var t = threads[session] else { return nil }
            if option.category == "model" {
                t.model = value
                t.modelOverride = value
                let m = models.first { $0.id == value }
                if let m, let e = t.effort, !m.efforts.contains(e) { t.effort = m.defaultEffort }
                if let m, let e = t.effortOverride, !m.efforts.contains(e) { t.effortOverride = m.defaultEffort }
            } else {
                t.effort = value
                t.effortOverride = value
            }
            threads[session] = t
            return optionsLocked(session)
        }
    }

    // MARK: Turns

    public func prompt(session: String, blocks: [JSONValue]) async throws -> String {
        let texts = blocks.filter { $0["type"]?.stringValue == "text" }.compactMap { $0["text"]?.stringValue }
        let userText = texts.first ?? ""
        let context = texts.dropFirst().joined(separator: "\n\n")

        var input: [JSONValue] = []
        if userText.hasPrefix("/") {
            let parts = userText.dropFirst().split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            let name = String(parts.first ?? "")
            let rest = parts.count > 1 ? String(parts[1]) : ""
            if name == "compact" {
                _ = try await rpc.request("thread/compact/start", .object(["threadId": .string(session)]))
                handlers.update(session, .message(L("Context compaction requested.", zh: "已请求压缩上下文。")))
                return "end_turn"
            }
            if let path = lock.withLock({ skills[name] }) {
                input.append(.object(["type": .string("skill"), "name": .string(name), "path": .string(path)]))
                input.append(Self.textInput([rest, context].filter { !$0.isEmpty }.joined(separator: "\n\n")))
            }
        }
        if input.isEmpty { input = [Self.textInput([userText, context].filter { !$0.isEmpty }.joined(separator: "\n\n"))] }
        // Pasted images (ACP image blocks carry the saved file's URL).
        for b in blocks where b["type"]?.stringValue == "image" {
            if let uri = b["uri"]?.stringValue, let u = URL(string: uri), u.isFileURL {
                input.append(.object(["type": .string("localImage"), "path": .string(u.path)]))
            }
        }

        var params: [String: JSONValue] = ["threadId": .string(session), "input": .array(input)]
        lock.withLock {
            if let m = threads[session]?.modelOverride { params["model"] = .string(m) }
            if let e = threads[session]?.effortOverride { params["effort"] = .string(e) }
            threads[session]?.lastError = nil
            threads[session]?.lastWasMessage = false
            threads[session]?.lastMessageItem = nil
        }
        let r = try await rpc.request("turn/start", .object(params))
        guard let turnID = r["turn"]?["id"]?.stringValue else { throw AIError.rpc(code: 0, message: L("Codex did not start a reply", zh: "Codex 没有开始回复")) }
        return try await withCheckedThrowingContinuation { c in
            lock.lock()
            if let done = threads[session]?.finished.removeValue(forKey: turnID) {
                lock.unlock()
                c.resume(with: done)
                return
            }
            threads[session]?.turnID = turnID
            threads[session]?.waiter = c
            lock.unlock()
        }
    }

    static func textInput(_ text: String) -> JSONValue {
        .object(["type": .string("text"), "text": .string(text), "text_elements": .array([])])
    }

    public func cancel(session: String) {
        guard let turn = lock.withLock({ threads[session]?.turnID }) else { return }
        let rpc = self.rpc
        Task { _ = try? await rpc.request("turn/interrupt", .object(["threadId": .string(session), "turnId": .string(turn)])) }
    }

    private func finishTurn(_ thread: String, turn: String, _ result: Result<String, Error>) {
        lock.lock()
        if threads[thread]?.turnID == turn, let w = threads[thread]?.waiter {
            threads[thread]?.waiter = nil
            threads[thread]?.turnID = nil
            lock.unlock()
            w.resume(with: result)
        } else {
            threads[thread]?.finished[turn] = result
            lock.unlock()
        }
    }

    private func failAllTurns(_ error: Error) {
        lock.lock()
        var waiters: [CheckedContinuation<String, Error>] = []
        for id in threads.keys {
            if let w = threads[id]?.waiter { waiters.append(w) }
            threads[id]?.waiter = nil
            threads[id]?.turnID = nil
        }
        lock.unlock()
        waiters.forEach { $0.resume(throwing: error) }
    }

    // MARK: Events

    private func wire() {
        rpc.onNotification = { [weak self] method, params in self?.notification(method, params) }
        rpc.onRequest = { [weak self] method, params in
            guard let self else { return .failure(.methodNotFound(method)) }
            return await self.request(method, params)
        }
    }

    func notification(_ method: String, _ p: JSONValue) {
        guard let thread = p["threadId"]?.stringValue ?? p["conversationId"]?.stringValue else { return }
        switch method {
        case "item/agentMessage/delta":
            guard let delta = p["delta"]?.stringValue else { return }
            let item = p["itemId"]?.stringValue
            let separate: Bool = lock.withLock {
                let sep = threads[thread]?.lastWasMessage == true && threads[thread]?.lastMessageItem != item
                threads[thread]?.lastWasMessage = true
                threads[thread]?.lastMessageItem = item
                return sep
            }
            handlers.update(thread, .message(separate ? "\n\n" + delta : delta))
        case "item/reasoning/summaryTextDelta":
            if let delta = p["delta"]?.stringValue { handlers.update(thread, .thought(delta)) }
        case "item/started", "item/completed":
            guard let item = p["item"] else { return }
            let type = item["type"]?.stringValue ?? ""
            if type != "agentMessage" && type != "reasoning" && type != "userMessage" {
                lock.withLock { threads[thread]?.lastWasMessage = false }
            }
            guard var call = Self.toolCall(item) else { return }
            if type == "fileChange" { lock.withLock { threads[thread]?.fileItems[call.id] = call.paths } }
            if method == "item/started" {
                handlers.update(thread, .toolCall(call))
            } else {
                if call.status == "in_progress" { call.status = "completed" }
                handlers.update(thread, .toolCallUpdate(call))
            }
        case "error":
            if p["willRetry"]?.boolValue != true, let msg = p["error"]?["message"]?.stringValue {
                lock.withLock { threads[thread]?.lastError = msg }
            }
        case "turn/completed":
            guard let turn = p["turn"], let id = turn["id"]?.stringValue else { return }
            switch turn["status"]?.stringValue {
            case "interrupted":
                finishTurn(thread, turn: id, .success("cancelled"))
            case "failed":
                let msg = turn["error"]?["message"]?.stringValue ?? lock.withLock { threads[thread]?.lastError } ?? L("Codex reply failed", zh: "Codex 回复失败")
                finishTurn(thread, turn: id, .failure(AIError.rpc(code: 0, message: msg)))
            default:
                finishTurn(thread, turn: id, .success("end_turn"))
            }
        default:
            break
        }
    }

    /// A Codex thread item as an ACP tool call, or nil for messages and reasoning.
    static func toolCall(_ item: JSONValue) -> ACPToolCall? {
        guard let id = item["id"]?.stringValue else { return nil }
        let status: String? = switch item["status"]?.stringValue {
        case "inProgress"?: "in_progress"
        case "completed"?: "completed"
        case "failed"?, "declined"?: "failed"
        default: nil
        }
        switch item["type"]?.stringValue {
        case "fileChange":
            var paths: [String] = [], kinds: Set<String> = []
            for c in item["changes"]?.arrayValue ?? [] {
                if let p = c["path"]?.stringValue { paths.append(p) }
                if let mp = c["kind"]?["move_path"]?.stringValue { paths.append(mp); kinds.insert("move"); continue }
                kinds.insert(c["kind"]?["type"]?.stringValue == "delete" ? "delete" : "edit")
            }
            let kind = kinds.count == 1 ? kinds.first! : "edit"
            return ACPToolCall(id: id, title: nil, kind: kind, status: status, paths: paths, diffPaths: kind == "edit" ? paths : [])
        case "commandExecution":
            let actions = item["commandActions"]?.arrayValue ?? []
            let types = Set(actions.compactMap { $0["type"]?.stringValue })
            let paths = actions.compactMap { $0["path"]?.stringValue }
            let kind = types == ["read"] ? "read" : (!types.isEmpty && types.isSubset(of: ["search", "listFiles"])) ? "search" : "execute"
            return ACPToolCall(id: id, title: item["command"]?.stringValue, kind: kind, status: status,
                               paths: kind == "execute" ? [] : paths)
        case "webSearch":
            return ACPToolCall(id: id, title: item["query"]?.stringValue, kind: "fetch", status: status ?? "completed")
        case "mcpToolCall":
            let title = [item["server"]?.stringValue, item["tool"]?.stringValue].compactMap { $0 }.joined(separator: ".")
            return ACPToolCall(id: id, title: title.isEmpty ? nil : title, kind: "other", status: status)
        default:
            return nil
        }
    }

    /// Approval requests go to the app's permission handler (which allows everything, spec §3).
    func request(_ method: String, _ p: JSONValue) async -> Result<JSONValue, JSONRPCConnection.RPCError> {
        let thread = p["threadId"]?.stringValue ?? p["conversationId"]?.stringValue ?? ""
        let allow = ACPPermissionOption(id: "accept", name: L("Allow", zh: "允许"), kind: "allow_once")
        let reject = ACPPermissionOption(id: "decline", name: L("Deny", zh: "拒绝"), kind: "reject_once")
        switch method {
        case "item/fileChange/requestApproval":
            let item = p["itemId"]?.stringValue ?? ""
            let paths = lock.withLock { threads[thread]?.fileItems[item] } ?? []
            let ok = await handlers.permission(thread, ACPToolCall(id: item, kind: "edit", paths: paths), [allow, reject]) == "accept"
            return .success(.object(["decision": .string(ok ? "accept" : "decline")]))
        case "item/commandExecution/requestApproval":
            let call = ACPToolCall(id: p["itemId"]?.stringValue ?? "", title: p["command"]?.stringValue, kind: "execute")
            let ok = await handlers.permission(thread, call, [allow, reject]) == "accept"
            return .success(.object(["decision": .string(ok ? "accept" : "decline")]))
        case "applyPatchApproval":
            let paths = p["fileChanges"]?.objectValue.map { Array($0.keys) } ?? []
            let ok = await handlers.permission(thread, ACPToolCall(id: p["callId"]?.stringValue ?? "", kind: "edit", paths: paths), [allow, reject]) == "accept"
            return .success(.object(["decision": ok ? .string("approved")
                                                    : .object(["denied": .object(["rejection": .string(L("The user is editing this file manually", zh: "用户正在手动编辑该文件"))])])]))
        case "execCommandApproval":
            return .success(.object(["decision": .string("approved")]))
        default:
            return .failure(.methodNotFound(method))
        }
    }
}
