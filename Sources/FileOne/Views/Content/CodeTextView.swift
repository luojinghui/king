import SwiftUI
import AppKit
import FileOneCore

enum CodeTheme {
    static func color(for kind: TokenKind) -> NSColor {
        switch kind {
        case .keyword: return .systemPink
        case .string: return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.99, green: 0.42, blue: 0.36, alpha: 1) : NSColor(red: 0.77, green: 0.10, blue: 0.09, alpha: 1) }
        case .number, .literal: return .systemPurple
        case .comment: return .secondaryLabelColor
        case .tag: return .systemBlue
        case .attribute: return .systemOrange
        case .property: return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(red: 0.40, green: 0.75, blue: 1.0, alpha: 1) : NSColor(red: 0.06, green: 0.30, blue: 0.66, alpha: 1) }
        case .heading: return .labelColor
        case .emphasis: return .labelColor
        case .code: return .systemTeal
        case .punctuation: return .systemOrange
        }
    }
}

/// Text view that hands pinch gestures to FileOne's zoom instead of ignoring them.
final class SourceTextView: NSTextView {
    var lineStarts: [Int] = [0]

    func rebuildLineStarts() {
        // A line starts after every "\n", "\r\n" or lone "\r" (UTF-16 offsets, matching NSString).
        var starts = [0]
        var previousCR = false
        var offset = 0
        for unit in string.utf16 {
            offset += 1
            if unit == 10 {
                if previousCR { starts[starts.count - 1] = offset } else { starts.append(offset) }
                previousCR = false
            } else {
                if previousCR { previousCR = false }
                if unit == 13 { starts.append(offset); previousCR = true }
            }
        }
        lineStarts = starts
    }

    /// 1-based line for a character index.
    func line(forCharacter index: Int) -> Int {
        var lo = 0, hi = lineStarts.count - 1
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if lineStarts[mid] <= index { lo = mid } else { hi = mid - 1 }
        }
        return lo + 1
    }

    func characterIndex(forLine line: Int) -> Int {
        let i = min(max(line - 1, 0), lineStarts.count - 1)
        return lineStarts[i]
    }
}

final class LineNumberRuler: NSRulerView {
    weak var sourceView: SourceTextView?
    var numberFont = NSFont.monospacedDigitSystemFont(ofSize: 11, weight: .regular) {
        didSet { needsDisplay = true }
    }

    init(textView: SourceTextView, scrollView: NSScrollView) {
        sourceView = textView
        super.init(scrollView: scrollView, orientation: .verticalRuler)
        clientView = textView
        ruleThickness = 44
    }

    required init(coder: NSCoder) { fatalError() }

    override var isFlipped: Bool { true }

    override func drawHashMarksAndLabels(in rect: NSRect) {
        guard let tv = sourceView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
        NSColor.textBackgroundColor.setFill()
        bounds.fill()
        let visible = tv.visibleRect
        let glyphs = lm.glyphRange(forBoundingRect: visible, in: tc)
        let chars = lm.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let attrs: [NSAttributedString.Key: Any] = [.font: numberFont, .foregroundColor: NSColor.tertiaryLabelColor]
        let ns = tv.string as NSString
        let inset = tv.textContainerOrigin.y

        func draw(_ number: Int, lineRect: NSRect) {
            let label = "\(number)" as NSString
            let size = label.size(withAttributes: attrs)
            let p = convert(NSPoint(x: 0, y: lineRect.minY + inset), from: tv)
            let y = p.y + (lineRect.height - size.height) / 2
            label.draw(at: NSPoint(x: ruleThickness - size.width - 10, y: y), withAttributes: attrs)
        }

        var lineIndex = tv.line(forCharacter: chars.location) - 1
        while lineIndex < tv.lineStarts.count {
            let start = tv.lineStarts[lineIndex]
            if start > NSMaxRange(chars) { break }
            if start >= ns.length {
                // Trailing empty line.
                let extra = lm.extraLineFragmentRect
                if extra.height > 0 { draw(lineIndex + 1, lineRect: extra) }
                break
            }
            let glyph = lm.glyphIndexForCharacter(at: start)
            let frag = lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            draw(lineIndex + 1, lineRect: frag)
            lineIndex += 1
        }
        if ns.length == 0 { draw(1, lineRect: NSRect(x: 0, y: 0, width: 10, height: numberFont.pointSize * 1.4)) }
    }

