import Foundation

public struct JSONIssue: Error, Equatable, LocalizedError, Sendable {
    public var message: String
    public var line: Int
    public var column: Int

    public var errorDescription: String? { "Line \(line), column \(column): \(message)" }
}

/// Order-preserving JSON validator and pretty printer.
public enum JSONFormatter {
    /// Pretty prints `source` with `indent` spaces. Key order and number spelling are kept as written.
    /// `relaxed` also accepts JavaScript object-literal syntax — unquoted keys, single-quoted strings,
    /// trailing commas, comments, `+`/hex-free JS numbers like `.5` — and always outputs strict JSON.
    public static func format(_ source: String, indent: Int = 2, relaxed: Bool = false) -> Result<String, JSONIssue> {
        var parser = Parser(source: Array(source.unicodeScalars), indentUnit: String(repeating: " ", count: indent))
        parser.relaxed = relaxed
        do {
            parser.skipWhitespace()
            try parser.value(depth: 0)
            parser.skipWhitespace()
            if parser.pos < parser.chars.count { throw parser.issue("Unexpected content after the top-level value") }
            return .success(parser.out)
        } catch let issue as JSONIssue {
            return .failure(issue)
        } catch {
            return .failure(JSONIssue(message: "\(error)", line: 1, column: 1))
        }
    }

    public static func validate(_ source: String, relaxed: Bool = false) -> JSONIssue? {
        if case .failure(let issue) = format(source, relaxed: relaxed) { return issue }
        return nil
    }

    private struct Parser {
        let chars: [Unicode.Scalar]
        let indentUnit: String
        var relaxed = false
        var pos = 0
        var out = ""

        init(source: [Unicode.Scalar], indentUnit: String) {
            self.chars = source
            self.indentUnit = indentUnit
        }

        func issue(_ message: String) -> JSONIssue {
            var line = 1, col = 1
            for i in 0..<min(pos, chars.count) {
                if chars[i] == "\n" { line += 1; col = 1 } else { col += 1 }
            }
            return JSONIssue(message: message, line: line, column: col)
        }

        var current: Unicode.Scalar? { pos < chars.count ? chars[pos] : nil }

        mutating func skipWhitespace() {
            while let c = current {
                if c == " " || c == "\n" || c == "\r" || c == "\t" { pos += 1; continue }
                guard relaxed, c == "/", pos + 1 < chars.count else { return }
                if chars[pos + 1] == "/" {
                    while let d = current, d != "\n" { pos += 1 }
                } else if chars[pos + 1] == "*" {
                    pos += 2
                    while pos < chars.count, !(chars[pos] == "*" && pos + 1 < chars.count && chars[pos + 1] == "/") { pos += 1 }
                    pos = min(pos + 2, chars.count)
                } else {
                    return
                }
            }
        }

        static func isIdentifierStart(_ c: Unicode.Scalar) -> Bool {
            c == "_" || c == "$" || c.properties.isAlphabetic
        }

        static func isIdentifierPart(_ c: Unicode.Scalar) -> Bool {
            isIdentifierStart(c) || ("0"..."9").contains(c) || c.properties.generalCategory == .nonspacingMark
        }

        /// Relaxed mode: an unquoted key, written out as a JSON string.
        mutating func identifierKey() throws {
            var s = "\""
            while let c = current, Self.isIdentifierPart(c) { s.unicodeScalars.append(c); pos += 1 }
            out += s + "\""
        }

        func indent(_ depth: Int) -> String { String(repeating: indentUnit, count: depth) }

        mutating func value(depth: Int) throws {
            guard let c = current else { throw issue("Unexpected end of input") }
            switch c {
            case "{": try object(depth: depth)
            case "[": try array(depth: depth)
            case "\"": try string()
            case "'" where relaxed: try string(quote: "'")
            case "t": try literal("true")
            case "f": try literal("false")
            case "n": try literal("null")
            case "-", "0"..."9": try number()
            case "+" where relaxed, "." where relaxed: try number()
            default: throw issue("Unexpected character '\(c)'")
            }
        }

