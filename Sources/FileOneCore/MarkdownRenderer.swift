import Foundation
import Markdown

/// One heading in the outline, produced by the same parse as the rendered HTML.
public struct OutlineItem: Identifiable, Equatable, Sendable {
    public var id: String { anchor }
    public var level: Int
    public var title: String
    /// Stable, de-duplicated anchor used as the HTML element id.
    public var anchor: String
    /// 1-based source line of the heading.
    public var line: Int
}

public struct RenderedMarkdown: Equatable, Sendable {
    public var html: String
    public var outline: [OutlineItem]
}

public enum MarkdownRenderer {
    public static func render(_ source: String) -> RenderedMarkdown {
        let document = Document(parsing: source, options: [])
        var visitor = HTMLVisitor()
        let body = visitor.visit(document)
        return RenderedMarkdown(html: body, outline: visitor.outline)
    }

    /// Outline only (cheap enough to run while editing).
    public static func outline(_ source: String) -> [OutlineItem] {
        render(source).outline
    }

    public static func slug(_ text: String) -> String {
        var out = ""
        var lastDash = false
        for ch in text.lowercased() {
            if ch.isLetter || ch.isNumber {
                out.append(ch)
                lastDash = false
            } else if ch == " " || ch == "-" || ch == "_" {
                if !lastDash && !out.isEmpty { out.append("-"); lastDash = true }
            }
        }
        while out.hasSuffix("-") { out.removeLast() }
        return out.isEmpty ? "section" : out
    }
}

func escapeHTML(_ s: String) -> String {
    var r = ""
    r.reserveCapacity(s.count)
    for c in s {
        switch c {
        case "&": r += "&amp;"
        case "<": r += "&lt;"
        case ">": r += "&gt;"
        case "\"": r += "&quot;"
        default: r.append(c)
        }
    }
    return r
}

private struct HTMLVisitor: MarkupVisitor {
    typealias Result = String

    var outline: [OutlineItem] = []
    private var usedAnchors: [String: Int] = [:]

    mutating func children(_ markup: Markup) -> String {
        var s = ""
        for child in markup.children { s += visit(child) }
        return s
    }

    mutating func defaultVisit(_ markup: Markup) -> String { children(markup) }

    mutating func visitDocument(_ document: Document) -> String { children(document) }

    mutating func visitHeading(_ heading: Heading) -> String {
        let title = heading.plainText
        let base = MarkdownRenderer.slug(title)
        let count = usedAnchors[base, default: 0]
        usedAnchors[base] = count + 1
        let anchor = count == 0 ? base : "\(base)-\(count)"
        let line = heading.range?.lowerBound.line ?? 1
        outline.append(OutlineItem(level: heading.level, title: title, anchor: anchor, line: line))
        let level = min(max(heading.level, 1), 6)
        return "<h\(level) id=\"\(escapeHTML(anchor))\" data-line=\"\(line)\">\(children(heading))</h\(level)>\n"
    }

    mutating func visitParagraph(_ paragraph: Paragraph) -> String {
        if paragraph.parent is ListItem, let list = paragraph.parent?.parent, isTight(list) {
            return children(paragraph) + "\n"
        }
        return "<p>\(children(paragraph))</p>\n"
    }

    private func isTight(_ list: Markup) -> Bool {
        // cmark does not expose tightness; treat lists without blank lines between items as tight.
        guard let range = list.range else { return true }
        let items = Array(list.children)
        guard items.count > 1 else { return true }
        let spanned = range.upperBound.line - range.lowerBound.line + 1
        let contentLines = items.reduce(0) { acc, item in
            guard let r = item.range else { return acc }
            return acc + (r.upperBound.line - r.lowerBound.line + 1)
        }
        return spanned <= contentLines
    }

    mutating func visitText(_ text: Text) -> String { escapeHTML(text.string) }
    mutating func visitEmphasis(_ emphasis: Emphasis) -> String { "<em>\(children(emphasis))</em>" }
    mutating func visitStrong(_ strong: Strong) -> String { "<strong>\(children(strong))</strong>" }
    mutating func visitStrikethrough(_ s: Strikethrough) -> String { "<del>\(children(s))</del>" }
    mutating func visitInlineCode(_ code: InlineCode) -> String { "<code>\(escapeHTML(code.code))</code>" }
    mutating func visitSoftBreak(_ softBreak: SoftBreak) -> String { "\n" }
    mutating func visitLineBreak(_ lineBreak: LineBreak) -> String { "<br>\n" }
    mutating func visitThematicBreak(_ thematicBreak: ThematicBreak) -> String { "<hr>\n" }
    mutating func visitHTMLBlock(_ html: HTMLBlock) -> String { html.rawHTML }
    mutating func visitInlineHTML(_ inlineHTML: InlineHTML) -> String { inlineHTML.rawHTML }

    mutating func visitCodeBlock(_ codeBlock: CodeBlock) -> String {
        let lang = codeBlock.language.map { " class=\"language-\(escapeHTML($0))\"" } ?? ""
        return "<pre><code\(lang)>\(escapeHTML(codeBlock.code))</code></pre>\n"
    }

    mutating func visitLink(_ link: Link) -> String {
        let href = escapeHTML(link.destination ?? "")
        let title = link.title.map { " title=\"\(escapeHTML($0))\"" } ?? ""
        return "<a href=\"\(href)\"\(title)>\(children(link))</a>"
    }

    mutating func visitImage(_ image: Image) -> String {
        let src = escapeHTML(image.source ?? "")
        let alt = escapeHTML(image.plainText)
        let title = image.title.map { " title=\"\(escapeHTML($0))\"" } ?? ""
        return "<img src=\"\(src)\" alt=\"\(alt)\"\(title)>"
    }

    mutating func visitBlockQuote(_ blockQuote: BlockQuote) -> String {
        "<blockquote>\n\(children(blockQuote))</blockquote>\n"
    }

    mutating func visitOrderedList(_ list: OrderedList) -> String {
        let start = list.startIndex == 1 ? "" : " start=\"\(list.startIndex)\""
        return "<ol\(start)>\n\(children(list))</ol>\n"
    }

    mutating func visitUnorderedList(_ list: UnorderedList) -> String {
        let isTask = list.listItems.contains { $0.checkbox != nil }
        return "<ul\(isTask ? " class=\"task-list\"" : "")>\n\(children(list))</ul>\n"
    }

    mutating func visitListItem(_ item: ListItem) -> String {
        var box = ""
        if let checkbox = item.checkbox {
            box = "<input type=\"checkbox\" disabled\(checkbox == .checked ? " checked" : "")> "
        }
        return "<li>\(box)\(children(item))</li>\n"
    }

    mutating func visitTable(_ table: Table) -> String {
        let aligns = table.columnAlignments
        func style(_ i: Int) -> String {
            guard i < aligns.count, let a = aligns[i] else { return "" }
            switch a {
            case .left: return " style=\"text-align:left\""
            case .center: return " style=\"text-align:center\""
            case .right: return " style=\"text-align:right\""
            }
        }
        var s = "<table>\n<thead>\n<tr>"
        for (i, cell) in table.head.cells.enumerated() { s += "<th\(style(i))>\(children(cell))</th>" }
        s += "</tr>\n</thead>\n<tbody>\n"
        for row in table.body.rows {
            s += "<tr>"
            for (i, cell) in row.cells.enumerated() { s += "<td\(style(i))>\(children(cell))</td>" }
            s += "</tr>\n"
        }
        return s + "</tbody>\n</table>\n"
    }
}