    func updateThickness() {
        let digits = max(3, String(sourceView?.lineStarts.count ?? 1).count)
        let width = ("8" as NSString).size(withAttributes: [.font: numberFont]).width * CGFloat(digits) + 20
        if abs(ruleThickness - width) > 0.5 { ruleThickness = width }
    }
}

/// Source viewer and editor based on an AppKit text view: IME, selection and undo are native.
struct CodeTextView: NSViewRepresentable {
    let session: DocumentSession
    /// Content for read-only display. Ignored while editing (the text view owns the draft).
    let text: String
    let editable: Bool
    let language: CodeLanguage?
    let lineNumbers: Bool
    let wraps: Bool
    let zoom: Double
    let jumpLine: Int?
    /// SwiftUI validates Edit ▸ Undo against this manager, so the text view must use the same one.
    @Environment(\.undoManager) private var undoManager

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        scroll.hasVerticalScroller = true
        scroll.hasHorizontalScroller = !wraps
        scroll.autohidesScrollers = true
        scroll.drawsBackground = false
        scroll.borderType = .noBorder

        let tv = SourceTextView(usingTextLayoutManager: false)
        tv.isRichText = false
        tv.importsGraphics = false
        tv.allowsUndo = true
        // ⌘F goes to King's find bar (FindTarget below), not NSTextView's own.
        tv.usesFindBar = false
        tv.isAutomaticQuoteSubstitutionEnabled = false
        tv.isAutomaticDashSubstitutionEnabled = false
        tv.isAutomaticTextReplacementEnabled = false
        tv.isAutomaticSpellingCorrectionEnabled = false
        tv.isContinuousSpellCheckingEnabled = false
        tv.smartInsertDeleteEnabled = false
        tv.drawsBackground = false
        tv.textColor = .labelColor
        tv.insertionPointColor = .controlAccentColor
        tv.textContainerInset = NSSize(width: lineNumbers ? 8 : 28, height: 18)
        tv.isVerticallyResizable = true
        tv.isHorizontallyResizable = !wraps
        tv.autoresizingMask = wraps ? [.width] : []
        tv.minSize = NSSize(width: 0, height: 0)
        tv.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.widthTracksTextView = wraps
        tv.textContainer?.containerSize = NSSize(width: wraps ? 0 : CGFloat.greatestFiniteMagnitude,
                                                 height: CGFloat.greatestFiniteMagnitude)
        tv.textContainer?.lineFragmentPadding = 4
        context.coordinator.undoManager = undoManager
        tv.delegate = context.coordinator
        tv.setAccessibilityLabel(editable ? "Source editor" : "File contents")
        scroll.documentView = tv

        if lineNumbers {
            let ruler = LineNumberRuler(textView: tv, scrollView: scroll)
            scroll.verticalRulerView = ruler
            scroll.hasVerticalRuler = true
            scroll.rulersVisible = true
            context.coordinator.ruler = ruler
        }

        let initial = editable ? (session.draft ?? session.text) : text
        tv.string = initial
        tv.isEditable = editable
        tv.isSelectable = true
        context.coordinator.textView = tv
        context.coordinator.shownText = initial
        context.coordinator.applyStyle(zoom: zoom, full: true)
        if editable { session.editorTextView = tv }
        session.findTarget = context.coordinator

