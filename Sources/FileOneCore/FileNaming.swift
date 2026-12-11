import Foundation

public enum FileNamingError: Error, LocalizedError, Equatable {
    case empty
    case invalidCharacters
    case reserved
    case tooLong
    case exists(String)

    public var errorDescription: String? {
        switch self {
        case .empty: return "Enter a file name."
        case .invalidCharacters: return "File names can't contain “/” or “:”."
        case .reserved: return "“.” and “..” can't be used as file names."
        case .tooLong: return "The file name is too long."
        case .exists(let name): return "“\(name)” already exists in this folder. Choose a different name."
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
