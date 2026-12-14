import Foundation

/// Source language used for syntax highlighting.
public enum CodeLanguage: String, Codable, Sendable {
    case json, javascript, typescript, css, html, xml, markdown, swift, python, shell, yaml, generic
}

/// The viewer family a file is routed to.
public enum FileKind: Equatable, Sendable {
    case markdown
    case html
    case json
    case code(CodeLanguage)
    case text
    case image
    case pdf
    /// Audio or video played with AVKit.
    case media
    /// Documents previewed with Quick Look: Office, iWork, RTF, fonts.
    case document
    case binary

    public static func forURL(_ url: URL) -> FileKind {
        forExtension(url.pathExtension)
    }

    public static func forExtension(_ rawExt: String) -> FileKind {
        let ext = rawExt.lowercased()
        switch ext {
        case "md", "markdown", "mdown", "mkd", "mdx": return .markdown
        case "html", "htm", "xhtml": return .html
        case "json", "jsonc", "geojson", "webmanifest": return .json
        case "js", "mjs", "cjs", "jsx": return .code(.javascript)
        case "ts", "tsx", "mts", "cts": return .code(.typescript)
        case "css", "scss", "less", "sass": return .code(.css)
        case "xml", "plist", "xsd", "svgz": return .code(.xml)
        case "swift": return .code(.swift)
        case "py", "pyw": return .code(.python)
        case "sh", "bash", "zsh", "fish", "command": return .code(.shell)
        case "yml", "yaml", "toml", "ini", "conf", "cfg", "properties", "env": return .code(.yaml)
        case "c", "h", "m", "mm", "cpp", "hpp", "cc", "go", "rs", "java", "kt", "kts", "rb", "php",
             "lua", "sql", "vue", "svelte", "dart", "scala", "cs", "gradle", "r", "pl":
            return .code(.generic)
        case "txt", "text", "log", "csv", "tsv", "rtf0", "gitignore", "", "license", "readme":
            return .text
        case "png", "jpg", "jpeg", "jpe", "gif", "heic", "heif", "avif", "tif", "tiff", "bmp", "webp", "ico", "icns",
             "svg", "psd", "jp2", "tga", "dng", "cr2", "cr3", "nef", "arw", "raf", "orf", "rw2":
            return .image
        case "pdf": return .pdf
        case "mp4", "m4v", "mov", "qt", "mp3", "m4a", "m4b", "wav", "aac", "aif", "aiff", "aifc", "flac", "caf",
             "3gp", "ts":
            return .media
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx", "key", "pages", "numbers", "rtf", "rtfd", "odt",
             "ods", "odp", "ttf", "otf", "ttc", "usdz", "reality", "epub":
            return .document
        case "zip", "gz", "tgz", "bz2", "xz", "7z", "rar", "dmg", "pkg", "app", "exe", "dll", "so", "dylib",
             "o", "a", "class", "jar", "avi", "mkv", "wmv", "flv", "webm", "woff", "woff2",
             "sqlite", "db", "bin", "iso":
            return .binary
        default:
            return .text // unknown extensions are sniffed as text and fall back to binary when undecodable
        }
    }

    /// Whether the kind is backed by an editable text buffer.
    public var isText: Bool {
        switch self {
        case .markdown, .html, .json, .code, .text: return true
        case .image, .pdf, .media, .document, .binary: return false
        }
    }

    /// Plain source and text files open straight into the editor and save automatically.
    public var isLiveEditable: Bool {
        switch self {
        case .code, .text: return true
        default: return false
        }
    }

    public var hasRenderedPreview: Bool { self == .markdown || self == .html }

    /// Whether pinch and the zoom pill apply to this viewer.
    public var supportsZoom: Bool {
        switch self {
        case .media, .document, .binary: return false
        default: return true
        }
    }

    public var language: CodeLanguage {
        switch self {
        case .markdown: return .markdown
        case .html: return .html
        case .json: return .json
        case .code(let l): return l
        default: return .generic
        }
    }

    /// SF Symbol used in tabs, recents and the file tree.
    public var symbolName: String {
        switch self {
        case .markdown: return "doc"
        case .html: return "chevron.left.forwardslash.chevron.right"
        case .json: return "curlybraces"
        case .code(.javascript), .code(.typescript): return "j.square"
        case .code(.css): return "curlybraces"
        case .code: return "chevron.left.forwardslash.chevron.right"
        case .text: return "doc.plaintext"
        case .image: return "photo"
        case .pdf: return "doc.richtext"
        case .media: return "play.rectangle"
        case .document: return "doc.text.image"
        case .binary: return "doc.questionmark"
        }
    }
}
