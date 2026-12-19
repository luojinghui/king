import Foundation

/// Callbacks from an agent. They run on background tasks; hop to the main actor as needed.
public struct AIAgentHandlers: Sendable {
    public var update: @Sendable (_ sessionID: String, _ update: ACPUpdate) -> Void
    /// Returns the chosen option id, or nil to answer "cancelled".
    public var permission: @Sendable (_ sessionID: String, _ toolCall: ACPToolCall, _ options: [ACPPermissionOption]) async -> String?
    public var readFile: @Sendable (_ path: String, _ line: Int?, _ limit: Int?) async throws -> String
    public var writeFile: @Sendable (_ path: String, _ content: String) async throws -> Void
    public var exited: @Sendable (_ code: Int32, _ stderr: String) -> Void

    public init(update: @escaping @Sendable (String, ACPUpdate) -> Void,
                permission: @escaping @Sendable (String, ACPToolCall, [ACPPermissionOption]) async -> String?,
                readFile: @escaping @Sendable (String, Int?, Int?) async throws -> String,
                writeFile: @escaping @Sendable (String, String) async throws -> Void,
                exited: @escaping @Sendable (Int32, String) -> Void) {
        self.update = update; self.permission = permission; self.readFile = readFile
        self.writeFile = writeFile; self.exited = exited
    }
}

public struct AIAgentSession: Sendable, Equatable {
    public var id: String
    public var options: [ACPConfigOption]
    public var commands: [ACPCommand]

    public init(id: String, options: [ACPConfigOption], commands: [ACPCommand]) {
        self.id = id; self.options = options; self.commands = commands
    }
}

/// A running AI client, whatever protocol it speaks (spec/v7/13-ai.md §6). Updates use the ACP vocabulary.
public protocol AIAgentClient: AnyObject, Sendable {
    var agent: AIAgentID { get }
    var isRunning: Bool { get }
    func newSession(cwd: URL) async throws -> AIAgentSession
    /// Reattaches to a session the CLI saved earlier (Codex `thread/resume`, ACP `session/load`).
    /// Returns nil when the CLI cannot resume sessions (spec/v7/14-agents.md §8).
    func resumeSession(id: String, cwd: URL) async throws -> AIAgentSession?
    /// The agent accepts image prompt blocks.
    var supportsImages: Bool { get }
    /// Runs one turn; returns the stop reason (`end_turn`, `cancelled`, …).
    func prompt(session: String, blocks: [JSONValue]) async throws -> String
    func cancel(session: String)
    /// Changes a session option; returns the updated option list when known.
    func setOption(session: String, option: ACPConfigOption, value: String) async throws -> [ACPConfigOption]?
    func shutdown()
}

public enum AIAgentClients {
    /// Starts a local CLI or connects to the configured API.
    public static func start(_ status: AIAgentStatus, cwd: URL, path: [String], handlers: AIAgentHandlers,
                             configuration: ChatAPIConfiguration? = nil) async throws -> any AIAgentClient {
        switch status.protocol {
        case .chatCompletions:
            guard let configuration else { throw AIError.notInstalled(AIAgentSpec.spec(.api).installHint) }
            return ChatAPIClient(configuration: configuration, handlers: handlers)
        case .acp: return try await ACPClient.start(status, cwd: cwd, path: path, handlers: handlers)
        case .codexAppServer: return try await CodexAppServerClient.start(status, cwd: cwd, path: path, handlers: handlers)
        }
    }
}

extension AgentProcess {
    /// Spawns a detected agent with the discovered PATH.
    static func launch(_ status: AIAgentStatus, cwd: URL, path: [String]) throws -> AgentProcess {
        guard status.isReady, let exe = status.executable else {
            throw AIError.notInstalled(AIAgentSpec.spec(status.id).installHint)
        }
        return try AgentProcess(executable: exe, arguments: status.arguments, cwd: cwd,
                                environment: AIDiscoveryService.environment(path: path, executable: exe))
    }

    /// Runs the handshake; on failure stops the process and reports its stderr when it died.
    func whileStarting(_ body: () async throws -> Void) async throws {
        do {
            try await body()
        } catch {
            terminate(grace: 0.5)
            let tail = recentStderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if case AIError.disconnected = error, !tail.isEmpty { throw AIError.disconnected(String(tail.suffix(400))) }
            throw error
        }
    }
}
