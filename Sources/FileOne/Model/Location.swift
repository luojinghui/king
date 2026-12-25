import Foundation
import FileOneCore

/// Aggregated views that are not a folder on disk.
enum SmartView: String, Codable, CaseIterable, Hashable {
    case recent, pinned, trash

    var title: String {
        switch self {
        case .recent: return L("Recents", zh: "最近")
        case .pinned: return L("Pin", zh: "置顶")
        case .trash: return L("Trash", zh: "回收站")
        }
    }

    var symbolName: String {
        switch self {
        case .recent: return "clock"
        case .pinned: return "pin"
        case .trash: return "trash"
        }
    }
}

/// Where the window is. Every navigation (spec 01 §6) moves between locations.
enum Location: Hashable {
    /// A folder's gallery: inside the library, or any folder opened from Finder.
    case folder(URL)
    /// A single file in its viewer or editor.
    case document(URL)
    case smart(SmartView)
    /// A mounted project; `selection` is the selected file or folder inside it (not history).
    case project(id: UUID, selection: URL?)
    /// A page of the built-in browser (sidebar 「浏览」).
    case browse(UUID)
    /// An AI conversation page; nil is the 「新对话」 page (spec/v7/14-agents.md §7).
    case agent(UUID?)
    /// Every conversation (sidebar Agents 「全部」).
    case agents

    /// The file shown by the location, if any.
    var documentURL: URL? {
        switch self {
        case .document(let url): return url
        default: return nil
        }
    }

    var isDocument: Bool { documentURL != nil }

    var isBrowse: Bool { if case .browse = self { return true }; return false }

    /// File URLs normalized (standardized path, fixed directory hint) so equal places compare equal.
    var standardized: Location {
        func norm(_ u: URL, _ hint: URL.DirectoryHint) -> URL {
            URL(filePath: u.standardizedFileURL.path, directoryHint: hint)
        }
        switch self {
        case .folder(let u): return .folder(norm(u, .isDirectory))
        case .document(let u): return .document(norm(u, .notDirectory))
        case .project(let id, let sel): return .project(id: id, selection: sel.map { norm($0, .checkFileSystem) })
        case .smart, .browse, .agent, .agents: return self
        }
    }

    /// Same place, ignoring the project selection (which changes without history).
    func isSamePlace(as other: Location) -> Bool {
        switch (self, other) {
        case (.project(let a, _), .project(let b, _)): return a == b
        default: return self == other
        }
    }

    /// Rewrites paths after a rename or move. Directories rewrite every child path.
    func replacingURL(_ old: URL, with new: URL) -> Location {
        func rewrite(_ url: URL) -> URL {
            let o = old.standardizedFileURL.path, p = url.standardizedFileURL.path
            if p == o { return new.standardizedFileURL }
            if p.hasPrefix(o + "/") { return URL(fileURLWithPath: new.standardizedFileURL.path + p.dropFirst(o.count)) }
            return url
        }
        let out: Location
        switch self {
        case .folder(let u): out = .folder(rewrite(u))
        case .document(let u): out = .document(rewrite(u))
        case .project(let id, let sel): out = .project(id: id, selection: sel.map(rewrite))
        case .smart, .browse, .agent, .agents: out = self
        }
        return out.standardized
    }
}

/// Inspector page for documents (and, later, boards).
enum InspectorTab: String, Codable, Hashable {
    case outline, info, layers, properties
}

/// Per-entry position memory restored by back / forward. Content views write into the current
/// entry through `Workspace.updateSnapshot`; keep it small and value-typed.
struct LocationSnapshot: Equatable {
    /// Vertical scroll offset of the content (gallery, document, project preview).
    var scrollY: Double = 0
    /// Heading anchor to restore when the entry was reached through a link and never scrolled.
    var anchor: String?
    /// Selected item: a file path in galleries / projects, a node id on boards.
    var selectionID: String?
    /// Document zoom or board camera zoom.
    var zoom: Double?
    var inspectorTab: InspectorTab?
    /// Project outline page (`OutlineMode.rawValue`) and the change shown in its diff view.
    var projectOutlineMode: String?
    var projectChange: String?
    /// List this was opened from (最近, 置顶, an AI conversation); ⌘W returns there.
    var origin: Location?
}

struct NavigationEntry: Equatable {
    var location: Location
    var snapshot = LocationSnapshot()
}

/// Codable form of a location for the window session file.
struct StoredLocation: Codable, Equatable {
    enum Kind: String, Codable { case folder, document, smart, project, browse, agent, agents }
    var kind: Kind
    var path: String?
    var smart: SmartView?
    var projectID: UUID?

    init(_ location: Location) {
        switch location {
        case .folder(let u): kind = .folder; path = u.path
        case .document(let u): kind = .document; path = u.path
        case .smart(let s): kind = .smart; smart = s
        case .project(let id, let sel): kind = .project; projectID = id; path = sel?.path
        case .browse(let id): kind = .browse; projectID = id
        case .agent(let id): kind = .agent; projectID = id
        case .agents: kind = .agents
        }
    }

    var location: Location? {
        switch kind {
        case .folder: return path.map { .folder(URL(fileURLWithPath: $0)) }
        case .document: return path.map { .document(URL(fileURLWithPath: $0)) }
        case .smart: return smart.map { .smart($0) }
        case .project: return projectID.map { .project(id: $0, selection: path.map { URL(fileURLWithPath: $0) }) }
        case .browse: return projectID.map { .browse($0) }
        case .agent: return .agent(projectID)
        case .agents: return .agents
        }
    }
}
