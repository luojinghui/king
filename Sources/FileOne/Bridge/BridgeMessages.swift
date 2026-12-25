import Foundation
import FileOneCore
import KingServices

// Swift mirror of web/src/bridge/schema.ts (bridge v1). Keep in sync with schema.ts / PROTOCOL.md.
// Board document types (FileRef, BoardDocument, Accent, …) come from KingServices/BoardDocument.swift.

enum Bridge {
    static let version = 1
}

// MARK: native -> web

/// `doc.load` (all surfaces). Optional fields are omitted when nil.
struct DocLoadMessage: Encodable {
    let v = Bridge.version
    let type = "doc.load"
    var id: String
    var kind: String                // markdown | code | board
    var text: String
    var readOnly: Bool
    var language: String?
    var fileName: String
    var theme: String
    var dark: Bool
    var zoom: Double
    var rev: String
    var cards: [String: CardData]?
    var editing: Bool?
    var anchor: String?
    var readingWidth: Double?
    var softWrap: Bool?
    var formatOnView: Bool?
    var baseURL: String?
    var autoFocus: Bool?
    /// UI language: `en` or `zh-Hans`.
    var locale: String? = L10n.language.rawValue
}

struct ThemeSetMessage: Encodable { let v = Bridge.version; let type = "theme.set"; var theme: String; var dark: Bool }
struct ZoomSetMessage: Encodable { let v = Bridge.version; let type = "zoom.set"; var zoom: Double }
struct ModeSetMessage: Encodable { let v = Bridge.version; let type = "mode.set"; var editing: Bool }
struct FindRunMessage: Encodable { let v = Bridge.version; let type = "find.run"; var query: String; var index: Int }
struct OutlineGotoMessage: Encodable { let v = Bridge.version; let type = "outline.goto"; var index: Int }
/// Code surface: select and center a project-search match, highlighting every match of the query.
struct EditorRevealMessage: Encodable {
    let v = Bridge.version; let type = "editor.reveal"
    var line: Int; var column: Int; var length: Int; var text: String; var occurrence: Int
    var query: String; var caseSensitive: Bool; var wholeWord: Bool; var regex: Bool
}
struct EditorCommandMessage: Encodable { let v = Bridge.version; let type = "editor.command"; var command: String }
struct EditorOptionsMessage: Encodable {
    let v = Bridge.version; let type = "editor.options"
    var softWrap: Bool?; var readingWidth: Double?; var centered: Bool?; var formatOnView: Bool?
    /// md: extra scroll room below the text for the floating AI input.
    var bottomInset: Double?
}
/// Messages without payload: `find.clear`, `doc.requestText`.
struct BareMessage: Encodable { let v = Bridge.version; var type: String }

/// Diff surface (diff-view.js, spec/v7/12-git.md §3): whole-file diff, one kind char per line.
struct DiffLoadMessage: Encodable {
    let v = Bridge.version; let type = "diff.load"
    var id: String; var text: String; var kinds: String; var language: String?; var fileName: String
    var mode: String; var theme: String; var dark: Bool; var zoom: Double; var keepScroll: Bool?
    var locale: String? = L10n.language.rawValue
}
struct DiffSetModeMessage: Encodable { let v = Bridge.version; let type = "diff.setMode"; var mode: String }
struct DiffStepMessage: Encodable { let v = Bridge.version; let type = "diff.step"; var dir: Int }
/// Reply to `diff.step` and body of `diff.state`.
struct DiffStateReply: Decodable { var index: Int; var total: Int; var atEnd: Bool?; var atStart: Bool? }

