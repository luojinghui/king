import SwiftUI
import KingServices
import FileOneCore

/// Thumbnail area of a card, by type (spec 02 §3.2). Shows a type placeholder until the summary
/// arrives or when it fails.
struct CardThumbnail: View {
    let item: KingItem
    let summary: CardSummary?
    var wide = false
    var hovering = false
    var selected = false
    var dropTargeted = false

    var body: some View {
        let c = item.accent.color
        Group {
            switch item.type {
            case .folder: FolderVisual(item: item, summary: summary, hovering: hovering, selected: selected, dropTargeted: dropTargeted)
            case .md: MarkdownThumb(item: item, summary: summary, wide: wide)
            case .png: ImageThumb(url: summary?.thumbnailURL ?? item.url) { placeholder(c) }
            case .json, .js, .css: CodeThumb(code: summary?.codeSnippet, type: item.type, paper: false)
            case .txt: CodeThumb(code: summary?.codeSnippet, type: .txt, paper: true)
            case .html: HTMLThumb(summary: summary, accent: c)
            case .pdf: PDFThumb(summary: summary)
            case .canvas, .flow: BoardThumb(type: item.type, summary: summary, accent: c)
            case .other: placeholder(c)
            }
        }
        .clipped()
    }

    private func placeholder(_ c: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: item.type.symbolName).font(.system(size: 30, weight: .light))
            let ext = item.url.pathExtension.uppercased()
            if !ext.isEmpty { Text(ext).font(.system(size: 11, weight: .semibold, design: .monospaced)) }
        }
        .foregroundStyle(c.mix(with: .primary, by: 0.25).opacity(0.75))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(c.opacity(0.06).blendMode(.normal))
        .background(LibraryStyle.paper)
    }
}

/// Async image filling its frame (cover).
struct ImageThumb<Placeholder: View>: View {
    let url: URL
    @ViewBuilder var placeholder: Placeholder
    @State private var image: NSImage?

    var body: some View {
        GeometryReader { geo in
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipped()
            } else {
                placeholder.frame(width: geo.size.width, height: geo.size.height)
            }
        }
        .task(id: url) {
            image = CardImageCache.shared.image(url)
            if image == nil { image = await CardImageCache.shared.load(url) }
        }
    }
}

private func fadeMask(_ start: CGFloat) -> LinearGradient {
    LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: start),
                           .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom)
}

// MARK: Markdown

struct MarkdownThumb: View {
    let item: KingItem
    let summary: CardSummary?
    var wide = false
    var compact = false

    var body: some View {
        let c = item.accent.color
        let layout = wide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        GeometryReader { geo in
            layout {
                if let cover = coverURL {
                    ImageThumb(url: cover) { c.opacity(0.2) }
                        .frame(width: wide ? geo.size.width * 0.46 : nil,
                               height: wide ? nil : geo.size.height * (AppSettings.shared.cardStyle == .magazine ? 0.6 : 0.44))
                }
                paper(c)
            }
        }
        .background(c.opacity(0.05))
        .background(LibraryStyle.paper)
    }

    private func paper(_ c: Color) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            if let emoji = item.meta.emoji, !emoji.isEmpty {
                Text(emoji).font(.system(size: 22)).padding(.bottom, 8)
            } else {
                Capsule().fill(c).frame(width: 22, height: 3).padding(.bottom, 12)
            }
            Text(summary?.title ?? (item.name as NSString).deletingPathExtension)
                .font(.system(size: wide ? 24 : 19, weight: .semibold))
                .lineSpacing(2)
                .lineLimit(3)
                .foregroundStyle(.primary)
            if let ex = summary?.excerpt {
                Text(ex)
                    .font(.system(size: wide ? 12.5 : 11.5))
                    .lineSpacing(4)
                    .foregroundStyle(.secondary)
                    .padding(.top, 8)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, wide ? 22 : 16)
        .padding(.top, wide ? 22 : 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .mask(fadeMask(0.7))
    }

