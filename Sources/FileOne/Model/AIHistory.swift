import Foundation
import KingServices

/// Local cache of past AI conversations (spec/v7/13-ai.md §4.3): read-only, at most `limit` records,
/// the oldest overwritten first. Stored in `Application Support/King/ai-history.json`.
struct AIHistoryRecord: Codable, Identifiable, Equatable {
    struct Entry: Codable, Equatable {
        enum Role: String, Codable { case user, assistant, thought, tool, notice }
        var role: Role
        var text: String
        var meta: String?
        var isError: Bool?
        var toolKind: String?
        var toolStatus: String?
        var toolTitle: String?
        var toolPaths: [String]?
    }

    var id: UUID
    var updated: Date
    var filePath: String
    var title: String
    /// CLIs / models used, e.g. 「Codex · GPT-6」.
    var agents: [String]
    var entries: [Entry]

    var fileName: String { URL(fileURLWithPath: filePath).lastPathComponent }

    var items: [AIItem] {
        entries.map { e in
            switch e.role {
            case .user: return AIItem(kind: .user(meta: e.meta ?? ""), text: e.text)
            case .assistant: return AIItem(kind: .assistant, text: e.text)
            case .thought: return AIItem(kind: .thought, text: e.text)
            case .notice: return AIItem(kind: .notice(isError: e.isError ?? false), text: e.text)
            case .tool:
                return AIItem(kind: .tool(ACPToolCall(id: UUID().uuidString, title: e.toolTitle, kind: e.toolKind,
                                                      status: e.toolStatus, paths: e.toolPaths ?? [])), text: "")
            }
        }
    }

    static func entries(_ items: [AIItem]) -> [Entry] {
        items.map { item in
            switch item.kind {
            case .user(let meta): return Entry(role: .user, text: item.text, meta: meta)
            case .assistant: return Entry(role: .assistant, text: item.text)
            case .thought: return Entry(role: .thought, text: item.text)
            case .notice(let err): return Entry(role: .notice, text: item.text, isError: err)
            case .tool(let c):
                return Entry(role: .tool, text: "", toolKind: c.kind, toolStatus: c.status == "completed" || c.status == "failed" ? c.status : "completed",
                             toolTitle: c.title, toolPaths: c.paths)
            }
        }
    }
}

@MainActor
final class AIHistoryStore {
    static let limit = 10
    private(set) var records: [AIHistoryRecord] = []
    private let file: URL

    init(file: URL = KingDirectories.standard.appSupport.appendingPathComponent("ai-history.json")) {
        self.file = file
        if let data = try? Data(contentsOf: file),
           let list = try? Self.decoder.decode([AIHistoryRecord].self, from: data) {
            records = list
        }
    }

    /// Inserts or replaces the record, newest first, keeping at most `limit`.
    func save(_ record: AIHistoryRecord) {
        records.removeAll { $0.id == record.id }
        records.insert(record, at: 0)
        if records.count > Self.limit { records.removeLast(records.count - Self.limit) }
        persist()
    }

    func remove(_ id: UUID) {
        records.removeAll { $0.id == id }
        persist()
    }

    func clear() {
        records = []
        persist()
    }

    private func persist() {
        let snapshot = records
        let file = self.file
        Task.detached(priority: .utility) {
            guard let data = try? Self.encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    nonisolated static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    nonisolated static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
