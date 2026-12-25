import Foundation
import FileOneCore

/// AI providers available in the composer. Only local CLIs participate in executable discovery.
public enum AIAgentID: String, CaseIterable, Codable, Sendable, Identifiable {
    case codex, grok, google, api
    public static let localCLIs: [Self] = [.codex, .grok, .google]
    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .codex: return "Codex"
        case .grok: return "Grok"
        case .google: return "Google"
        case .api: return L("Custom API", zh: "自定义 API")
        }
    }

    /// Settings label, e.g. 「Google（agy / gemini）」.
    public var settingsTitle: String { self == .google ? "Google（agy / gemini）" : title }
}

/// How King talks to an agent.
public enum AIAgentProtocol: String, Codable, Sendable, Equatable {
    /// Agent Client Protocol over stdio (grok, agy, gemini, codex-acp).
    case acp
    /// Codex's own JSON-RPC app server (`codex app-server`), so plain `codex` installs work without an adapter.
    case codexAppServer
    case chatCompletions
}

public struct AIAgentLauncher: Sendable, Equatable {
    /// Executable name looked up on PATH.
    public var executable: String
    /// Arguments that start the stdio server.
    public var arguments: [String]
    public var `protocol`: AIAgentProtocol

    public init(executable: String, arguments: [String], protocol: AIAgentProtocol = .acp) {
        self.executable = executable; self.arguments = arguments; self.protocol = `protocol`
    }
}

public struct AIAgentSpec: Sendable {
    public var id: AIAgentID
    /// Tried in order; the first one found wins.
    public var launchers: [AIAgentLauncher]
    /// Shown when the CLI is missing.
    public var installHint: String
    /// Shown when the agent says it needs a login.
    public var loginCommand: String

    public static func spec(_ id: AIAgentID) -> AIAgentSpec {
        switch id {
        case .api:
            return AIAgentSpec(id: id, launchers: [], installHint: L("Configure the API in Settings → AI first.", zh: "请先在「设置 → AI」中配置 API。"), loginCommand: "")
        case .codex:
            return AIAgentSpec(id: id, launchers: [AIAgentLauncher(executable: "codex", arguments: ["app-server"], protocol: .codexAppServer),
                                                   AIAgentLauncher(executable: "codex-acp", arguments: [])],
                               installHint: L("codex not found (install: npm i -g @openai/codex)", zh: "未检测到 codex（安装：npm i -g @openai/codex）"), loginCommand: "codex login")
        case .grok:
            return AIAgentSpec(id: id, launchers: [AIAgentLauncher(executable: "grok", arguments: ["agent", "stdio"])],
                               installHint: L("grok not found", zh: "未检测到 grok"), loginCommand: "grok login")
        case .google:
            return AIAgentSpec(id: id, launchers: [AIAgentLauncher(executable: "agy", arguments: ["acp"]),
                                                   AIAgentLauncher(executable: "gemini", arguments: ["--experimental-acp"])],
                               installHint: L("agy or gemini not found", zh: "未检测到 agy 或 gemini"), loginCommand: "agy login")
        }
    }
}

/// User overrides from Settings → AI → 配置…: an executable path and/or ACP arguments.
public struct AIAgentOverride: Codable, Sendable, Equatable {
    public var path: String
    public var arguments: String

    public init(path: String = "", arguments: String = "") { self.path = path; self.arguments = arguments }
    public var isEmpty: Bool { path.trimmingCharacters(in: .whitespaces).isEmpty && arguments.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Splits the argument string on whitespace, honouring simple double quotes.
    public var argumentList: [String]? {
        let s = arguments.trimmingCharacters(in: .whitespaces)
        guard !s.isEmpty else { return nil }
        var out: [String] = [], cur = "", quoted = false
        for ch in s {
            if ch == "\"" { quoted.toggle(); continue }
            if ch == " " && !quoted { if !cur.isEmpty { out.append(cur); cur = "" }; continue }
            cur.append(ch)
        }
        if !cur.isEmpty { out.append(cur) }
        return out
    }
}

/// Detection result for one agent.
public struct AIAgentStatus: Codable, Sendable, Equatable, Identifiable {
    public enum State: String, Codable, Sendable, Equatable {
        case ready
        case missing
    }

    public var id: AIAgentID
    public var state: State
    public var executable: URL?
    public var arguments: [String]
    public var version: String?
    public var `protocol`: AIAgentProtocol

    public init(id: AIAgentID, state: State, executable: URL? = nil, arguments: [String] = [], version: String? = nil,
                protocol: AIAgentProtocol = .acp) {
        self.id = id; self.state = state; self.executable = executable; self.arguments = arguments; self.version = version
        self.protocol = `protocol`
    }

    public var isReady: Bool { state == .ready }

    /// Starts the same server (the version may differ).
    public func launchesSame(as o: AIAgentStatus) -> Bool {
        executable == o.executable && arguments == o.arguments && `protocol` == o.protocol
    }
}