        mutating func object(depth: Int) throws {
            pos += 1
            skipWhitespace()
            if current == "}" { pos += 1; out += "{}"; return }
            out += "{\n"
            while true {
                skipWhitespace()
                if relaxed, current == "}" { pos += 1; trimTrailingComma(); out += "\n" + indent(depth) + "}"; return }
                out += indent(depth + 1)
                if current == "\"" {
                    try string()
                } else if relaxed, current == "'" {
                    try string(quote: "'")
                } else if relaxed, let c = current, Self.isIdentifierStart(c) || ("0"..."9").contains(c) {
                    try identifierKey()
                } else {
                    throw issue("Expected a string key")
                }
                skipWhitespace()
                guard current == ":" else { throw issue("Expected ':' after key") }
                pos += 1
                out += ": "
                skipWhitespace()
                try value(depth: depth + 1)
                skipWhitespace()
                if current == "," { pos += 1; out += ",\n"; continue }
                if current == "}" { pos += 1; out += "\n" + indent(depth) + "}"; return }
                throw issue("Expected ',' or '}' in object")
            }
        }

        mutating func array(depth: Int) throws {
            pos += 1
            skipWhitespace()
            if current == "]" { pos += 1; out += "[]"; return }
            out += "[\n"
            while true {
                skipWhitespace()
                if relaxed, current == "]" { pos += 1; trimTrailingComma(); out += "\n" + indent(depth) + "]"; return }
                out += indent(depth + 1)
                try value(depth: depth + 1)
                skipWhitespace()
                if current == "," { pos += 1; out += ",\n"; continue }
                if current == "]" { pos += 1; out += "\n" + indent(depth) + "]"; return }
                throw issue("Expected ',' or ']' in array")
            }
        }

        /// Relaxed trailing comma: drops the ",\n" written before the closing bracket.
        mutating func trimTrailingComma() {
            if out.hasSuffix(",\n") { out.removeLast(2) }
        }

        /// A string literal; relaxed single-quoted strings are rewritten with double quotes.
        mutating func string(quote: Unicode.Scalar = "\"") throws {
            var s = "\""
            pos += 1
            while let c = current {
                if c == quote { pos += 1; s += "\""; out += s; return }
                if quote == "'", c == "\"" { s += "\\\""; pos += 1; continue }
                if c == "\\" {
                    pos += 1
                    guard let e = current else { break }
                    if quote == "'", e == "'" { s += "'"; pos += 1; continue }
                    s.unicodeScalars.append(c)
                    switch e {
                    case "\"", "\\", "/", "b", "f", "n", "r", "t": break
                    case "u":
                        for k in 1...4 {
                            guard pos + k < chars.count, chars[pos + k].properties.isASCIIHexDigit else {
                                throw issue("Invalid unicode escape")
                            }
                        }
                    default: throw issue("Invalid escape sequence")
                    }
                    s.unicodeScalars.append(e)
                    pos += 1
                    continue
                }
                if c.value < 0x20 { throw issue("Control character in string") }
                s.unicodeScalars.append(c)
                pos += 1
            }
            throw issue("Unterminated string")
        }

        mutating func literal(_ word: String) throws {
            for w in word.unicodeScalars {
                guard current == w else { throw issue("Invalid literal, expected \(word)") }
                pos += 1
            }
            out += word
        }

        mutating func number() throws {
            var start = pos
            if current == "-" { pos += 1 }
            if relaxed, current == "+" { pos += 1; start = pos }
            var s = ""
            if relaxed, current == "." {
                // `.5` → `0.5`
                if chars[start] == "-" { s += "-" }
                s += "0"
                start = pos
            } else {
                guard let first = current, ("0"..."9").contains(first) else { throw issue("Invalid number") }
                if first == "0" { pos += 1 } else { while let c = current, ("0"..."9").contains(c) { pos += 1 } }
            }
            if current == "." {
                pos += 1
                if relaxed, !(current.map { ("0"..."9").contains($0) } ?? false) {
                    // `5.` → `5`
                    s.unicodeScalars.append(contentsOf: chars[start..<(pos - 1)])
                    out += s
                    return
                }
                guard let c = current, ("0"..."9").contains(c) else { throw issue("Invalid number") }
                while let c = current, ("0"..."9").contains(c) { pos += 1 }
            }
            if current == "e" || current == "E" {
                pos += 1
                if current == "+" || current == "-" { pos += 1 }
                guard let c = current, ("0"..."9").contains(c) else { throw issue("Invalid number exponent") }
                while let c = current, ("0"..."9").contains(c) { pos += 1 }
            }
            s.unicodeScalars.append(contentsOf: chars[start..<pos])
            out += s
        }
    }
}
