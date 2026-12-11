import Foundation

/// Token categories produced by the lightweight highlighter.
public enum TokenKind: Sendable {
    case keyword, string, number, comment, literal, tag, attribute, property, heading, emphasis, code, punctuation
}

public struct Token: Equatable, Sendable {
    public var kind: TokenKind
    public var range: NSRange
}

/// Regex based highlighter. Good enough for reading and editing; not a full parser.
public enum SyntaxHighlighter {
    /// Files larger than this are shown without highlighting to stay responsive.
    public static let maxLength = 400_000

    public static func tokens(for text: String, language: CodeLanguage) -> [Token] {
        let ns = text as NSString
        guard ns.length <= maxLength else { return [] }
        var tokens: [Token] = []
        var covered = IndexSet()

        func apply(_ pattern: NSRegularExpression, _ kind: TokenKind, group: Int = 0, exclusive: Bool = true) {
            pattern.enumerateMatches(in: text, range: NSRange(location: 0, length: ns.length)) { match, _, _ in
                guard let match else { return }
                let r = match.range(at: group)
                guard r.location != NSNotFound, r.length > 0 else { return }
                let span = r.location..<(r.location + r.length)
                if exclusive {
                    if covered.intersects(integersIn: span) { return }
                    covered.insert(integersIn: span)
                }
                tokens.append(Token(kind: kind, range: r))
            }
        }

        for rule in rules(for: language) {
            apply(rule.regex, rule.kind, group: rule.group, exclusive: rule.exclusive)
        }
        return tokens
    }

    struct Rule {
        let regex: NSRegularExpression
        let kind: TokenKind
        var group: Int = 0
        var exclusive: Bool = true
    }

    private static func re(_ p: String, _ opts: NSRegularExpression.Options = []) -> NSRegularExpression {
        // Patterns are compile-time constants.
        try! NSRegularExpression(pattern: p, options: opts)
    }

    private static let cache = RuleCache()

    final class RuleCache: @unchecked Sendable {
        private var storage: [CodeLanguage: [Rule]] = [:]
        private let lock = NSLock()
        func get(_ l: CodeLanguage, make: () -> [Rule]) -> [Rule] {
            lock.lock(); defer { lock.unlock() }
            if let r = storage[l] { return r }
            let r = make()
            storage[l] = r
            return r
        }
    }

    static func rules(for language: CodeLanguage) -> [Rule] {
        cache.get(language) { makeRules(language) }
    }

    private static func keywordRule(_ words: [String]) -> Rule {
        Rule(regex: re("\\b(" + words.joined(separator: "|") + ")\\b"), kind: .keyword)
    }

    private static let number = Rule(regex: re("\\b-?(0x[0-9a-fA-F]+|\\d+(\\.\\d+)?([eE][+-]?\\d+)?)\\b"), kind: .number)
    private static let dqString = Rule(regex: re("\"(?:[^\"\\\\\\n]|\\\\.)*\""), kind: .string)
    private static let sqString = Rule(regex: re("'(?:[^'\\\\\\n]|\\\\.)*'"), kind: .string)
    private static let btString = Rule(regex: re("`(?:[^`\\\\]|\\\\.)*`"), kind: .string)
    private static let slashComment = Rule(regex: re("//[^\\n]*"), kind: .comment)
    private static let blockComment = Rule(regex: re("/\\*[\\s\\S]*?\\*/"), kind: .comment)
    private static let hashComment = Rule(regex: re("(?m)(^|\\s)#[^\\n]*"), kind: .comment)

