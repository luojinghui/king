import Foundation

// Agent Client Protocol (https://agentclientprotocol.com) — only the parts King uses (spec/v7/13-ai.md §2–§4).
// Parsed leniently from JSONValue: agents differ in optional fields and add vendor `_meta`.

/// A session setting such as model or thinking level (`configOptions`, ACP "session config options").
public struct ACPConfigOption: Codable, Sendable, Equatable, Identifiable {
    public struct Choice: Codable, Sendable, Equatable, Hashable {
        public var value: String
        public var name: String
        public var description: String?
    }

    public var id: String
    public var name: String
    /// `model`, `thought_level`, `mode`, … (nil when the agent doesn't say).
    public var category: String?
    public var currentValue: String
    public var choices: [Choice]
    /// Synthesized from the older `models` field; changed with `session/set_model`.
    public var isLegacyModel = false

    public static let legacyModelID = "__king_models"

    public var currentChoice: Choice? { choices.first { $0.value == currentValue } }

    init?(_ v: JSONValue) {
        guard let id = v["id"]?.stringValue, v["type"]?.stringValue ?? "select" == "select" else { return nil }
        self.id = id
        name = v["name"]?.stringValue ?? id
        category = v["category"]?.stringValue
        currentValue = v["currentValue"]?.stringValue ?? ""
        var out: [Choice] = []
        func add(_ list: [JSONValue]) {
            for o in list {
                if let nested = o["options"]?.arrayValue { add(nested); continue }   // option groups
                guard let value = o["value"]?.stringValue else { continue }
                out.append(Choice(value: value, name: o["name"]?.stringValue ?? value, description: o["description"]?.stringValue))
            }
        }
        add(v["options"]?.arrayValue ?? [])
        choices = out
    }

    init(legacyModels v: JSONValue) {
        id = Self.legacyModelID
        name = "Model"
        category = "model"
        currentValue = v["currentModelId"]?.stringValue ?? ""
        choices = (v["availableModels"]?.arrayValue ?? []).compactMap { m in
            m["modelId"]?.stringValue.map { Choice(value: $0, name: m["name"]?.stringValue ?? $0, description: m["description"]?.stringValue) }
        }
        isLegacyModel = true
    }

    public init(id: String, name: String, category: String?, currentValue: String, choices: [Choice]) {
        self.id = id; self.name = name; self.category = category; self.currentValue = currentValue; self.choices = choices
    }

    static func list(_ v: JSONValue?) -> [ACPConfigOption] { (v?.arrayValue ?? []).compactMap(ACPConfigOption.init) }

    /// Config options of a session/new result, with the legacy `models` field as a fallback model picker.
    static func fromSession(_ result: JSONValue) -> [ACPConfigOption] {
        var options = list(result["configOptions"])
        if !options.contains(where: { $0.category == "model" }), let models = result["models"],
           models["availableModels"]?.arrayValue?.isEmpty == false {
            options.insert(ACPConfigOption(legacyModels: models), at: 0)
        }
        return options
    }
}

/// A slash command the agent offers (`available_commands_update`).
public struct ACPCommand: Codable, Sendable, Equatable, Hashable, Identifiable {
    public var name: String
    public var description: String
    public var hint: String?
    public var id: String { name }

    public init(name: String, description: String, hint: String? = nil) {
        self.name = name; self.description = description; self.hint = hint
    }

    static func list(_ v: JSONValue?) -> [ACPCommand] {
        (v?.arrayValue ?? []).compactMap { c in
            guard let name = c["name"]?.stringValue else { return nil }
            return ACPCommand(name: name, description: c["description"]?.stringValue ?? "", hint: c["input"]?["hint"]?.stringValue)
        }
    }
}

/// A tool call as reported so far. Updates only carry the fields that changed; merge with `merging`.
public struct ACPToolCall: Sendable, Equatable, Identifiable {
    public var id: String
    public var title: String?
    /// read, edit, delete, move, search, execute, think, fetch, other
    public var kind: String?
    /// pending, in_progress, completed, failed
    public var status: String?
    /// Absolute paths the call touches (locations and diff targets).
    public var paths: [String]
    /// Edited files with their new text when the agent sends it (`content[].type == "diff"`).
    public var diffPaths: [String]