    /// User cover, else the first local image of the document.
    private var coverURL: URL? {
        switch item.meta.cover {
        case .file(let id)?: return KingLibraryLookup.url(for: id)
        case .art?: return nil
        case .firstImage?, nil:
            guard let ref = summary?.firstImage, !ref.hasPrefix("http"), !ref.hasPrefix("data:") else { return nil }
            let path = ref.removingPercentEncoding ?? ref
            let url = path.hasPrefix("/") ? URL(fileURLWithPath: path)
                : item.url.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
            return FileManager.default.fileExists(atPath: url.path) ? url : nil
        }
    }
}

/// Resolves metadata file references (covers) without threading the workspace through.
@MainActor
enum KingLibraryLookup {
    static func url(for id: UUID) -> URL? { Workspace.shared.libraryRoot.store.identity.resolve(id) }
}

// MARK: Folder

struct FolderVisual: View {
    let item: KingItem
    let summary: CardSummary?
    var hovering = false
    var selected = false
    var dropTargeted = false

    var body: some View {
        let c = item.accent.color
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                // Back plate with tab.
                UnevenRoundedRectangle(topLeadingRadius: 6, bottomLeadingRadius: 14, bottomTrailingRadius: 14,
                                       topTrailingRadius: 14, style: .continuous)
                    .fill(c.mix(with: .black, by: 0.2).opacity(0.9))
                    .frame(width: w, height: h - 20)
                    .offset(y: 20)
                UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 12, style: .continuous)
                    .fill(c.mix(with: .black, by: 0.2).opacity(0.9))
                    .frame(width: w * 0.4, height: 16)
                    .offset(y: 8)
                papers(w: w, h: h)
                front(c)
                    .frame(width: w, height: h * 0.54)
                    .offset(y: h * 0.46)
                    .rotation3DEffect(.degrees(hovering ? -10 : 0), axis: (1, 0, 0), anchor: .bottom, perspective: 0.6)
            }
            .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.28), value: hovering)
        }
    }

    private func papers(w: CGFloat, h: CGFloat) -> some View {
        // 「文件夹显示子项缩略图」 off: the folder shows no child papers.
        let children = AppSettings.shared.folderThumbnails ? Array((summary?.children ?? []).prefix(3)) : []
        let pw = w * 0.76 * 0.46, ph = (h * 0.6 - 8) * 1.18
        let left = w * 0.12
        let specs: [(x: CGFloat, rot: Double, dy: CGFloat, hrot: Double, hdx: CGFloat, hdy: CGFloat)] = [
            (left, -8, 0, -12, -6, -10),
            (left + w * 0.76 * 0.27, 1, -6, 1, 0, -18),
            (left + w * 0.76 - pw, 8, 0, 12, 6, -10),
        ]
        let order = children.count == 1 ? [1] : children.count == 2 ? [0, 2] : [0, 1, 2]
        return ZStack(alignment: .topLeading) {
            ForEach(Array(children.enumerated()), id: \.offset) { i, child in
                let s = specs[order[i]]
                ChildPaperView(paper: child)
                    .frame(width: pw, height: ph)
                    .rotationEffect(.degrees(hovering ? s.hrot : s.rot), anchor: .bottom)
                    .offset(x: s.x + (hovering ? s.hdx : 0), y: h * 0.4 - ph + 8 + s.dy + (hovering ? s.hdy : 0))
                    .zIndex(order[i] == 1 ? 1 : 0)
            }
        }
    }

    private func front(_ c: Color) -> some View {
        HStack(alignment: .bottom) {
            HStack(alignment: .firstTextBaseline, spacing: 3) {
                Text("\(item.childCount ?? summary?.childCount ?? 0)")
                    .font(.system(size: 30, weight: .semibold))
                Text(L("items", zh: "项")).font(.system(size: 11, weight: .medium)).opacity(0.85)
            }
            .shadow(color: .black.opacity(0.12), radius: 1, y: 1)
            Spacer()
            if let e = item.meta.emoji, !e.isEmpty { Text(e).font(.system(size: 20)) }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
        .background(
            LinearGradient(colors: [c.mix(with: .white, by: 0.3), c.mix(with: .white, by: 0.12)],
                           startPoint: .top, endPoint: .bottom),
            in: UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 14, bottomTrailingRadius: 14,
                                       topTrailingRadius: 12, style: .continuous))
        .overlay {
            UnevenRoundedRectangle(topLeadingRadius: 12, bottomLeadingRadius: 14, bottomTrailingRadius: 14,
                                   topTrailingRadius: 12, style: .continuous)
                .strokeBorder(dropTargeted ? Color.accentColor : .clear,
                              lineWidth: dropTargeted ? 3 : 2)
        }
        .shadow(color: .black.opacity(0.08), radius: 9, y: 6)
    }
}

