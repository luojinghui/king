import Foundation

public enum FileNamingError: Error, LocalizedError, Equatable {
    case empty
    case invalidCharacters
    case reserved
    case tooLong
    case exists(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return L("Enter a file name.", zh: "请输入文件名。")
        case .invalidCharacters: return L("File names can't contain “/” or “:”.", zh: "文件名不能包含 “/” 或 “:”。")
        case .reserved: return L("“.” and “..” can't be used as file names.", zh: "不能使用 “.” 或 “..” 作为文件名。")
        case .tooLong: return L("The file name is too long.", zh: "文件名太长。")
        case .exists(let name): return L("“\(name)” already exists in this folder. Choose a different name.",
                                         zh: "“\(name)”已在此文件夹中。请换一个名称。")
        }
    }
}

public enum FileNaming {
    public static let defaultBase = "Untitled"
    public static let defaultExtension = "md"

    public static func validate(_ name: String) -> FileNamingError? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .empty }
        if trimmed.contains("/") || trimmed.contains(":") || trimmed.contains("\0") { return .invalidCharacters }
        if trimmed == "." || trimmed == ".." { return .reserved }
        if trimmed.utf8.count > 255 { return .tooLong }
        return nil
    }

    /// The first free default name: `Untitled.md`, `Untitled 2.md`, ...
    public static func nextDefaultName(in directory: URL, base: String = defaultBase, ext: String = defaultExtension,
                                       exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> String {
        let suffix = ext.isEmpty ? "" : ".\(ext)"
        var n = 1
        while true {
            let name = n == 1 ? "\(base)\(suffix)" : "\(base) \(n)\(suffix)"
            if !exists(directory.appendingPathComponent(name)) { return name }
            n += 1
        }
    }

    /// Range (in UTF-16 units) of the base name, i.e. everything before the last extension.
    public static func baseNameRange(of name: String) -> NSRange {
        let ns = name as NSString
        let dot = ns.range(of: ".", options: .backwards)
        if dot.location == NSNotFound || dot.location == 0 { return NSRange(location: 0, length: ns.length) }
        return NSRange(location: 0, length: dot.location)
    }
}

// MARK: Auto-naming new Markdown documents

extension FileNaming {
    /// Characters kept from the title / first text when a new document names itself.
    public static let autoNameLength = 10

    /// `Untitled` / `未命名文档` / numbered variants: names a new Markdown document gets before it names itself.
    public static func isDefaultDocumentBase(_ base: String, defaultBase: String? = nil) -> Bool {
        if let defaultBase { return matchesDefaultBase(base, defaultBase) }
        return matchesDefaultBase(base, "Untitled") || matchesDefaultBase(base, "未命名文档")
    }

    /// Whether a new document still has nothing in it: only its starter content, give or take whitespace
    /// (editors re-serialize it). Markdown is also blank with just an empty heading or paragraph.
    public static func isBlankDocument(_ text: String, starter: String, markdown: Bool) -> Bool {
        func squeezed(_ s: String) -> String { s.filter { !$0.isWhitespace } }
        var body = squeezed(text)
        if body.isEmpty || body == squeezed(starter) { return true }
        guard markdown else { return false }
        body = body.replacingOccurrences(of: "<br/>", with: "")
        return body.allSatisfy { $0 == "#" }
    }

    private static func matchesDefaultBase(_ base: String, _ defaultBase: String) -> Bool {
        guard base.hasPrefix(defaultBase) else { return false }
        let rest = base.dropFirst(defaultBase.count)
        if rest.isEmpty { return true }
        guard rest.first == " " else { return false }
        let digits = rest.dropFirst()
        return !digits.isEmpty && digits.allSatisfy(\.isASCIIDigit)
    }

    /// Base name suggested by a Markdown body: the first level-1 heading if there is one, otherwise
    /// the first text of the document; at most `autoNameLength` characters. Nil when there is no text.
    public static func suggestedBaseName(fromMarkdown text: String, length: Int = autoNameLength) -> String? {
        var lines: [Substring] = []
        var inFence = false
        var inFrontMatter = false
        for (i, raw) in text.split(separator: "\n", omittingEmptySubsequences: false).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if i == 0, line == "---" { inFrontMatter = true; continue }
            if inFrontMatter { if line == "---" || line == "..." { inFrontMatter = false }; continue }
            if line.hasPrefix("```") || line.hasPrefix("~~~") { inFence.toggle(); continue }
            if inFence { continue }
            lines.append(Substring(line))
        }
        if let h1 = lines.first(where: { $0.hasPrefix("# ") || $0 == "#" }),
           let name = clean(String(h1.dropFirst()), length: length) {
            return name
        }
        var collected = ""
        for line in lines {
            guard let piece = clean(stripBlockMarkers(String(line)), length: length) else { continue }
            collected += collected.isEmpty ? piece : " " + piece
            if collected.count >= length { break }
        }
        return clean(collected, length: length)
    }

    /// Drops heading / list / quote / table markers at the start of a line.
    private static func stripBlockMarkers(_ line: String) -> String {
        var s = Substring(line)
        while true {
            let before = s
            s = s.drop { $0 == " " }
            if s.first == "#" { s = s.drop { $0 == "#" } }
            else if s.first == ">" { s = s.dropFirst() }
            else if let f = s.first, "-*+".contains(f), s.dropFirst().first == " " { s = s.dropFirst(2) }
            else if s.hasPrefix("[ ] ") || s.hasPrefix("[x] ") || s.hasPrefix("[X] ") { s = s.dropFirst(4) }
            else if let dot = s.firstIndex(where: { $0 == "." || $0 == ")" }), dot != s.startIndex,
                    s[s.startIndex..<dot].allSatisfy(\.isASCIIDigit), s[s.index(after: dot)...].first == " " {
                s = s[s.index(after: dot)...]
            }
            if s == before { break }
        }
        // Horizontal rules and table separators carry no text.
        if s.allSatisfy({ "-*_=|: ".contains($0) }) { return "" }
        return String(s)
    }

    /// Strips inline Markdown and characters that can't be in a file name; nil when nothing is left.
    private static func clean(_ text: String, length: Int) -> String? {
        var s = text
        // Images / links: keep the label.
        s = s.replacingOccurrences(of: #"!?\[([^\]]*)\]\([^)]*\)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[*_`~|\\]"#, with: "", options: .regularExpression)
        s = s.replacingOccurrences(of: #"[/:\x00-\x1F]"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        s = String(s.prefix(length)).trimmingCharacters(in: .whitespaces)
        while s.hasPrefix(".") { s.removeFirst() }   // no hidden files
        s = s.trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? nil : s
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
