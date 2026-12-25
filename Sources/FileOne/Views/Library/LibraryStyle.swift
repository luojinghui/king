import AppKit
import SwiftUI
import FileOneCore
import KingServices

/// Card palette from the prototype (spec 02 §3, design/v7 `COLORS` and paper tokens).
enum LibraryStyle {
    static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? nsHex(dark) : nsHex(light) })
    }

    static func nsHex(_ v: UInt32) -> NSColor {
        NSColor(srgbRed: CGFloat((v >> 16) & 0xff) / 255, green: CGFloat((v >> 8) & 0xff) / 255,
                blue: CGFloat(v & 0xff) / 255, alpha: 1)
    }

    static func hex(_ v: UInt32) -> Color { Color(nsColor: nsHex(v)) }

    @MainActor static var card: Color { ThemeService.shared.colors.card }
    @MainActor static var paper: Color { ThemeService.shared.colors.paper }
    static let codeBackground = dynamic(0xf7f5f1, 0x232326)
    static let line = Color.primary.opacity(0.09)
    static let line2 = Color.primary.opacity(0.15)
    static let pinRed = hex(0xd0533f)
    static let pdfRed = hex(0xe5484d)
    static let selectionRing = Color.accentColor.opacity(0.62)

    static let keyword = dynamic(0x7a3fb8, 0xc39bf0)
    static let string = dynamic(0xb3541e, 0xe39b6b)
    static let number = dynamic(0x1f7a6d, 0x6fc7b8)
    static let comment = dynamic(0x9a958c, 0x77736c)

    static let columnGap: CGFloat = 18
    static let rowGap: CGFloat = 20
    /// Card column minimum width and height for the 「卡片尺寸」 setting (spec 08 §2).
    @MainActor static var minColumn: CGFloat { metrics(AppSettings.shared.cardSize).minColumn }
    /// 「简洁」 cards are a fixed 120 pt (spec 02 §3.2 扩展); other styles follow 「卡片尺寸」.
    @MainActor static var cardHeight: CGFloat {
        AppSettings.shared.cardStyle == .minimal ? minimalHeight : metrics(AppSettings.shared.cardSize).height
    }
    static let minimalHeight: CGFloat = 120

    /// 「杂志」 staggered height: stable per item, image-like types get the taller slots.
    @MainActor static func magazineHeight(_ item: KingItem) -> CGFloat {
        let base = metrics(AppSettings.shared.cardSize).height
        if item.isFolder { return base }
        let factors: [CGFloat] = [1.0, 1.2, 1.38, 1.1]
        var f = factors[Int(item.id.uuid.0 % 4)]
        if item.type == .png || item.type == .md { f = max(f, 1.2) }
        return (base * f).rounded()
    }

    static func metrics(_ size: CardSize) -> (minColumn: CGFloat, height: CGFloat) {
        switch size {
        case .small: return (132, 160)
        case .large: return (152, 188)
        }
    }
    static let radius: CGFloat = 14
}

extension Accent {
    var color: Color {
        switch self {
        case .blue: return LibraryStyle.hex(0x5b8def)
        case .amber: return LibraryStyle.hex(0xe3a23b)
        case .green: return LibraryStyle.hex(0x4fa774)
        case .rose: return LibraryStyle.hex(0xe2788b)
        case .violet: return LibraryStyle.hex(0x9b7be0)
        case .teal: return LibraryStyle.hex(0x3aa7a3)
        case .slate: return LibraryStyle.hex(0x7d8a99)
        }
    }

    var title: String {
        switch self {
        case .blue: return L("Blue", zh: "蓝")
        case .amber: return L("Amber", zh: "琥珀")
        case .green: return L("Green", zh: "绿")
        case .rose: return L("Rose", zh: "玫瑰")
        case .violet: return L("Violet", zh: "紫")
        case .teal: return L("Teal", zh: "青")
        case .slate: return L("Slate", zh: "石板")
        }
    }
}

extension ItemType {
    var symbolName: String {
        switch self {
        case .folder: return "folder.fill"
        case .md: return "doc.richtext"
        case .json: return "curlybraces"
        case .js, .css: return "chevron.left.forwardslash.chevron.right"
        case .html: return "globe"
        case .png: return "photo"
        case .pdf: return "doc.text"
        case .canvas, .flow: return "square.on.square.dashed"
        case .txt: return "doc.plaintext"
        case .other: return "doc"
        }
    }

