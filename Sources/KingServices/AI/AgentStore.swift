import Foundation

/// Where a conversation started (spec/v7/14-agents.md §1). Fixed at creation; paths follow renames.
public struct AgentAnchor: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable { case document, folder, project, webPage, smart, none }

    public var kind: Kind
    /// Document / folder path; for projects the selected item (if any); for web pages the snapshot file.
    public var path: String?
    public var projectID: UUID?
    public var pageID: UUID?
    public var pageURL: String?
    /// Smart view raw value (`recent`, `pinned`).
    public var smart: String?
    /// Display name: file, folder, project or page title.
    public var name: String

    public init(kind: Kind, path: String? = nil, projectID: UUID? = nil, pageID: UUID? = nil, pageURL: String? = nil,
                smart: String? = nil, name: String) {
        self.kind = kind; self.path = path; self.projectID = projectID; self.pageID = pageID
        self.pageURL = pageURL; self.smart = smart; self.name = name
    }

    public static let none = AgentAnchor(kind: .none, name: "")

    public var url: URL? { path.map { URL(fileURLWithPath: $0) } }

    /// Identifies the place for the dock (spec §4.1 「位置对话」): a project is one place whatever is selected.
    public var placeKey: String {
        switch kind {
        case .project: return "project:\(projectID?.uuidString ?? "")"
        case .webPage: return "web:\(pageID?.uuidString ?? "")"
        case .smart: return "smart:\(smart ?? "")"
        case .none: return "none"
        case .document, .folder: return "\(kind.rawValue):\(path ?? "")"
        }
    }

    /// Rewrites the path after a rename or move (directories rewrite children too).
    public func replacingPath(_ old: String, with new: String) -> AgentAnchor {
        guard let p = path else { return self }
        var out = self
        if p == old {
            out.path = new
            if kind == .document || kind == .folder { out.name = URL(fileURLWithPath: new).lastPathComponent }
        } else if p.hasPrefix(old + "/") {
            out.path = new + p.dropFirst(old.count)
        }
        return out
    }
}

/// A pasted or dropped attachment (spec §7.4).
public struct AgentAttachment: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable { case image, file, text }
    public var id: UUID
    public var kind: Kind
    /// Saved copy for images and pasted text; the original path for Finder files.
    public var path: String
    public var name: String
    public var size: Int64
    /// Pasted text: number of lines.
    public var lines: Int?

    public init(id: UUID = UUID(), kind: Kind, path: String, name: String, size: Int64, lines: Int? = nil) {
        self.id = id; self.kind = kind; self.path = path; self.name = name; self.size = size; self.lines = lines
    }

    public var url: URL { URL(fileURLWithPath: path) }

    public var mimeType: String {
        switch url.pathExtension.lowercased() {
        case "jpg", "jpeg": return "image/jpeg"
        case "gif": return "image/gif"
        case "webp": return "image/webp"
        case "heic": return "image/heic"
        case "tif", "tiff": return "image/tiff"
        default: return "image/png"
        }
    }
}

/// One line of a stored conversation.
public struct AgentEntry: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable { case user, assistant, thought, tool, notice, backup }
    public var role: Role
    public var text: String
    public var meta: String?
    public var isError: Bool?
    public var toolKind: String?
    public var toolStatus: String?
    public var toolTitle: String?
    public var toolPaths: [String]?
    public var attachments: [AgentAttachment]?
    public var references: [AgentAnchor]?
    /// Backup entries: the overwritten file and the saved draft.
    public var backupFile: String?
    public var backupPath: String?

    public init(role: Role, text: String, meta: String? = nil, isError: Bool? = nil, toolKind: String? = nil,
                toolStatus: String? = nil, toolTitle: String? = nil, toolPaths: [String]? = nil,
                attachments: [AgentAttachment]? = nil, references: [AgentAnchor]? = nil,
                backupFile: String? = nil, backupPath: String? = nil) {
        self.role = role; self.text = text; self.meta = meta; self.isError = isError; self.toolKind = toolKind
        self.toolStatus = toolStatus; self.toolTitle = toolTitle; self.toolPaths = toolPaths
        self.attachments = attachments; self.references = references
        self.backupFile = backupFile; self.backupPath = backupPath
    }
}

/// Shown states (spec §4.1): running (spinner), unread (blue dot), failed / interrupted (red dot), idle (nothing).
public enum AgentStatus: String, Codable, Sendable { case idle, running, failed, interrupted }

/// A file the conversation touched, with its accumulated line changes.
public struct AgentFileChange: Codable, Equatable, Sendable {
    public var path: String
    public var added: Int
    public var deleted: Int
    /// False for files without a line diff (images, PDF…).
    public var hasLineDiff: Bool

    public init(path: String, added: Int, deleted: Int, hasLineDiff: Bool) {
        self.path = path; self.added = added; self.deleted = deleted; self.hasLineDiff = hasLineDiff
    }
}

/// The index row: everything the sidebar and the list need without loading the conversation.
public struct AgentSummary: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var title: String
    public var status: AgentStatus
    public var unread: Bool
    public var anchor: AgentAnchor
    public var created: Date
    public var updated: Date
    public var filesChanged: Int

    public init(id: UUID, title: String, status: AgentStatus = .idle, unread: Bool = false, anchor: AgentAnchor,
                created: Date = Date(), updated: Date = Date(), filesChanged: Int = 0) {
        self.id = id; self.title = title; self.status = status; self.unread = unread; self.anchor = anchor
        self.created = created; self.updated = updated; self.filesChanged = filesChanged
    }
}

