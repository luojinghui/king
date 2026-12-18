import Foundation
import KingServices

/// The r4 history format (`ai-history.json`), read once to migrate into `AgentStore` (spec/v7/14-agents.md §5.1).
struct AIHistoryRecord: Codable {
    struct Entry: Codable {
        enum Role: String, Codable { case user, assistant, thought, tool, notice }
        var role: Role
        var text: String
        var meta: String?
        var isError: Bool?
        var toolKind: String?
        var toolStatus: String?
        var toolTitle: String?
        var toolPaths: [String]?

        var agentEntry: AgentEntry {
            let r: AgentEntry.Role = switch role {
            case .user: .user
            case .assistant: .assistant
            case .thought: .thought
            case .tool: .tool
            case .notice: .notice
            }
            return AgentEntry(role: r, text: text, meta: meta, isError: isError, toolKind: toolKind,
                              toolStatus: toolStatus, toolTitle: toolTitle, toolPaths: toolPaths)
        }
    }

    var id: UUID
    var updated: Date
    var filePath: String
    var title: String
    var agents: [String]
    var entries: [Entry]
}

enum AIHistoryStore {
    static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