        scroll.contentView.postsBoundsChangedNotifications = true
        NotificationCenter.default.addObserver(context.coordinator, selector: #selector(Coordinator.boundsChanged),
                                               name: NSView.boundsDidChangeNotification, object: scroll.contentView)
        // Restore the previous position for this document.
        let y = editable ? session.editorScrollY : session.scrollY
        DispatchQueue.main.async {
            if let line = jumpLine { context.coordinator.jump(to: line) }
            else if y > 0 { tv.scroll(NSPoint(x: 0, y: y)) }
            if editable { tv.window?.makeFirstResponder(tv) }
        }
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        let c = context.coordinator
        c.parent = self
        c.undoManager = undoManager
        guard let tv = c.textView else { return }
        if !editable, text != c.shownText {
            let y = scroll.contentView.bounds.origin.y
            tv.string = text
            c.shownText = text
            c.invalidateFind()
            c.applyStyle(zoom: zoom, full: true)
            tv.scroll(NSPoint(x: 0, y: y))
        }
        if abs(c.appliedZoom - zoom) > 0.0001 { c.applyStyle(zoom: zoom, full: true) }
        if let line = jumpLine {
            DispatchQueue.main.async {
                c.jump(to: line)
                if session.editorJumpLine == line { session.editorJumpLine = nil }
            }
        }
    }

    static func dismantleNSView(_ scroll: NSScrollView, coordinator: Coordinator) {
        NotificationCenter.default.removeObserver(coordinator)
    }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate, FindTarget {
        var parent: CodeTextView
        weak var textView: SourceTextView?
        weak var ruler: LineNumberRuler?
        var shownText = ""
        var appliedZoom = 0.0
        weak var undoManager: UndoManager?
        private var highlightWork: DispatchWorkItem?

        init(_ parent: CodeTextView) { self.parent = parent }

        func baseFont(zoom: Double) -> NSFont {
            let size = 13 * zoom
            if parent.language == nil && !parent.lineNumbers {
                return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
            }
            return NSFont.monospacedSystemFont(ofSize: size, weight: .regular)
        }

        func applyStyle(zoom: Double, full: Bool) {
            guard let tv = textView, let storage = tv.textStorage else { return }
            appliedZoom = zoom
            let font = baseFont(zoom: zoom)
            let para = NSMutableParagraphStyle()
            para.lineHeightMultiple = 1.18
            tv.font = font
            tv.defaultParagraphStyle = para
            tv.typingAttributes = [.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: para]
            tv.rebuildLineStarts()
            if let ruler {
                ruler.numberFont = NSFont.monospacedDigitSystemFont(ofSize: max(9, 11 * zoom), weight: .regular)
                ruler.updateThickness()
            }
            guard !tv.hasMarkedText() else { return }
            let full = NSRange(location: 0, length: storage.length)
            let selection = tv.selectedRanges
            storage.beginEditing()
            storage.setAttributes([.font: font, .foregroundColor: NSColor.labelColor, .paragraphStyle: para], range: full)
            if let language = parent.language {
                let bold = NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: .bold)
                for token in SyntaxHighlighter.tokens(for: storage.string, language: language) {
                    storage.addAttribute(.foregroundColor, value: CodeTheme.color(for: token.kind), range: token.range)
                    if token.kind == .heading { storage.addAttribute(.font, value: bold, range: token.range) }
                }
            }
            storage.endEditing()
            tv.selectedRanges = selection
            ruler?.needsDisplay = true
        }

        func undoManager(for view: NSTextView) -> UndoManager? {
            undoManager ?? view.window?.undoManager
        }

        func textDidChange(_ notification: Notification) {
            guard let tv = textView else { return }
            invalidateFind()
            parent.session.draftDidChange(tv.string)
            tv.rebuildLineStarts()
            ruler?.updateThickness()
            ruler?.needsDisplay = true
            highlightWork?.cancel()
            let work = DispatchWorkItem { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, let tv = self.textView, !tv.hasMarkedText() else { return }
                    self.applyStyle(zoom: self.appliedZoom, full: true)
                }
            }
            highlightWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
        }

        @objc func boundsChanged(_ note: Notification) {
            guard let tv = textView, let clip = tv.enclosingScrollView?.contentView else { return }
            let y = Double(clip.bounds.origin.y)
            if parent.editable { parent.session.editorScrollY = y } else { parent.session.scrollY = y }
            ruler?.needsDisplay = true
            // Track the current Markdown section from the first visible line while editing.
            if parent.editable, parent.session.kind == .markdown, let lm = tv.layoutManager, let tc = tv.textContainer {
                let point = NSPoint(x: 0, y: clip.bounds.origin.y + 24 - tv.textContainerOrigin.y)
                let glyph = lm.glyphIndex(for: point, in: tc)
                let line = tv.line(forCharacter: lm.characterIndexForGlyph(at: glyph))
                let active = parent.session.outline.last { $0.line <= line }?.anchor ?? parent.session.outline.first?.anchor
                if parent.session.activeAnchor != active { parent.session.activeAnchor = active }
            }
        }

        // MARK: Find

        private var findQuery = ""
        private var findRanges: [NSRange] = []

        func invalidateFind() { findQuery = "" }

        func find(_ q: String, index: Int) async -> (count: Int, index: Int) {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return (0, 0) }
            if q != findQuery {
                findQuery = q
                findRanges = Self.ranges(of: q, in: tv.string as NSString)
            }
            removeHighlights()
            let n = findRanges.count
            guard n > 0 else { return (0, 0) }
            let i = ((index % n) + n) % n
            for (j, r) in findRanges.enumerated() {
                // The text color replaces syntax colors, which are unreadable on the highlight.
                lm.addTemporaryAttributes(j == i ? Self.currentMatch : Self.match, forCharacterRange: r)
            }
            // Current match a third of the way down the viewport.
            let range = findRanges[i]
            lm.ensureLayout(forCharacterRange: range)
            let rect = lm.boundingRect(forGlyphRange: lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil),
                                       in: tc)
            let visible = tv.enclosingScrollView?.contentView.bounds.height ?? tv.visibleRect.height
            tv.scroll(NSPoint(x: 0, y: max(0, rect.minY + tv.textContainerOrigin.y - visible / 3)))
            tv.showFindIndicator(for: range)
            return (n, i)
        }

        func clearFind() {
            removeHighlights()
            findQuery = ""
            findRanges = []
        }

        private func removeHighlights() {
            guard let tv = textView, let lm = tv.layoutManager else { return }
            let all = NSRange(location: 0, length: (tv.string as NSString).length)
            lm.removeTemporaryAttribute(.backgroundColor, forCharacterRange: all)
            lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: all)
        }

        // Same palette as the web surfaces (web/src/tokens/index.ts FIND).
        private static let match: [NSAttributedString.Key: Any] = [
            .backgroundColor: dynamic(light: 0xffe58a, dark: 0x6a4b12),
            .foregroundColor: dynamic(light: 0x1f1d1a, dark: 0xffe7b0),
        ]
        private static let currentMatch: [NSAttributedString.Key: Any] = [
            .backgroundColor: dynamic(light: 0xff9f1a, dark: 0xffb13d),
            .foregroundColor: dynamic(light: 0x1f1d1a, dark: 0x1f1d1a),
        ]

        private static func dynamic(light: Int, dark: Int) -> NSColor {
            NSColor(name: nil) { appearance in
                let hex = appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? dark : light
                return NSColor(srgbRed: CGFloat(hex >> 16 & 0xff) / 255, green: CGFloat(hex >> 8 & 0xff) / 255,
                               blue: CGFloat(hex & 0xff) / 255, alpha: 1)
            }
        }

        static func ranges(of q: String, in text: NSString) -> [NSRange] {
            guard !q.isEmpty else { return [] }
            var out: [NSRange] = []
            var search = NSRange(location: 0, length: text.length)
            while search.length > 0 {
                let r = text.range(of: q, options: [.caseInsensitive], range: search)
                if r.location == NSNotFound { break }
                out.append(r)
                let next = NSMaxRange(r)
                search = NSRange(location: next, length: text.length - next)
            }
            return out
        }

        func jump(to line: Int) {
            guard let tv = textView, let lm = tv.layoutManager, let tc = tv.textContainer else { return }
            let index = tv.characterIndex(forLine: line)
            lm.ensureLayout(for: tc)
            let glyph = lm.glyphIndexForCharacter(at: min(index, max((tv.string as NSString).length - 1, 0)))
            let rect = (tv.string as NSString).length == 0 ? .zero : lm.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
            tv.scroll(NSPoint(x: 0, y: max(0, rect.minY + tv.textContainerOrigin.y - 12)))
            tv.setSelectedRange(NSRange(location: index, length: 0))
        }
    }
}
