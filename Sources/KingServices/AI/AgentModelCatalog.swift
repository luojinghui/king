import Foundation

/// What a CLI offered the last time a session started: models, thinking levels and `/` commands.
/// New conversations show it right away instead of waiting for their own session (spec/v7/13-ai.md §1.1).
public struct AgentCatalogEntry: Codable, Sendable, Equatable {
    /// Options as a new session reports them, before the user's choices: `currentValue` is the CLI's default.
    public var options: [ACPConfigOption] = []
    /// Model value → the options that depend on it (Codex offers different thinking levels per model).
    public var perModel: [String: [ACPConfigOption]] = [:]
    public var commands: [ACPCommand] = []

    public init() {}

    static func model(in options: [ACPConfigOption]) -> ACPConfigOption? { options.first { $0.category == "model" } }

    /// A new session's options, before any preference was applied.
    mutating func recordDefaults(_ list: [ACPConfigOption]) {
        guard !list.isEmpty else { return }
        options = list
        recordDependents(list)
    }

    /// Options of a session where something was picked: takes over the choices, keeps the known defaults.
    mutating func recordChoices(_ list: [ACPConfigOption]) {
        guard !list.isEmpty else { return }
        recordDependents(list)
        guard !options.isEmpty else { options = list; return }
        guard let new = Self.model(in: list), let i = options.firstIndex(where: { $0.category == "model" }) else { return }
        let old = options[i].currentValue
        options[i] = new
        if new.choices.contains(where: { $0.value == old }) { options[i].currentValue = old }
    }

    private mutating func recordDependents(_ list: [ACPConfigOption]) {
        guard let m = Self.model(in: list) else { return }
        perModel[m.currentValue] = list.filter { $0.id != m.id }
        // Forget models the CLI no longer lists.
        perModel = perModel.filter { key, _ in m.choices.contains { $0.value == key } }
    }

    /// The options a new conversation will have once the user's choices are applied. Choices the CLI no longer
    /// offers are ignored, which leaves its default.
    public func resolved(preferences: [String: String]) -> [ACPConfigOption] {
        var out = options
        if let v = preferences["model"], let m = Self.model(in: out) { out = switching(out, model: m, to: v) }
        for (id, v) in preferences where id != "model" {
            guard let i = out.firstIndex(where: { $0.id == id }), out[i].choices.contains(where: { $0.value == v }) else { continue }
            out[i].currentValue = v
        }
        return out
    }

    /// `options` after picking another model, with that model's own thinking levels when they are known.
    public func switching(_ options: [ACPConfigOption], model: ACPConfigOption, to value: String) -> [ACPConfigOption] {
        guard value != model.currentValue, model.choices.contains(where: { $0.value == value }) else { return options }
        var model = model
        model.currentValue = value
        let rest = perModel[value] ?? options.filter { $0.id != model.id }
        return [model] + rest
    }
}

/// The catalog on disk: detected CLIs and their entries, so a restart starts where the last run ended.
/// Losing the file only costs one slow start.
public final class AgentModelCatalog: @unchecked Sendable {
    struct File: Codable {
        var version = 1
        var statuses: [AIAgentStatus] = []
        var entries: [String: AgentCatalogEntry] = [:]
    }

    private let url: URL
    private let state: Locked<File>
    private let queue = DispatchQueue(label: "king.ai.catalog", qos: .utility)

    public init(directories: KingDirectories = .standard) {
        url = directories.appSupport.appendingPathComponent("ai-catalog.json")
        let file = FileIO.readJSON(File.self, from: url)
        state = Locked(file?.version == 1 ? file! : File())
    }

    /// CLIs found by the last run, without those whose executable is gone.
    public var statuses: [AIAgentStatus] {
        state.current.statuses.filter { s in
            !s.isReady || s.executable.map { FileManager.default.isExecutableFile(atPath: $0.path) } == true
        }
    }

    public func setStatuses(_ list: [AIAgentStatus]) { change { $0.statuses = list } }

    public func entry(_ id: AIAgentID) -> AgentCatalogEntry? { state.current.entries[id.rawValue] }

    /// `isDefault`: a new session's own options, before the user's choices were applied.
    public func record(_ options: [ACPConfigOption], isDefault: Bool, for id: AIAgentID) {
        change {
            var e = $0.entries[id.rawValue] ?? AgentCatalogEntry()
            if isDefault { e.recordDefaults(options) } else { e.recordChoices(options) }
            $0.entries[id.rawValue] = e
        }
    }

    public func record(commands: [ACPCommand], for id: AIAgentID) {
        guard !commands.isEmpty else { return }
        change { $0.entries[id.rawValue, default: AgentCatalogEntry()].commands = commands }
    }

    /// Waits for pending writes (tests).
    func flush() { queue.sync {} }

    private func change(_ body: (inout File) -> Void) {
        let changed: File? = state.withLock {
            let old = $0
            body(&$0)
            return old.statuses == $0.statuses && old.entries == $0.entries ? nil : $0
        }
        guard changed != nil else { return }
        // Write whatever is newest when the queue gets here.
        queue.async { [url, state] in try? FileIO.writeJSON(state.current, to: url, pretty: false) }
    }
}
