import Foundation

/// Which AI service, model and thinking level a new conversation uses (spec/v7/13-ai.md §1.2):
/// the choice made in its project or space, else the default from Settings, else the CLI's own default.
public struct AIModelChoices: Codable, Equatable, Sendable {
    /// Options picked per service: option id → value. The model is stored under `model`.
    public struct Choice: Codable, Equatable, Sendable {
        /// Raw `AIAgentID`; nil → the first available service.
        var agent: String?
        var options: [String: [String: String]] = [:]

        public init(agent: AIAgentID? = nil, options: [AIAgentID: [String: String]] = [:]) {
            self.agent = agent?.rawValue
            self.options = Dictionary(uniqueKeysWithValues: options.map { ($0.key.rawValue, $0.value) })
        }
    }

    private var fallback: Choice
    private var scopes: [String: Choice] = [:]

    /// `fallback`: the default choice, e.g. the single remembered one of King 1.12 and earlier.
    public init(default fallback: Choice = Choice()) { self.fallback = fallback }

    /// Files of the library (projects have their own scope).
    public static let spaceScope = "space"
    public static func projectScope(_ id: UUID) -> String { "project:\(id.uuidString)" }

    // MARK: Default

    /// nil → the first available service.
    public var defaultAgent: AIAgentID? {
        get { fallback.agent.flatMap(AIAgentID.init) }
        set { fallback.agent = newValue?.rawValue }
    }

    public func defaultOptions(for agent: AIAgentID) -> [String: String] { fallback.options[agent.rawValue] ?? [:] }

    /// `value` nil: follow the CLI again.
    public mutating func setDefault(_ value: String?, option: String, for agent: AIAgentID) {
        var o = defaultOptions(for: agent)
        o[option] = value
        fallback.options[agent.rawValue] = o.isEmpty ? nil : o
    }

    public mutating func resetDefaultOptions(for agent: AIAgentID) { fallback.options[agent.rawValue] = nil }

    // MARK: Projects and the space

    public func hasChoice(in scope: String) -> Bool { scopes[scope] != nil }

    /// The service wanted in a scope, whether or not it is available.
    public func agent(in scope: String?) -> AIAgentID? {
        scope.flatMap { scopes[$0]?.agent }.flatMap(AIAgentID.init) ?? defaultAgent
    }

    /// The options wanted for a service. One picked in the scope is complete: later changes of the default don't mix in.
    public func options(for agent: AIAgentID, in scope: String?) -> [String: String] {
        scope.flatMap { scopes[$0]?.options[agent.rawValue] } ?? defaultOptions(for: agent)
    }

    public mutating func remember(_ agent: AIAgentID, options: [String: String], in scope: String) {
        var c = scopes[scope] ?? Choice()
        c.agent = agent.rawValue
        c.options[agent.rawValue] = options
        scopes[scope] = c
    }

    /// Back to the default.
    public mutating func forget(_ scope: String) { scopes[scope] = nil }
}