/// A child 「paper」 in the folder fan: image, title page or code lines.
struct ChildPaperView: View {
    let paper: CardSummary.ChildPaper

    var body: some View {
        ZStack(alignment: .topLeading) {
            LibraryStyle.paper
            if let thumb = paper.thumbnailURL {
                ImageThumb(url: thumb) { LibraryStyle.paper }
            } else if paper.type == .folder {
                Image(systemName: "folder.fill").font(.system(size: 22)).foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    Text(paper.title)
                        .font(.system(size: 8.5, weight: .semibold))
                        .lineLimit(2)
                    ForEach(0..<5, id: \.self) { i in
                        Capsule().fill(paper.type.isCode ? LibraryStyle.keyword.opacity(0.3) : LibraryStyle.line2)
                            .frame(height: 3).padding(.trailing, CGFloat(i % 2) * 14)
                    }
                }
                .padding(8)
            }
        }
        .background(paper.type.isCode ? LibraryStyle.codeBackground : LibraryStyle.paper)
        .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(LibraryStyle.line))
        .shadow(color: .black.opacity(0.07), radius: 3, y: 2)
    }
}

// MARK: Code / text

struct CodeThumb: View {
    let code: String?
    let type: ItemType
    var paper = false

    var body: some View {
        Text(code.map { CodeTint.attributed($0, type: type) } ?? AttributedString(""))
            .font(.system(size: 10.5, design: .monospaced))
            .lineSpacing(4.5)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 14)
            .padding(.top, 14)
            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .topLeading)
            .clipped()
            .mask(fadeMask(0.65))
            .background(paper ? LibraryStyle.paper : LibraryStyle.codeBackground)
    }
}

// MARK: HTML

struct HTMLThumb: View {
    let summary: CardSummary?
    let accent: Color

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                ForEach(0..<3, id: \.self) { _ in Circle().fill(LibraryStyle.line2).frame(width: 5, height: 5) }
                Capsule().fill(LibraryStyle.line).frame(height: 8).padding(.leading, 6)
            }
            .padding(.horizontal, 7)
            .frame(height: 18)
            .background(LibraryStyle.codeBackground)
            .overlay(alignment: .bottom) { Rectangle().fill(LibraryStyle.line).frame(height: 1) }
            if let thumb = summary?.thumbnailURL {
                ImageThumb(url: thumb) { LibraryStyle.card }
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    VStack(alignment: .leading, spacing: 7) {
                        Text(summary?.title ?? "")
                            .font(.system(size: 10, weight: .bold)).foregroundStyle(.white).lineLimit(1)
                        Capsule().fill(.white.opacity(0.65)).frame(width: 60, height: 6)
                    }
                    .padding(12)
                    .frame(maxWidth: .infinity, minHeight: 70, alignment: .topLeading)
                    .background(LinearGradient(colors: [accent, accent.mix(with: .black, by: 0.25)],
                                               startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 6))
                    HStack(spacing: 6) {
                        ForEach(0..<3, id: \.self) { _ in
                            RoundedRectangle(cornerRadius: 5).fill(LibraryStyle.codeBackground)
                                .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(LibraryStyle.line))
                                .frame(height: 42)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
            }
        }
        .background(LibraryStyle.card)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8))
        .overlay(UnevenRoundedRectangle(topLeadingRadius: 8, topTrailingRadius: 8).strokeBorder(LibraryStyle.line))
        .shadow(color: .black.opacity(0.06), radius: 8, y: 6)
        .padding([.top, .horizontal], 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(LibraryStyle.paper)
    }
}

