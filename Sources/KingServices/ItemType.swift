import Foundation
import FileOneCore

/// Card/renderer type of a library or project item. Raw values match `FileType` in web/src/bridge/schema.ts.
public enum ItemType: String, Codable, Sendable, CaseIterable {
    case folder, md, json, js, css, html, png, pdf, canvas, flow, txt, other

    public static let canvasExtension = "kcanvas"
    public static let flowExtension = "kflow"

    /// Type of a file name (folders must be detected by the caller).
    public static func forFileName(_ name: String) -> ItemType {
        let ext = (name as NSString).pathExtension.lowercased()
        switch ext {
        case canvasExtension: return .canvas
        case flowExtension: return .flow
        case "txt", "text", "log": return .txt
        default: break
        }
        switch FileKind.forExtension(ext) {
        case .markdown: return .md
        case .html: return .html
        case .json: return .json
        case .code(.javascript), .code(.typescript): return .js
        case .code(.css): return .css
        case .code: return .txt
        case .image: return .png
        case .pdf: return .pdf
        case .text: return ext.isEmpty || ["csv", "tsv", "license", "readme", "gitignore"].contains(ext) ? .txt : .other
        case .media, .document, .binary: return .other
        }
    }

    public static func forURL(_ url: URL, isDirectory: Bool) -> ItemType {
        isDirectory ? .folder : forFileName(url.lastPathComponent)
    }

    /// Board files (`.kcanvas`, `.kflow`).
    public var isBoard: Bool { self == .canvas || self == .flow }
    /// Types summarized as code snippets on cards.
    public var isCode: Bool { self == .json || self == .js || self == .css || self == .txt }
    /// Types whose text can be edited in place.
    public var isTextEditable: Bool { [.md, .json, .js, .css, .html, .txt].contains(self) }
}

/// One direct child of a library folder, as shown in the gallery and list views.
public struct LibraryItem: Identifiable, Hashable, Sendable {
    /// Stable identity (see `FileIdentityService`).
    public var id: UUID
    public var url: URL
    public var name: String
    public var type: ItemType
    public var created: Date
    public var modified: Date
    /// Byte size for files; 0 for folders.
    public var size: Int64
    /// Number of visible direct children (folders only).
    public var childCount: Int?
    /// Metadata snapshot at listing time.
    public var meta: ItemMeta

    public init(id: UUID, url: URL, name: String, type: ItemType, created: Date, modified: Date, size: Int64,
                childCount: Int?, meta: ItemMeta = ItemMeta()) {
        self.id = id; self.url = url; self.name = name; self.type = type
        self.created = created; self.modified = modified; self.size = size
        self.childCount = childCount; self.meta = meta
    }

    public var isFolder: Bool { type == .folder }
    public var isPinned: Bool { meta.pinned }
    /// User accent, or the automatic one derived from the name.
    public var accent: Accent { meta.color ?? Accent.automatic(for: name) }
}
