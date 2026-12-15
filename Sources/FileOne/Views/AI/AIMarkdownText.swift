import SwiftUI

/// Markdown reply rendered block by block: headings, paragraphs, bullet / ordered / task lists, quotes,
/// tables, rules and fenced code. Inline syntax (bold, italic, `code`, links, strikethrough) goes through
/// `AttributedString(markdown:)`. Tolerant of half-streamed input (an unclosed fence renders as code,
/// a table without its separator row yet renders as text). Parsed once per text change.
struct AIMarkdownText: View, Equatable {
    let text: String
    let selectable: Bool
    private let blocks: [Block]

    init(text: String, selectable: Bool) {
        self.text = text
        self.selectable = selectable
        blocks = Self.parse(text)
    }

    static func == (a: AIMarkdownText, b: AIMarkdownText) -> Bool { a.text == b.text && a.selectable == b.selectable }

    // MARK: Model

    enum Block {
        case heading(level: Int, text: AttributedString)
        case paragraph(AttributedString)
        case list([ListItem])
        case quote([Block])
        case code(lang: String, text: String)
        case table(header: [AttributedString], rows: [[AttributedString]])
        case rule
    }

    struct ListItem {
        var indent: Int
        /// "•", "1." or nil for a task item (then `checked` is set).
        var marker: String?
        var checked: Bool?
        var text: AttributedString
    }

    // MARK: View

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                blockView(b)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static let bodySize: CGFloat = 13.5