// MARK: PDF

struct PDFThumb: View {
    let summary: CardSummary?

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width * 0.6
            ZStack(alignment: .top) {
                page.opacity(0.7).rotationEffect(.degrees(5)).offset(x: 10, y: 22)
                ZStack {
                    page
                    if let thumb = summary?.thumbnailURL {
                        ImageThumb(url: thumb) { Color.white }.clipShape(RoundedRectangle(cornerRadius: 3))
                    } else {
                        lines
                    }
                }
                .offset(y: 18)
            }
            .frame(width: w, height: geo.size.height + 12)
            .frame(maxWidth: .infinity)
        }
        .overlay(alignment: .bottomTrailing) {
            Text("PDF").font(.system(size: 10, weight: .bold, design: .monospaced)).foregroundStyle(.white)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .background(LibraryStyle.pdfRed, in: RoundedRectangle(cornerRadius: 4))
                .padding(10)
        }
        .background(LibraryStyle.pdfRed.opacity(0.06))
        .background(LibraryStyle.paper)
    }

    private var page: some View {
        RoundedRectangle(cornerRadius: 3).fill(.white)
            .shadow(color: .black.opacity(0.1), radius: 1, y: 1)
            .shadow(color: .black.opacity(0.08), radius: 8, y: 6)
    }

    private var lines: some View {
        VStack(alignment: .leading, spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.16)).frame(height: 7).padding(.trailing, 30).padding(.bottom, 4)
            ForEach(0..<8, id: \.self) { i in
                RoundedRectangle(cornerRadius: 2).fill(Color(white: 0.87)).frame(height: 3).padding(.trailing, i % 3 == 2 ? 24 : 0)
            }
            Spacer()
        }
        .padding(.horizontal, 14).padding(.top, 16)
    }
}

// MARK: Boards

struct BoardThumb: View {
    let type: ItemType
    let summary: CardSummary?
    let accent: Color

    var body: some View {
        ZStack {
            Canvas { ctx, size in
                let step: CGFloat = 14
                var y: CGFloat = step / 2
                while y < size.height {
                    var x: CGFloat = step / 2
                    while x < size.width {
                        ctx.fill(Path(ellipseIn: CGRect(x: x - 0.8, y: y - 0.8, width: 1.6, height: 1.6)),
                                 with: .color(.primary.opacity(0.12)))
                        x += step
                    }
                    y += step
                }
            }
            if let thumb = summary?.thumbnailURL {
                ImageThumb(url: thumb) { Color.clear }
            } else if let sketch = summary?.board, !sketch.shapes.isEmpty {
                BoardSketchView(sketch: sketch, accent: accent)
            } else {
                Image(systemName: type.symbolName)
                    .font(.system(size: 34, weight: .ultraLight))
                    .foregroundStyle(accent.opacity(0.7))
            }
        }
        .background(LibraryStyle.paper)
    }
}