    private static func makeRules(_ language: CodeLanguage) -> [Rule] {
        switch language {
        case .json:
            return [
                Rule(regex: re("(\"(?:[^\"\\\\\\n]|\\\\.)*\")\\s*:"), kind: .property, group: 1),
                dqString,
                Rule(regex: re("\\b(true|false|null)\\b"), kind: .literal),
                Rule(regex: re("-?\\b\\d+(\\.\\d+)?([eE][+-]?\\d+)?\\b"), kind: .number),
            ]
        case .javascript, .typescript:
            return [
                blockComment, slashComment, dqString, sqString, btString,
                keywordRule(["const", "let", "var", "function", "return", "if", "else", "for", "while", "do",
                             "switch", "case", "break", "continue", "new", "class", "extends", "import", "export",
                             "from", "default", "async", "await", "try", "catch", "finally", "throw", "typeof",
                             "instanceof", "in", "of", "this", "super", "yield", "delete", "void", "static", "get",
                             "set", "interface", "type", "enum", "implements", "public", "private", "protected",
                             "readonly", "as", "declare", "namespace"]),
                Rule(regex: re("\\b(true|false|null|undefined|NaN|Infinity)\\b"), kind: .literal),
                number,
            ]
        case .css:
            return [
                blockComment, dqString, sqString,
                Rule(regex: re("(?m)([a-zA-Z-]+)\\s*:(?![^{]*\\{)"), kind: .property, group: 1),
                Rule(regex: re("(?m)^[^{}\\n]+(?=\\{)"), kind: .tag),
                Rule(regex: re("#[0-9a-fA-F]{3,8}\\b"), kind: .number),
                Rule(regex: re("-?\\b\\d+(\\.\\d+)?(px|em|rem|%|vh|vw|s|ms|pt|deg)?\\b"), kind: .number),
                Rule(regex: re("@[a-zA-Z-]+"), kind: .keyword),
            ]
        case .html, .xml:
            return [
                Rule(regex: re("<!--[\\s\\S]*?-->"), kind: .comment),
                Rule(regex: re("<!DOCTYPE[^>]*>", .caseInsensitive), kind: .keyword),
                Rule(regex: re("\"[^\"]*\"|'[^']*'"), kind: .string, exclusive: true),
                Rule(regex: re("</?([a-zA-Z][\\w:-]*)"), kind: .tag, group: 0),
                Rule(regex: re("\\s([a-zA-Z_:][\\w:.-]*)(?==)"), kind: .attribute, group: 1),
                Rule(regex: re("/?>"), kind: .tag),
            ]
        case .markdown:
            return [
                Rule(regex: re("(?m)^```[\\s\\S]*?^```"), kind: .code),
                Rule(regex: re("(?m)^#{1,6}\\s.*$"), kind: .heading),
                Rule(regex: re("`[^`\\n]+`"), kind: .code),
                Rule(regex: re("\\*\\*[^*\\n]+\\*\\*|__[^_\\n]+__"), kind: .keyword),
                Rule(regex: re("(?<![*\\w])\\*[^*\\n]+\\*(?!\\*)|(?<![_\\w])_[^_\\n]+_(?!_)"), kind: .emphasis),
                Rule(regex: re("!?\\[[^\\]\\n]*\\]\\([^)\\n]*\\)"), kind: .attribute),
                Rule(regex: re("(?m)^\\s*([-*+]|\\d+\\.)\\s"), kind: .punctuation),
                Rule(regex: re("(?m)^>.*$"), kind: .comment),
            ]
        case .swift:
            return [
                blockComment, slashComment, dqString,
                keywordRule(["import", "func", "var", "let", "if", "else", "guard", "return", "struct", "class",
                             "enum", "protocol", "extension", "for", "in", "while", "switch", "case", "default",
                             "break", "continue", "self", "Self", "init", "deinit", "static", "private", "public",
                             "internal", "fileprivate", "open", "final", "override", "mutating", "throws", "throw",
                             "try", "catch", "do", "async", "await", "some", "any", "where", "typealias", "inout",
                             "defer", "actor", "lazy", "weak", "unowned"]),
                Rule(regex: re("\\b(true|false|nil)\\b"), kind: .literal),
                Rule(regex: re("@\\w+"), kind: .attribute),
                number,
            ]
        case .python:
            return [
                Rule(regex: re("(\"\"\"[\\s\\S]*?\"\"\"|'''[\\s\\S]*?''')"), kind: .string),
                hashComment, dqString, sqString,
                keywordRule(["def", "class", "return", "if", "elif", "else", "for", "while", "in", "not", "and",
                             "or", "import", "from", "as", "with", "try", "except", "finally", "raise", "pass",
                             "break", "continue", "lambda", "yield", "global", "nonlocal", "assert", "del", "is",
                             "async", "await"]),
                Rule(regex: re("\\b(True|False|None|self)\\b"), kind: .literal),
                Rule(regex: re("@\\w+"), kind: .attribute),
                number,
            ]
        case .shell:
            return [
                hashComment, dqString, sqString,
                keywordRule(["if", "then", "else", "elif", "fi", "for", "in", "do", "done", "while", "case",
                             "esac", "function", "return", "export", "local", "echo", "exit", "source"]),
                Rule(regex: re("\\$\\{?[A-Za-z_][A-Za-z0-9_]*\\}?"), kind: .attribute),
                number,
            ]
        case .yaml:
            return [
                hashComment, dqString, sqString,
                Rule(regex: re("(?m)^\\s*([\\w.-]+)\\s*[:=]"), kind: .property, group: 1),
                Rule(regex: re("(?m)^\\s*\\[[^\\]]+\\]"), kind: .tag),
                Rule(regex: re("\\b(true|false|null|yes|no|on|off)\\b"), kind: .literal),
                number,
            ]
        case .generic:
            return [
                blockComment, slashComment, dqString, sqString,
                keywordRule(["if", "else", "for", "while", "return", "class", "struct", "func", "function",
                             "def", "var", "let", "const", "import", "package", "public", "private", "static",
                             "void", "int", "new", "switch", "case", "break", "continue", "try", "catch", "fn",
                             "impl", "use", "mod", "match", "type", "interface", "select", "from", "where"]),
                Rule(regex: re("\\b(true|false|null|nil|None|NULL)\\b"), kind: .literal),
                number,
            ]
        }
    }
}