    @ViewBuilder private func blockView(_ b: Block) -> some View {
        switch b {
        case .heading(let level, let t):
            selectableText(Text(t).font(.ui(size: Self.headingSize(level), weight: .semibold)))
                .padding(.top, level <= 2 ? 4 : 2)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .paragraph(let t):
            selectableText(Text(t).font(.ui(size: Self.bodySize)).lineSpacing(3))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .list(let items):
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(items.enumerated()), id: \.offset) { _, it in
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        if let checked = it.checked {
                            Image(systemName: checked ? "checkmark.square.fill" : "square")
                                .font(.system(size: 12)).foregroundStyle(checked ? Color.accentColor : .secondary)
                        } else {
                            Text(it.marker ?? "•").font(.ui(size: Self.bodySize)).foregroundStyle(.secondary)
                                .frame(minWidth: 12, alignment: .trailing)
                        }
                        selectableText(Text(it.text).font(.ui(size: Self.bodySize)).lineSpacing(3))
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.leading, CGFloat(it.indent) * 16)
                }
            }
        case .quote(let inner):
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(Color.primary.opacity(0.18)).frame(width: 3)
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(inner.enumerated()), id: \.offset) { _, q in AnyView(blockView(q)) }
                }
                .foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .code(let lang, let code):
            VStack(alignment: .leading, spacing: 0) {
                if !lang.isEmpty {
                    Text(lang).font(.system(size: 10.5, design: .monospaced)).foregroundStyle(.tertiary)
                        .padding(.horizontal, 10).padding(.top, 7)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    selectableText(Text(code).font(.system(size: 12, design: .monospaced)).lineSpacing(2))
                        .padding(10)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.primary.opacity(0.07)))
        case .table(let header, let rows):
            ScrollView(.horizontal, showsIndicators: false) {
                Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                    GridRow {
                        ForEach(Array(header.enumerated()), id: \.offset) { _, c in
                            cell(c, bold: true)
                        }
                    }
                    .background(Color.primary.opacity(0.05))
                    ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                        Divider().gridCellUnsizedAxes(.horizontal)
                        GridRow {
                            ForEach(0..<header.count, id: \.self) { i in
                                cell(i < r.count ? r[i] : AttributedString(), bold: false)
                            }
                        }
                    }
                }
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            }
        case .rule:
            Rectangle().fill(Color.primary.opacity(0.12)).frame(height: 1).padding(.vertical, 2)
        }
    }

    private func cell(_ t: AttributedString, bold: Bool) -> some View {
        selectableText(Text(t).font(.ui(size: 12.5, weight: bold ? .semibold : nil)))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: 360, alignment: .leading)
    }

    private static func headingSize(_ level: Int) -> CGFloat {
        switch level {
        case 1: 17
        case 2: 15.5
        case 3: 14.5
        default: 13.5
        }
    }

    @ViewBuilder private func selectableText(_ t: some View) -> some View {
        if selectable { t.textSelection(.enabled) } else { t }
    }

    // MARK: Parsing

    static func parse(_ s: String) -> [Block] {
        parseLines(s.split(separator: "\n", omittingEmptySubsequences: false).map(String.init))
    }

    private static func parseLines(_ lines: [String]) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var items: [ListItem] = []
        var i = 0

        func flushPara() {
            if !para.isEmpty { out.append(.paragraph(inline(para.joined(separator: "\n")))) }
            para = []
        }
        func flushList() {
            if !items.isEmpty { out.append(.list(items)) }
            items = []
        }
        func flush() { flushPara(); flushList() }

        while i < lines.count {
            let line = lines[i]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // Fenced code (unterminated fence runs to the end — still streaming).
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                flush()
                let fence = String(trimmed.prefix(3))
                let lang = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                i += 1
                while i < lines.count, !lines[i].trimmingCharacters(in: .whitespaces).hasPrefix(fence) {
                    code.append(lines[i]); i += 1
                }
                i += 1
                out.append(.code(lang: lang, text: code.joined(separator: "\n")))
                continue
            }

            if trimmed.isEmpty {
                flushPara()
                // A blank line inside a list doesn't end it if the next line continues it.
                if !items.isEmpty, i + 1 < lines.count, listMatch(lines[i + 1]) != nil { i += 1; continue }
                flushList(); i += 1; continue
            }

            if let h = headingMatch(trimmed) {
                flush(); out.append(.heading(level: h.level, text: inline(h.text))); i += 1; continue
            }

            if isRule(trimmed) {
                flush(); out.append(.rule); i += 1; continue
            }

            if trimmed.hasPrefix(">") {
                flush()
                var q: [String] = []
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix(">") else { break }
                    var rest = t.dropFirst()
                    if rest.hasPrefix(" ") { rest = rest.dropFirst() }
                    q.append(String(rest)); i += 1
                }
                out.append(.quote(parseLines(q)))
                continue
            }

            if trimmed.hasPrefix("|"), i + 1 < lines.count, isTableSeparator(lines[i + 1]) {
                flush()
                let header = tableCells(trimmed)
                var rows: [[AttributedString]] = []
                i += 2
                while i < lines.count {
                    let t = lines[i].trimmingCharacters(in: .whitespaces)
                    guard t.hasPrefix("|") else { break }
                    rows.append(tableCells(t).map(inline)); i += 1
                }
                out.append(.table(header: header.map(inline), rows: rows))
                continue
            }

            if let m = listMatch(line) {
                flushPara()
                items.append(ListItem(indent: m.indent, marker: m.marker, checked: m.checked, text: inline(m.text)))
                i += 1; continue
            }

            // Lazy continuation of the previous list item.
            if !items.isEmpty, line.first == " " || line.first == "\t" {
                var last = items.removeLast()
                last.text.append(AttributedString("\n"))
                last.text.append(inline(trimmed))
                items.append(last)
                i += 1; continue
            }

            flushList()
            para.append(line)
            i += 1
        }
        flush()
        return out
    }

    private static func headingMatch(_ t: String) -> (level: Int, text: String)? {
        let hashes = t.prefix(while: { $0 == "#" }).count
        guard (1...6).contains(hashes) else { return nil }
        let rest = t.dropFirst(hashes)
        guard rest.isEmpty || rest.first == " " else { return nil }
        var text = rest.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix("#") { text.removeLast() }
        return (hashes, text.trimmingCharacters(in: .whitespaces))
    }

    private static func isRule(_ t: String) -> Bool {
        let chars = t.filter { $0 != " " }
        guard chars.count >= 3, let c = chars.first, "-*_".contains(c) else { return false }
        return chars.allSatisfy { $0 == c }
    }

    private static func listMatch(_ line: String) -> (indent: Int, marker: String?, checked: Bool?, text: String)? {
        let lead = line.prefix(while: { $0 == " " || $0 == "\t" })
        let width = lead.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
        let body = line.dropFirst(lead.count)
        var marker: String
        var rest: Substring
        if let f = body.first, "-*+".contains(f), body.dropFirst().first == " " {
            marker = "•"; rest = body.dropFirst(2)
        } else {
            let digits = body.prefix(while: \.isNumber)
            guard !digits.isEmpty, digits.count <= 9 else { return nil }
            let after = body.dropFirst(digits.count)
            guard let p = after.first, p == "." || p == ")", after.dropFirst().first == " " else { return nil }
            marker = digits + "."; rest = after.dropFirst(2)
        }
        var checked: Bool?
        if marker == "•", rest.count >= 3, rest.hasPrefix("[") {
            let box = rest.prefix(3)
            if box == "[ ]" { checked = false } else if box == "[x]" || box == "[X]" { checked = true }
            if checked != nil { rest = rest.dropFirst(3).drop(while: { $0 == " " }) }
        }
        return (min(width / 2, 4), checked == nil ? marker : nil, checked, String(rest))
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.contains("-"), t.contains("|") || t.hasPrefix("-") || t.hasPrefix(":") else { return false }
        return t.allSatisfy { "|-: ".contains($0) }
    }

    private static func tableCells(_ line: String) -> [String] {
        var t = Substring(line.trimmingCharacters(in: .whitespaces))
        if t.hasPrefix("|") { t = t.dropFirst() }
        if t.hasSuffix("|") { t = t.dropLast() }
        return t.split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
    }

    /// Inline Markdown, with `code` spans given a monospaced font and a faint background.
    static func inline(_ s: String) -> AttributedString {
        let opts = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                           failurePolicy: .returnPartiallyParsedIfPossible)
        guard var a = try? AttributedString(markdown: s, options: opts) else { return AttributedString(s) }
        for run in a.runs where run.inlinePresentationIntent?.contains(.code) == true {
            a[run.range].font = .system(size: 12.5, design: .monospaced)
            a[run.range].backgroundColor = Color.primary.opacity(0.08)
        }
        return a
    }
}