struct BoardRefUpdatedMessage: Encodable { let v = Bridge.version; let type = "board.refUpdated"; var key: String; var card: CardData }
struct BoardRefMovedMessage: Encodable { let v = Bridge.version; let type = "board.refMoved"; var from: FileRef; var to: FileRef; var card: CardData }
struct BoardDropMessage: Encodable {
    let v = Bridge.version; let type = "board.drop"; var cards: [CardData]; var clientX: Double; var clientY: Double
}
struct BoardSelectMessage: Encodable { let v = Bridge.version; let type = "board.select"; var ids: [String]; var fit: Bool? }
struct BoardUpdateNodeMessage: Encodable {
    let v = Bridge.version; let type = "board.updateNode"; var id: String; var patch: [String: JSONValue]
}
/// Trackpad pinch for the board camera: `scale` multiplies the zoom around (x, y); nil = smart zoom (double tap).
struct BoardMagnifyMessage: Encodable { let v = Bridge.version; let type = "board.magnify"; var scale: Double?; var x: Double; var y: Double }
struct BoardCommandMessage: Encodable { let v = Bridge.version; let type = "board.command"; var command: String }
/// Settings › 画板: canvas grid, edge routing and the default direction of new mind maps.
struct BoardPrefsMessage: Encodable {
    let v = Bridge.version; let type = "board.prefs"; var grid: String; var edge: String; var mindDir: String
    var locale: String
    @MainActor init(_ s: AppSettings) {
        grid = s.boardGrid.rawValue; edge = s.edgeStyle.rawValue; mindDir = s.mindmapLayout.rawValue
        locale = s.language.rawValue
    }
}

struct FindResult: Decodable { var count: Int; var index: Int }
struct TextReply: Decodable { var text: String }

/// Reply to `doc.save`.
struct SaveResult: Encodable { var ok: Bool; var rev: String?; var error: String? }

// MARK: shared value types

/// Everything needed to draw the shared Card inside a board (schema.ts `CardData`).
struct CardData: Codable, Equatable {
    var ref: FileRef
    var name: String
    var title: String
    var type: String
    var accent: String
    var pinned: Bool
    var modified: String
    var relTime: String
    var excerpt: String?
    var codeSnippet: String?
    var thumbURL: String?
    var coverURL: String?
    var emoji: String?
    var childCount: Int?
    var childThumbs: [String]?
    var projectName: String?
    var missing: String?
    var htmlURL: String?
}

struct FileListItem: Encodable {
    var ref: FileRef
    var name: String
    var type: String
    var accent: String
    var group: String
}

// MARK: web -> native

struct DocChanged: Decodable { var id: String; var text: String; var dirty: Bool? }
struct DocSave: Decodable { var id: String; var text: String; var rev: String? }
struct ScrollMessage: Decodable { var anchor: String; var y: Double? }
struct LinkOpen: Decodable { var href: String }
struct LogMessage: Decodable { var level: String; var message: String }
struct NavOpen: Decodable {
    struct From: Decodable { var camera: Camera?; var selection: [String]?; var anchor: String? }
    var ref: FileRef
    var from: From?
}
struct AssetResolve: Decodable { var refs: [FileRef] }
struct FilesList: Decodable { var scope: String; var query: String }
/// `files.create`: a new md / json / board file next to the board (reply: CardData).
struct FilesCreate: Decodable { var kind: String; var name: String }
struct RefAction: Decodable { var ref: FileRef; var action: String }
struct CopyText: Decodable { var text: String }

/// Outline entry from the md editor's `ui.state` (`index` feeds `outline.goto`).
struct WebOutlineItem: Decodable, Equatable { var level: Int; var text: String; var index: Int }
struct LayerItem: Decodable, Equatable, Identifiable { var id: String; var kind: String; var label: String; var depth: Int; var color: String? }
struct BoardStats: Decodable, Equatable { var nodes: Int; var edges: Int; var groups: Int; var refs: Int }

/// `ui.state`: one struct for all surfaces (fields are optional per surface).
struct UIState: Decodable {
    var canUndo: Bool?
    var canRedo: Bool?
    var selection: [String]?
    var layers: [LayerItem]?
    var outline: [WebOutlineItem]?
    var selected: JSONValue?
    var stats: BoardStats?
    var refs: [FileRef]?
    var members: Int?
    var dirty: Bool?
}

// MARK: JSON helpers

enum BridgeJSON {
    /// Encodable -> Foundation object (for `callAsyncJavaScript` arguments / handler replies).
    static func object(_ value: some Encodable) -> Any? {
        guard let data = try? JSONEncoder().encode(value) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Foundation object (message body / JS result) -> Decodable.
    static func decode<T: Decodable>(_ type: T.Type, from object: Any?) -> T? {
        guard let object, JSONSerialization.isValidJSONObject(object) || object is String || object is NSNumber,
              let data = try? JSONSerialization.data(withJSONObject: object, options: [.fragmentsAllowed]) else { return nil }
        return try? JSONDecoder().decode(T.self, from: data)
    }
}