/// Mini-map of a board: node boxes scaled to fit, styled per kind.
private struct BoardSketchView: View {
    let sketch: BoardSketch
    let accent: Color
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { ctx, size in
            let shapes = sketch.shapes
            let minX = shapes.map(\.x).min() ?? 0, minY = shapes.map(\.y).min() ?? 0
            let maxX = shapes.map { $0.x + $0.w }.max() ?? 1, maxY = shapes.map { $0.y + $0.h }.max() ?? 1
            let bw = max(maxX - minX, 1), bh = max(maxY - minY, 1)
            let pad: CGFloat = 18
            // Never upscale tiny boards beyond 0.5 so a single node doesn't fill the card.
            let s = min((size.width - pad * 2) / bw, (size.height - pad * 2) / bh, 0.5)
            let ox = (size.width - bw * s) / 2 - minX * s, oy = (size.height - bh * s) / 2 - minY * s
            func rect(_ sh: BoardSketch.Shape) -> CGRect {
                CGRect(x: ox + sh.x * s, y: oy + sh.y * s, width: sh.w * s, height: sh.h * s)
            }
            let card = scheme == .dark ? Color(white: 0.2) : .white
            let ink = Color.primary

            for l in sketch.links {
                var p = Path()
                p.move(to: CGPoint(x: ox + l.x1 * s, y: oy + l.y1 * s))
                p.addLine(to: CGPoint(x: ox + l.x2 * s, y: oy + l.y2 * s))
                ctx.stroke(p, with: .color(ink.opacity(0.35)),
                           style: StrokeStyle(lineWidth: 1, lineCap: .round, dash: l.dash == true ? [3, 3] : []))
            }
            for sh in shapes {
                let r = rect(sh)
                let tint = sh.color.flatMap(Accent.init(rawValue:))?.color ?? accent
                let radius = min(6, max(2, min(r.width, r.height) * 0.06))
                let box = Path(roundedRect: r, cornerRadius: radius)
                switch sh.kind {
                case "frame":
                    ctx.fill(box, with: .color(tint.opacity(0.07)))
                    ctx.stroke(box, with: .color(tint.opacity(0.55)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    let tab = CGRect(x: r.minX, y: r.minY - 7, width: min(r.width * 0.3, 44), height: 5)
                    ctx.fill(Path(roundedRect: tab, cornerRadius: 2.5), with: .color(tint.opacity(0.6)))
                case "sticky":
                    ctx.drawLayer { l in
                        l.addFilter(.shadow(color: .black.opacity(0.12), radius: 2, y: 1))
                        l.fill(Path(roundedRect: r, cornerRadius: 2), with: .color(Self.sticky(sh.color)))
                    }
                    lines(&ctx, in: r.insetBy(dx: r.width * 0.12, dy: r.height * 0.16), count: 3,
                          color: Color(red: 0.23, green: 0.18, blue: 0.1).opacity(0.25))
                case "text":
                    lines(&ctx, in: r, count: 1, color: ink.opacity(0.45), weight: 0.5)
                case "mind", "flow", "seq":
                    ctx.fill(box, with: .color(tint.opacity(0.08)))
                    ctx.stroke(box, with: .color(tint.opacity(0.45)), lineWidth: 1)
                    diagram(&ctx, kind: sh.kind, in: r.insetBy(dx: r.width * 0.12, dy: r.height * 0.15), tint: tint)
                default:   // card, html, idea, todo, shape, unknown
                    ctx.drawLayer { l in
                        l.addFilter(.shadow(color: .black.opacity(0.12), radius: 2, y: 1))
                        l.fill(box, with: .color(card))
                    }
                    ctx.stroke(box, with: .color(ink.opacity(0.1)), lineWidth: 0.5)
                    if sh.kind == "html" {
                        let bar = CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height * 0.12, 8))
                        ctx.fill(Path(roundedRect: bar, cornerRadius: radius), with: .color(ink.opacity(0.06)))
                        let body = r.insetBy(dx: r.width * 0.1, dy: 0)
                        lines(&ctx, in: CGRect(x: body.minX, y: bar.maxY + r.height * 0.12, width: body.width,
                                               height: r.height * 0.6), count: 4, color: ink.opacity(0.12))
                    } else if sh.kind == "idea" {
                        let accentBar = CGRect(x: r.minX, y: r.minY, width: 2.5, height: r.height)
                        ctx.fill(Path(accentBar), with: .color(tint.opacity(0.8)))
                        lines(&ctx, in: r.insetBy(dx: r.width * 0.12, dy: r.height * 0.22), count: 2, color: ink.opacity(0.18))
                    } else {
                        let inner = r.insetBy(dx: r.width * 0.12, dy: r.height * 0.1)
                        lines(&ctx, in: inner, count: max(2, min(6, Int(inner.height / 6))), color: ink.opacity(0.14), heading: true)
                    }
                }
            }
        }
    }

    /// Text-line placeholders inside `r`.
    private func lines(_ ctx: inout GraphicsContext, in r: CGRect, count: Int, color: Color,
                       weight: CGFloat = 0.35, heading: Bool = false) {
        guard count > 0, r.width > 4, r.height > 2 else { return }
        let gap = r.height / CGFloat(count)
        let h = max(1, min(4, gap * weight))
        for i in 0..<count {
            let w = r.width * (i == count - 1 && count > 1 ? 0.6 : (heading && i == 0 ? 0.75 : 1))
            let line = CGRect(x: r.minX, y: r.minY + gap * CGFloat(i) + (gap - h) / 2, width: w, height: h)
            ctx.fill(Path(roundedRect: line, cornerRadius: h / 2),
                     with: .color(heading && i == 0 ? color.opacity(2.2) : color))
        }
    }

    /// Tiny glyph hinting at the diagram type.
    private func diagram(_ ctx: inout GraphicsContext, kind: String, in r: CGRect, tint: Color) {
        guard r.width > 8, r.height > 8 else { return }
        let c = GraphicsContext.Shading.color(tint.opacity(0.7))
        switch kind {
        case "mind":
            let root = CGRect(x: r.minX, y: r.midY - r.height * 0.1, width: r.width * 0.3, height: r.height * 0.2)
            ctx.fill(Path(roundedRect: root, cornerRadius: 2), with: c)
            for i in 0..<3 {
                let y = r.minY + r.height * (0.1 + 0.4 * CGFloat(i))
                let leaf = CGRect(x: r.maxX - r.width * 0.35, y: y - r.height * 0.06, width: r.width * 0.35, height: r.height * 0.12)
                var p = Path(); p.move(to: CGPoint(x: root.maxX, y: root.midY))
                p.addCurve(to: CGPoint(x: leaf.minX, y: leaf.midY), control1: CGPoint(x: root.maxX + r.width * 0.15, y: root.midY),
                           control2: CGPoint(x: leaf.minX - r.width * 0.15, y: leaf.midY))
                ctx.stroke(p, with: c, lineWidth: 0.8)
                ctx.fill(Path(roundedRect: leaf, cornerRadius: 2), with: .color(tint.opacity(0.35)))
            }
        case "flow":
            let bw = r.width * 0.5, bh = r.height * 0.18
            var prev: CGRect?
            for i in 0..<3 {
                let b = CGRect(x: r.midX - bw / 2, y: r.minY + r.height * 0.4 * CGFloat(i) - (i == 2 ? bh : 0), width: bw, height: bh)
                if let prev {
                    var p = Path(); p.move(to: CGPoint(x: prev.midX, y: prev.maxY)); p.addLine(to: CGPoint(x: b.midX, y: b.minY))
                    ctx.stroke(p, with: c, lineWidth: 0.8)
                }
                ctx.stroke(Path(roundedRect: b, cornerRadius: i == 1 ? 1 : bh / 2), with: c, lineWidth: 1)
                prev = b
            }
        default:   // seq
            let xs = [r.minX + r.width * 0.15, r.maxX - r.width * 0.15]
            for x in xs {
                ctx.fill(Path(roundedRect: CGRect(x: x - r.width * 0.12, y: r.minY, width: r.width * 0.24, height: r.height * 0.14),
                              cornerRadius: 2), with: c)
                var p = Path(); p.move(to: CGPoint(x: x, y: r.minY + r.height * 0.14)); p.addLine(to: CGPoint(x: x, y: r.maxY))
                ctx.stroke(p, with: .color(tint.opacity(0.4)), style: StrokeStyle(lineWidth: 0.8, dash: [2, 2]))
            }
            for i in 0..<3 {
                let y = r.minY + r.height * (0.35 + 0.22 * CGFloat(i))
                var p = Path(); p.move(to: CGPoint(x: xs[i % 2], y: y)); p.addLine(to: CGPoint(x: xs[(i + 1) % 2], y: y))
                ctx.stroke(p, with: c, lineWidth: 0.8)
            }
        }
    }

    private static func sticky(_ raw: String?) -> Color {
        switch raw.flatMap(StickyColor.init(rawValue:)) ?? .yellow {
        case .yellow: return LibraryStyle.hex(0xffe9a8)
        case .green: return LibraryStyle.hex(0xd4f0dc)
        case .pink: return LibraryStyle.hex(0xfbd9e1)
        case .blue: return LibraryStyle.hex(0xd6e6ff)
        case .violet: return LibraryStyle.hex(0xe6dcff)
        }
    }
}
