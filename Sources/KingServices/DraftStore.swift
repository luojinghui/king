import Foundation

/// Unsaved edit buffer (09-data §1): `Application Support/King/drafts/<fileID>.draft`.
public struct Draft: Codable, Hashable, Sendable {
    public var fileID: String
    public var text: String
    /// Opaque cursor/selection position (e.g. ProseMirror or CodeMirror offset).
    public var cursor: Int?
    public var savedAt: Date
    public init(fileID: String, text: String, cursor: Int? = nil, savedAt: Date = Date()) {
        self.fileID = fileID; self.text = text; self.cursor = cursor; self.savedAt = savedAt
    }
}

/// Draft persistence. `fileID` is a library UUID string or a stable key for project/external files.
public struct DraftStore: Sendable {
    public let directory: URL

    public init(directories: KingDirectories = .standard) { directory = directories.draftsDirectory }

    public func url(for fileID: String) -> URL {
        let safe = fileID.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
        return directory.appendingPathComponent("\(safe).draft")
    }

    public func save(_ draft: Draft) throws { try FileIO.writeJSON(draft, to: url(for: draft.fileID), pretty: false) }

    public func load(_ fileID: String) -> Draft? { FileIO.readJSON(Draft.self, from: url(for: fileID)) }

    public func remove(_ fileID: String) { try? FileManager.default.removeItem(at: url(for: fileID)) }

    /// Ids of all stored drafts.
    public func allIDs() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? [])
            .filter { $0.hasSuffix(".draft") }.map { String($0.dropLast(6)) }
    }
}