    public init(id: String, title: String? = nil, kind: String? = nil, status: String? = nil,
                paths: [String] = [], diffPaths: [String] = []) {
        self.id = id; self.title = title; self.kind = kind; self.status = status; self.paths = paths; self.diffPaths = diffPaths
    }

    init?(_ v: JSONValue) {
        guard let id = v["toolCallId"]?.stringValue else { return nil }
        self.id = id
        title = v["title"]?.stringValue
        kind = v["kind"]?.stringValue ?? v["_meta"]?["x.ai/tool"]?["kind"]?.stringValue
        status = v["status"]?.stringValue
        var paths = (v["locations"]?.arrayValue ?? []).compactMap { $0["path"]?.stringValue }
        let diffs = (v["content"]?.arrayValue ?? []).filter { $0["type"]?.stringValue == "diff" }.compactMap { $0["path"]?.stringValue }
        for p in diffs where !paths.contains(p) { paths.append(p) }
        self.paths = paths
        diffPaths = diffs
    }

    public func merging(_ u: ACPToolCall) -> ACPToolCall {
        var m = self
        if let t = u.title { m.title = t }
        if let k = u.kind { m.kind = k }
        if let s = u.status { m.status = s }
        for p in u.paths where !m.paths.contains(p) { m.paths.append(p) }
        for p in u.diffPaths where !m.diffPaths.contains(p) { m.diffPaths.append(p) }
        return m
    }

    public var isFinished: Bool { status == "completed" || status == "failed" }
    /// Kinds that change files on disk.
    public var mayWrite: Bool { ["edit", "delete", "move", "execute"].contains(kind ?? "") || !diffPaths.isEmpty }
}

/// One `session/update` notification, reduced to what the UI shows.
public enum ACPUpdate: Sendable, Equatable {
    case message(String)
    case thought(String)
    case toolCall(ACPToolCall)
    case toolCallUpdate(ACPToolCall)
    case commands([ACPCommand])
    case configOptions([ACPConfigOption])
    case other(String)

    public init(_ update: JSONValue) {
        let kind = update["sessionUpdate"]?.stringValue ?? ""
        switch kind {
        case "agent_message_chunk":
            self = .message(Self.text(update["content"]))
        case "agent_thought_chunk":
            self = .thought(Self.text(update["content"]))
        case "tool_call":
            self = ACPToolCall(update).map(ACPUpdate.toolCall) ?? .other(kind)
        case "tool_call_update":
            self = ACPToolCall(update).map(ACPUpdate.toolCallUpdate) ?? .other(kind)
        case "available_commands_update":
            self = .commands(ACPCommand.list(update["availableCommands"]))
        case "config_option_update", "config_options_update":
            self = .configOptions(ACPConfigOption.list(update["configOptions"]))
        default:
            self = .other(kind)
        }
    }

    static func text(_ content: JSONValue?) -> String {
        guard let c = content else { return "" }
        if let t = c["text"]?.stringValue { return t }
        if let list = c.arrayValue { return list.map { text($0) }.joined() }
        return ""
    }
}

/// `session/request_permission` options.
public struct ACPPermissionOption: Sendable, Equatable {
    public var id: String
    public var name: String
    /// allow_once, allow_always, reject_once, reject_always
    public var kind: String

    public init(id: String, name: String, kind: String) { self.id = id; self.name = name; self.kind = kind }

    static func list(_ v: JSONValue?) -> [ACPPermissionOption] {
        (v?.arrayValue ?? []).compactMap { o in
            guard let id = o["optionId"]?.stringValue else { return nil }
            return ACPPermissionOption(id: id, name: o["name"]?.stringValue ?? id, kind: o["kind"]?.stringValue ?? "")
        }
    }
}