    var title: String {
        switch self {
        case .folder: return L("Folder", zh: "文件夹")
        case .md: return L("MD Document", zh: "MD 文档")
        case .json: return "JSON"
        case .js: return "JavaScript"
        case .css: return "CSS"
        case .html: return L("HTML Page", zh: "HTML 页面")
        case .png: return L("Image", zh: "图片")
        case .pdf: return "PDF"
        case .canvas, .flow: return L("Canvas", zh: "无限画板")
        case .txt: return L("Plain Text", zh: "纯文本")
        case .other: return L("Other File", zh: "其他文件")
        }
    }
}

extension KingItem {
    /// Type badge text (monospaced, uppercase).
    var badge: String {
        switch type {
        case .md: return "MD"
        case .canvas, .flow: return L("Board", zh: "画板")
        case .folder: return L("Folder", zh: "文件夹")
        default:
            let ext = url.pathExtension.uppercased()
            return ext.isEmpty ? type.rawValue.uppercased() : ext
        }
    }

    var isWideCandidate: Bool { type == .canvas || type == .flow || type == .md }
}

/// Image loaded off the main thread and cached by path.
@MainActor
final class CardImageCache {
    static let shared = CardImageCache()
    private let cache = NSCache<NSString, NSImage>()

    func image(_ url: URL) -> NSImage? { cache.object(forKey: url.path as NSString) }

    /// The file's content changed on disk.
    func forget(_ url: URL) { cache.removeObject(forKey: url.path as NSString) }

    func load(_ url: URL) async -> NSImage? {
        if let hit = image(url) { return hit }
        let img = await Task.detached(priority: .utility) { () -> NSImage? in
            guard let src = CGImageSourceCreateWithURL(url as CFURL, nil),
                  let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                      kCGImageSourceCreateThumbnailFromImageAlways: true,
                      kCGImageSourceCreateThumbnailWithTransform: true,
                      kCGImageSourceThumbnailMaxPixelSize: 900,
                  ] as CFDictionary) else { return nil }
            return NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
        }.value
        if let img { cache.setObject(img, forKey: url.path as NSString) }
        return img
    }
}

/// Minimal syntax colouring for code-paper thumbnails.
enum CodeTint {
    static let keywords: Set<String> = ["import", "export", "from", "const", "let", "var", "function", "return", "if",
                                        "else", "for", "while", "class", "new", "true", "false", "null", "async",
                                        "await", "default", "this", "typeof", "undefined"]

    static func attributed(_ code: String, type: ItemType) -> AttributedString {
        var out = AttributedString()
        for (i, line) in code.components(separatedBy: "\n").enumerated() {
            if i > 0 { out += AttributedString("\n") }
            out += tint(line, type: type)
        }
        return out
    }

    private static func tint(_ line: String, type: ItemType) -> AttributedString {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("//") || trimmed.hasPrefix("/*") || trimmed.hasPrefix("*") {
            var a = AttributedString(line); a.foregroundColor = LibraryStyle.comment; return a
        }
        guard type != .txt else { return AttributedString(line) }
        var out = AttributedString()
        var token = ""
        var inString: Character?
        func flush() {
            guard !token.isEmpty else { return }
            var a = AttributedString(token)
            if keywords.contains(token) { a.foregroundColor = LibraryStyle.keyword }
            else if Double(token) != nil { a.foregroundColor = LibraryStyle.number }
            out += a
            token = ""
        }
        for ch in line {
            if let q = inString {
                token.append(ch)
                if ch == q {
                    var a = AttributedString(token); a.foregroundColor = LibraryStyle.string; out += a
                    token = ""; inString = nil
                }
            } else if ch == "\"" || ch == "'" || ch == "`" {
                flush(); token.append(ch); inString = ch
            } else if ch.isLetter || ch.isNumber || ch == "_" || ch == "." && Double(token) != nil {
                token.append(ch)
            } else {
                flush(); out += AttributedString(String(ch))
            }
        }
        if inString != nil {
            var a = AttributedString(token); a.foregroundColor = LibraryStyle.string; out += a
        } else { flush() }
        return out
    }
}

/// Relative time in the current UI language.
func relativeTime(_ date: Date) -> String {
    date.formatted(Date.RelativeFormatStyle(presentation: .named).locale(L10n.locale))
}