/// The CLI session a conversation runs in, for resuming it later (spec §8).
public struct AgentCLISession: Codable, Equatable, Sendable {
    public var agent: AIAgentID
    public var id: String
    /// The model and thinking level this conversation keeps, whatever the default becomes later.
    public var options: [String: String]?
    public init(agent: AIAgentID, id: String, options: [String: String]? = nil) {
        self.agent = agent; self.id = id; self.options = options
    }
}

/// A whole conversation on disk: `agents/<id>/conversation.json`.
public struct AgentRecord: Codable, Equatable, Sendable {
    public var summary: AgentSummary
    public var cwd: String?
    public var cliSession: AgentCLISession?
    public var entries: [AgentEntry]
    public var files: [AgentFileChange]
    /// Text of each touched file before the agent first changed it: path → file name in `baselines/`.
    public var baselines: [String: String]?

    public init(summary: AgentSummary, cwd: String? = nil, cliSession: AgentCLISession? = nil,
                entries: [AgentEntry] = [], files: [AgentFileChange] = [], baselines: [String: String]? = nil) {
        self.summary = summary; self.cwd = cwd; self.cliSession = cliSession; self.entries = entries; self.files = files
        self.baselines = baselines
    }
}

/// Every conversation, without a count limit (spec §5):
///
///     agents/index.json            summaries, newest first
///     agents/<id>/conversation.json
///     agents/<id>/attachments/      pasted images, pasted text, overwritten-draft backups
///
/// Writes go through one serial queue and replace files atomically. Not thread-safe for mutation: call from
/// one actor (the app uses the main actor).
public final class AgentStore: @unchecked Sendable {
    public let root: URL
    public private(set) var summaries: [AgentSummary] = []
    private let queue = DispatchQueue(label: "king.agents.store", qos: .utility)

    public init(root: URL = KingDirectories.standard.appSupport.appendingPathComponent("agents", isDirectory: true)) {
        self.root = root
        if let data = try? Data(contentsOf: indexURL), let list = try? Self.decoder.decode([AgentSummary].self, from: data) {
            summaries = list.sorted { $0.updated > $1.updated }
        }
    }

    private var indexURL: URL { root.appendingPathComponent("index.json") }
    public func folder(_ id: UUID) -> URL { root.appendingPathComponent(id.uuidString, isDirectory: true) }
    public func attachmentsFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("attachments", isDirectory: true) }
    public func baselinesFolder(_ id: UUID) -> URL { folder(id).appendingPathComponent("baselines", isDirectory: true) }
    private func recordURL(_ id: UUID) -> URL { folder(id).appendingPathComponent("conversation.json") }

    public func summary(_ id: UUID) -> AgentSummary? { summaries.first { $0.id == id } }

    public func load(_ id: UUID) -> AgentRecord? {
        guard let data = try? Data(contentsOf: recordURL(id)) else { return nil }
        return try? Self.decoder.decode(AgentRecord.self, from: data)
    }

    /// Saves the conversation and its index row.
    public func save(_ record: AgentRecord) {
        upsert(record.summary)
        let url = recordURL(record.summary.id)
        queue.async {
            guard let data = try? Self.encoder.encode(record) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    /// Updates only the index row (status, unread, title).
    public func update(_ summary: AgentSummary) {
        upsert(summary)
    }

    private func upsert(_ summary: AgentSummary) {
        summaries.removeAll { $0.id == summary.id }
        let i = summaries.firstIndex { $0.updated <= summary.updated } ?? summaries.endIndex
        summaries.insert(summary, at: i)
        persistIndex()
    }

    public func delete(_ id: UUID) {
        summaries.removeAll { $0.id == id }
        persistIndex()
        let dir = folder(id)
        queue.async { try? FileManager.default.removeItem(at: dir) }
    }

    /// After a crash or quit, nothing is running any more (spec §4.3).
    public func markRunningInterrupted() {
        var changed = false
        for i in summaries.indices where summaries[i].status == .running {
            summaries[i].status = .interrupted
            changed = true
            let id = summaries[i].id
            if var r = load(id) {
                r.summary.status = .interrupted
                let url = recordURL(id)
                queue.async { if let d = try? Self.encoder.encode(r) { try? d.write(to: url, options: .atomic) } }
            }
        }
        if changed { persistIndex() }
    }

    /// Ids whose title or content contains `query` (case-insensitive). Reads files: call off the main thread.
    public func search(_ query: String, in ids: [UUID]) -> Set<UUID> {
        let q = query.lowercased()
        var hits: Set<UUID> = []
        for id in ids {
            if summaries.first(where: { $0.id == id })?.title.lowercased().contains(q) == true { hits.insert(id); continue }
            if let data = try? Data(contentsOf: recordURL(id)), String(decoding: data, as: UTF8.self).lowercased().contains(q) {
                hits.insert(id)
            }
        }
        return hits
    }

    /// Waits until queued writes are on disk (tests, quitting).
    public func flush() { queue.sync {} }

    private func persistIndex() {
        let snapshot = summaries
        let url = indexURL
        queue.async {
            guard let data = try? Self.encoder.encode(snapshot) else { return }
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: url, options: .atomic)
        }
    }

    public static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .iso8601
        return e
    }()
    public static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()
}
