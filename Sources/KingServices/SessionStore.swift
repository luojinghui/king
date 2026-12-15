import Foundation

/// A navigation location (01-shell). Kept generic: `kind` plus identifiers, so the UI can evolve freely.
public struct NavLocation: Codable, Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case libraryFolder, document, project, projectFile, recents, pinned, trash, search, other
    }

    public var kind: Kind
    /// Library file/folder id.
    public var fileID: UUID?
    /// Project id for project locations.
    public var projectID: UUID?
    /// Relative path hint (library- or project-relative) or absolute path for external files.
    public var path: String?
    /// Anything else the UI needs (e.g. search query).
    public var extra: [String: String]?

    public init(kind: Kind, fileID: UUID? = nil, projectID: UUID? = nil, path: String? = nil, extra: [String: String]? = nil) {
        self.kind = kind; self.fileID = fileID; self.projectID = projectID; self.path = path; self.extra = extra
    }
}

/// One entry of a window's navigation stack with an opaque UI snapshot (scroll, selection, …).
public struct HistoryEntry: Codable, Hashable, Sendable {
    public var location: NavLocation
    public var snapshot: [String: JSONValue]
    public init(location: NavLocation, snapshot: [String: JSONValue] = [:]) {
        self.location = location; self.snapshot = snapshot
    }
}

public struct WindowSession: Codable, Hashable, Sendable {
    public static let historyLimit = 50

    public var id: UUID
    public var frame: String?
    public var sidebarVisible: Bool
    public var sidebarWidth: Double?
    public var inspectorVisible: Bool
    public var fullScreen: Bool
    public var history: [HistoryEntry]
    /// Index of the current entry in `history`.
    public var historyIndex: Int
    /// Free-form extra UI state.
    public var extra: [String: JSONValue]

    public init(id: UUID = UUID(), frame: String? = nil, sidebarVisible: Bool = true, sidebarWidth: Double? = nil,
                inspectorVisible: Bool = true, fullScreen: Bool = false, history: [HistoryEntry] = [],
                historyIndex: Int = 0, extra: [String: JSONValue] = [:]) {
        self.id = id; self.frame = frame; self.sidebarVisible = sidebarVisible; self.sidebarWidth = sidebarWidth
        self.inspectorVisible = inspectorVisible; self.fullScreen = fullScreen; self.history = history
        self.historyIndex = historyIndex; self.extra = extra
    }

    public var current: HistoryEntry? { history.indices.contains(historyIndex) ? history[historyIndex] : nil }

    /// Keeps at most 50 entries (drops the oldest, adjusting the index).
    public mutating func trimHistory() {
        let overflow = history.count - Self.historyLimit
        guard overflow > 0 else { return }
        history.removeFirst(overflow)
        historyIndex = max(0, historyIndex - overflow)
    }
}

/// Per-file view state (zoom, scroll anchor, editing, draft, inspector tab).
public struct FileViewState: Codable, Hashable, Sendable {
    public var zoom: Double?
    public var scrollAnchor: String?
    public var editing: Bool?
    public var draftID: String?
    public var inspectorTab: String?
    public init(zoom: Double? = nil, scrollAnchor: String? = nil, editing: Bool? = nil, draftID: String? = nil, inspectorTab: String? = nil) {
        self.zoom = zoom; self.scrollAnchor = scrollAnchor; self.editing = editing; self.draftID = draftID; self.inspectorTab = inspectorTab
    }
}

public struct BoardViewState: Codable, Hashable, Sendable {
    public var camera: Camera?
    public var selection: [String]
    public init(camera: Camera? = nil, selection: [String] = []) { self.camera = camera; self.selection = selection }
}

public struct ProjectViewState: Codable, Hashable, Sendable {
    public var selectedPath: String?
    public var expanded: [String]
    public var outlineCollapsed: Bool
    public var filter: String?
    public init(selectedPath: String? = nil, expanded: [String] = [], outlineCollapsed: Bool = false, filter: String? = nil) {
        self.selectedPath = selectedPath; self.expanded = expanded; self.outlineCollapsed = outlineCollapsed; self.filter = filter
    }
}

/// The whole session (09-data §6): windows plus per-file, per-board and per-project state keyed by id string.
public struct SessionSnapshot: Codable, Hashable, Sendable {
    public var version: Int
    public var windows: [WindowSession]
    public var files: [String: FileViewState]
    public var boards: [String: BoardViewState]
    public var projects: [String: ProjectViewState]

    public init(windows: [WindowSession] = [], files: [String: FileViewState] = [:],
                boards: [String: BoardViewState] = [:], projects: [String: ProjectViewState] = [:]) {
        self.version = 1; self.windows = windows; self.files = files; self.boards = boards; self.projects = projects
    }
}

/// Loads/saves `Application Support/King/session.json`.
public struct SessionStore: Sendable {
    public let fileURL: URL

    public init(directories: KingDirectories = .standard) { fileURL = directories.sessionFile }

    public func load() -> SessionSnapshot { FileIO.readJSON(SessionSnapshot.self, from: fileURL) ?? SessionSnapshot() }

    public func save(_ snapshot: SessionSnapshot) throws {
        var s = snapshot
        for i in s.windows.indices { s.windows[i].trimHistory() }
        try FileIO.writeJSON(s, to: fileURL, pretty: false)
    }
}
