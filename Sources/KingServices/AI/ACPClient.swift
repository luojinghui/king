import Foundation
import FileOneCore

/// One running agent CLI spoken to over ACP (spec/v7/13-ai.md §2–§4). Several sessions may share it.
public final class ACPClient: AIAgentClient, @unchecked Sendable {
    public typealias Handlers = AIAgentHandlers
    public typealias Session = AIAgentSession

    public let agent: AIAgentID
    public private(set) var agentName: String?
    /// Commands announced in `initialize` (some agents list them there before any session exists).
    public private(set) var initialCommands: [ACPCommand] = []
    /// `agentCapabilities.loadSession`: sessions can be reloaded with `session/load`.
    public private(set) var canLoadSessions = false
    public private(set) var supportsImages = false
    /// Sessions being reloaded: their replayed history is not forwarded (the app keeps its own record).
    private let loading = Locked<Set<String>>([])
    private let process: AgentProcess?
    private let rpc: JSONRPCConnection

    public static let startTimeout: TimeInterval = 60

    /// Starts the CLI and runs `initialize`.
    public static func start(_ status: AIAgentStatus, cwd: URL, path: [String], handlers: Handlers) async throws -> ACPClient {
        let process = try AgentProcess.launch(status, cwd: cwd, path: path)
        let client = ACPClient(agent: status.id, process: process, handlers: handlers)
        try await process.whileStarting { try await client.initialize() }
        return client
    }

    /// For tests: a client over an in-memory transport.
    public init(agent: AIAgentID, send: @escaping @Sendable (Data) -> Void, handlers: Handlers) {
        self.agent = agent
        process = nil
        rpc = JSONRPCConnection(send: send)
        wire(handlers)
    }

    private init(agent: AIAgentID, process: AgentProcess, handlers: Handlers) {
        self.agent = agent
        self.process = process
        rpc = JSONRPCConnection(send: { [weak process] in process?.writeLine($0) })
        wire(handlers)
        let rpc = self.rpc
        process.readLines({ rpc.receive($0) }, onEOF: { rpc.close(reason: "") })
        process.onExit { [weak process] code in
            let tail = process?.recentStderr ?? ""
            rpc.close(reason: code == 0 ? "" : String(tail.suffix(400)))
            handlers.exited(code, tail)
        }
    }

    /// Feeds one line from the agent (tests).
    public func receive(_ line: Data) { rpc.receive(line) }

    private func wire(_ h: Handlers) {
        rpc.onNotification = { [weak self] method, params in
            guard method == "session/update", let sid = params["sessionId"]?.stringValue, let u = params["update"] else { return }
            if self?.loading.current.contains(sid) == true { return }
            h.update(sid, ACPUpdate(u))
        }
        rpc.onRequest = { method, params in
            switch method {
            case "session/request_permission":
                guard let sid = params["sessionId"]?.stringValue, let tc = params["toolCall"].flatMap(ACPToolCall.init) else {
                    return .success(.object(["outcome": .object(["outcome": .string("cancelled")])]))
                }
                let options = ACPPermissionOption.list(params["options"])
                if let choice = await h.permission(sid, tc, options) {
                    return .success(.object(["outcome": .object(["outcome": .string("selected"), "optionId": .string(choice)])]))
                }
                return .success(.object(["outcome": .object(["outcome": .string("cancelled")])]))
            case "fs/read_text_file":
                guard let path = params["path"]?.stringValue else { return .failure(.init(code: -32602, message: L("Missing path", zh: "缺少 path"))) }
                do {
                    let text = try await h.readFile(path, params["line"]?.doubleValue.map(Int.init), params["limit"]?.doubleValue.map(Int.init))
                    return .success(.object(["content": .string(text)]))
                } catch {
                    return .failure(.init(code: -32000, message: error.localizedDescription))
                }
            case "fs/write_text_file":
                guard let path = params["path"]?.stringValue, let content = params["content"]?.stringValue else {
                    return .failure(.init(code: -32602, message: L("Missing path or content", zh: "缺少 path 或 content")))
                }
                do {
                    try await h.writeFile(path, content)
                    return .success(.null)
                } catch {
                    return .failure(.init(code: -32000, message: error.localizedDescription))
                }
            default:
                return .failure(.methodNotFound(method))
            }
        }
    }

    // MARK: Protocol

    func initialize() async throws {
        let params: JSONValue = .object([
            "protocolVersion": .number(1),
            "clientCapabilities": .object([
                "fs": .object(["readTextFile": .bool(true), "writeTextFile": .bool(true)]),
                "terminal": .bool(false),
            ]),
            "clientInfo": .object(["name": .string("King"), "title": .string("King"), "version": .string(Self.appVersion)]),
        ])
        let r = try await withTimeout(Self.startTimeout, L("Connecting to AI ", zh: "连接 AI ")) { try await self.rpc.request("initialize", params) }
        agentName = r["agentInfo"]?["name"]?.stringValue
        initialCommands = ACPCommand.list(r["_meta"]?["availableCommands"])
        canLoadSessions = r["agentCapabilities"]?["loadSession"]?.boolValue == true
        supportsImages = r["agentCapabilities"]?["promptCapabilities"]?["image"]?.boolValue == true
    }

    public func newSession(cwd: URL) async throws -> Session {
        let params: JSONValue = .object(["cwd": .string(cwd.path), "mcpServers": .array([])])
        let r = try await withTimeout(Self.startTimeout, L("Creating session", zh: "创建会话")) { try await self.rpc.request("session/new", params) }
        guard let id = r["sessionId"]?.stringValue else { throw AIError.rpc(code: 0, message: L("AI did not return a session", zh: "AI 没有返回会话")) }
        return Session(id: id, options: ACPConfigOption.fromSession(r), commands: initialCommands)
    }

    public func resumeSession(id: String, cwd: URL) async throws -> Session? {
        guard canLoadSessions else { return nil }
        loading.withLock { _ = $0.insert(id) }
        defer { loading.withLock { _ = $0.remove(id) } }
        let params: JSONValue = .object(["sessionId": .string(id), "cwd": .string(cwd.path), "mcpServers": .array([])])
        let r = try await withTimeout(Self.startTimeout, L("Restoring session", zh: "恢复会话")) { try await self.rpc.request("session/load", params) }
        return Session(id: id, options: ACPConfigOption.fromSession(r), commands: initialCommands)
    }

    /// Runs one turn; returns the stop reason (`end_turn`, `cancelled`, `max_tokens`, …).
    public func prompt(session: String, blocks: [JSONValue]) async throws -> String {
        let r = try await rpc.request("session/prompt", .object(["sessionId": .string(session), "prompt": .array(blocks)]))
        return r["stopReason"]?.stringValue ?? "end_turn"
    }

    public func cancel(session: String) {
        rpc.notify("session/cancel", .object(["sessionId": .string(session)]))
    }

    /// Changes a config option; returns the agent's updated option list when it sends one.
    public func setOption(session: String, option: ACPConfigOption, value: String) async throws -> [ACPConfigOption]? {
        if option.isLegacyModel {
            _ = try await rpc.request("session/set_model", .object(["sessionId": .string(session), "modelId": .string(value)]))
            return nil
        }
        let r = try await rpc.request("session/set_config_option", .object([
            "sessionId": .string(session), "configId": .string(option.id), "value": .string(value),
        ]))
        let list = ACPConfigOption.list(r["configOptions"])
        return list.isEmpty ? nil : list
    }

    public var isRunning: Bool { process?.isRunning ?? true }

    public func shutdown() {
        rpc.close(reason: "")
        process?.terminate()
    }

    static var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
    }
}

/// Runs `body`, failing with `AIError.timeout` after `seconds`. A body stuck on a pending RPC is left
/// behind (not awaited); closing the connection releases it.
func withTimeout<T: Sendable>(_ seconds: TimeInterval, _ what: String, _ body: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withCheckedThrowingContinuation { (c: CheckedContinuation<T, Error>) in
        let claimed = Locked(false)
        let claim: @Sendable () -> Bool = { claimed.withLock { done in defer { done = true }; return !done } }
        let task = Task {
            do {
                let v = try await body()
                if claim() { c.resume(returning: v) }
            } catch {
                if claim() { c.resume(throwing: error) }
            }
        }
        DispatchQueue.global().asyncAfter(deadline: .now() + seconds) {
            if claim() {
                task.cancel()
                c.resume(throwing: AIError.timeout(what))
            }
        }
    }
}
