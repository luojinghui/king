import AppKit
import SwiftUI
import UniformTypeIdentifiers
import KingServices
import FileOneCore

/// Scroll container shared by folder and smart galleries: 1320 pt max width, background click
/// clears the selection, Finder drop zone, keyboard (↩ / space / ← →), Quick Look and ⌘F filter.
struct GalleryPage<Content: View>: View {
    let workspace: Workspace
    /// Every item of the view (before filtering), for the ⌘F match count.
    let allItems: [KingItem]
    /// Visible items in display order (keyboard and Quick Look navigation).
    let order: [URL]
    /// Finder drops import here; nil disables dropping on the background.
    var dropFolder: URL?
    @ViewBuilder var content: (CGFloat) -> Content

    @State private var width: CGFloat = 900
    @State private var dropTargeted = false
    @State private var filter: GalleryFilterTarget?
    @State private var scroll = ScrollPosition()

    var body: some View {
        let lib = workspace.libraryRoot
        let _ = filter?.count = { [allItems] q in LibrarySorting.filter(allItems, query: q).count }
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                content(width)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .padding(.top, 30)
            .padding(.horizontal, 40)
            .padding(.bottom, 80)
            .frame(maxWidth: 1320)
            .frame(maxWidth: .infinity)
        }
        .scrollPosition($scroll)
        .onScrollGeometryChange(for: Double.self) { max(0, $0.contentOffset.y + $0.contentInsets.top) } action: { _, y in
            workspace.galleryScrollY = y
        }
        .onChange(of: workspace.location) { restoreScroll() }
        .contentShape(Rectangle())
        .onTapGesture {
            workspace.selection = nil
            if lib.renamingURL != nil { lib.renamingURL = nil }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let dropFolder else { return false }
            return loadDroppedURLs(providers) { urls in workspace.handleDrop(urls, into: dropFolder) }
        }
        .overlay {
            if dropTargeted, let dropFolder { DropZoneOverlay(title: workspace.folderTitle(dropFolder)) }
        }
        .overlay {
            if let url = lib.quickLookURL {
                QuickLookOverlay(workspace: workspace, url: url, order: order)
            }
        }
        .background(GalleryKeyMonitor { handleKey($0) })
        .onAppear {
            let t = GalleryFilterTarget(library: lib)
            filter = t
            workspace.find.registeredTarget = t
            restoreScroll()
        }
        .onDisappear {
            if workspace.find.registeredTarget === filter { workspace.find.registeredTarget = nil }
            lib.filterQuery = ""
            lib.quickLookURL = nil
        }
    }

    /// Back and ⌘W return to where the page was; a page entered anew starts at the top.
    private func restoreScroll() {
        let y = workspace.galleryScrollTarget
        // After this update, so the page's content already has its height.
        DispatchQueue.main.async { scroll.scrollTo(y: y) }
    }

    private func handleKey(_ event: NSEvent) -> Bool {
        let lib = workspace.libraryRoot
        let mods = event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.numericPad, .function])
        guard mods.isEmpty, lib.renamingURL == nil else { return false }
        switch event.keyCode {
        case 49: // space
            if lib.quickLookURL != nil { lib.quickLookURL = nil; return true }
            guard let sel = workspace.selection else { return false }
            lib.quickLookURL = sel
            return true
        case 36, 76: // return
            if let ql = lib.quickLookURL {
                lib.quickLookURL = nil
                if !workspace.isTrashURL(ql) { workspace.open(ql) }
                return true
            }
            guard let sel = workspace.selection else { return false }
            workspace.openLibraryItem(sel)
            return true
        case 53: // esc
            if lib.quickLookURL != nil { lib.quickLookURL = nil; return true }
            return false
        case 123, 124, 125, 126: // arrows
            if lib.spaceTabsFocus != nil, lib.quickLookURL == nil, event.keyCode == 123 || event.keyCode == 124 {
                workspace.stepSpaceTab(event.keyCode == 123 ? -1 : 1)
                return true
            }
            guard !order.isEmpty else { return false }
            let delta = (event.keyCode == 123 || event.keyCode == 126) ? -1 : 1
            let current = lib.quickLookURL ?? workspace.selection
            let idx = current.flatMap { c in order.firstIndex { $0.standardizedFileURL.path == c.standardizedFileURL.path } }
            let next = idx.map { min(max($0 + delta, 0), order.count - 1) } ?? 0
            workspace.selection = order[next]
            if lib.quickLookURL != nil { lib.quickLookURL = order[next] }
            return true
        default:
            return false
        }
    }
}

/// Dashed frame + 「松开：导入到「X」」 label while Finder files hover the gallery.
struct DropZoneOverlay: View {
    let title: String

    var body: some View {
        RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 2, dash: [7, 5]))
            .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                Label(L("Release to import into “\(title)”", zh: "松开：导入到「\(title)」"), systemImage: "square.and.arrow.down")
                    .font(.ui(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 10))
                    .shadow(color: .black.opacity(0.18), radius: 12, y: 8)
            }
            .padding(12)
            .allowsHitTesting(false)
    }
}

/// Local key monitor active while the gallery is on screen and no text field has focus.
struct GalleryKeyMonitor: NSViewRepresentable {
    let handler: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let v = MonitorView()
        v.handler = handler
        return v
    }

    func updateNSView(_ v: MonitorView, context: Context) { v.handler = handler }

    final class MonitorView: NSView {
        var handler: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil,
                      !(window.firstResponder is NSText) else { return event }
                let handled = MainActor.assumeIsolated { self.handler?(event) ?? false }
                return handled ? nil : event
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

// MARK: Header and sections

struct GalleryHeader: View {
    let workspace: Workspace
    let title: String
    var emoji: String?
    var desc: String?
    /// Folder whose description is editable by double click.
    var descFolder: URL?
    let meta: String
    /// Space page only: shows 「全部 / 最近 / 置顶」 with this one selected (`.some(nil)` is 全部).
    var spaceTab: SmartView??
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                if let emoji, !emoji.isEmpty { Text(emoji).font(.ui(size: 30)) }
                Text(title).font(.ui(size: 32, weight: .semibold)).lineLimit(1)
            }
            if editing, let folder = descFolder {
                TextField(L("Add Description", zh: "添加描述"), text: $draft)
                    .textFieldStyle(.plain)
                    .font(.ui(size: 13))
                    .focused($focused)
                    .onSubmit { workspace.setDescription(draft, for: folder); editing = false }
                    .onExitCommand { editing = false }
                    .onChange(of: focused) { _, f in if !f && editing { workspace.setDescription(draft, for: folder); editing = false } }
                    .padding(.top, 6)
            } else if let desc, !desc.isEmpty {
                Text(desc)
                    .font(.ui(size: 13))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                    .onTapGesture(count: 2) { beginEdit() }
            } else if descFolder != nil {
                Text(L("Double-click to add a description", zh: "双击添加描述"))
                    .font(.ui(size: 13))
                    .foregroundStyle(.quaternary)
                    .padding(.top, 6)
                    .onTapGesture(count: 2) { beginEdit() }
            }
            Text(meta)
                .font(.ui(size: 12))
                .foregroundStyle(.tertiary)
                .padding(.top, 8)
            if let spaceTab { SpaceTabs(workspace: workspace, current: spaceTab).padding(.top, 18) }
        }
    }

    private func beginEdit() {
        draft = desc ?? ""
        editing = true
        DispatchQueue.main.async { focused = true }
    }
}

struct GallerySectionHeader: View {
    let symbol: String
    let title: String
    var trailing: String?

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: symbol).font(.ui(size: 11))
            Text(title).font(.ui(size: 11, weight: .semibold)).tracking(0.6).textCase(.uppercase)
            Rectangle().fill(LibraryStyle.line).frame(height: 1)
            if let trailing { Text(trailing).font(.ui(size: 11)) }
        }
        .foregroundStyle(.tertiary)
        .padding(.top, 30)
        .padding(.bottom, 14)
        .accessibilityAddTraits(.isHeader)
    }
}

/// Packs cards into rows: `auto-fill, minmax(196, 1fr)`, wide cards span two columns.
struct CardGrid: View {
    let workspace: Workspace
    let items: [KingItem]
    var wideIDs: Set<UUID> = []
    let width: CGFloat
    /// Appends the 「新建」 ghost card for this folder.
    var ghostFolder: URL?
    var context: (KingItem) -> CardContext = { _ in .gallery }
    var subtitle: (KingItem) -> String? = { _ in nil }

    private enum Cell: Identifiable {
        case item(KingItem, span: Int)
        case ghost
        var id: String {
            switch self {
            case .item(let i, _): return i.id.uuidString
            case .ghost: return "ghost"
            }
        }
    }

    var body: some View {
        let gap = LibraryStyle.columnGap
        let cols = max(1, Int((width + gap) / (LibraryStyle.minColumn + gap)))
        let colW = max(LibraryStyle.minColumn, (width - gap * CGFloat(cols - 1)) / CGFloat(cols))
        if AppSettings.shared.cardStyle == .magazine {
            masonry(cols: cols, colW: colW, gap: gap)
        } else {
            rows(cols: cols, colW: colW, gap: gap)
        }
    }

    private func rows(cols: Int, colW: CGFloat, gap: CGFloat) -> some View {
        let rows = pack(cols: cols)
        return LazyVStack(alignment: .leading, spacing: LibraryStyle.rowGap) {
            ForEach(rows.indices, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(rows[r]) { cell in
                        switch cell {
                        case .item(let item, let span):
                            GalleryCardCell(workspace: workspace, item: item, wide: span == 2,
                                            context: context(item), subtitle: subtitle(item))
                                .frame(width: colW * CGFloat(span) + gap * CGFloat(span - 1))
                        case .ghost:
                            if let ghostFolder { GhostCard(workspace: workspace, folder: ghostFolder).frame(width: colW) }
                        }
                    }
                }
            }
        }
    }

    /// 「杂志」: waterfall columns, each card goes to the currently shortest column.
    private func masonry(cols: Int, colW: CGFloat, gap: CGFloat) -> some View {
        var columns = Array(repeating: [(cell: Cell, height: CGFloat)](), count: cols)
        var heights = Array(repeating: CGFloat(0), count: cols)
        for item in items {
            let h = LibraryStyle.magazineHeight(item)
            let c = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            columns[c].append((.item(item, span: 1), h))
            heights[c] += h + LibraryStyle.rowGap
        }
        // The ghost follows reading order (next slot after the last card), not the shortest column,
        // so it never lands mid-gallery under an unrelated card.
        if ghostFolder != nil {
            columns[items.count % cols].append((.ghost, LibraryStyle.metrics(AppSettings.shared.cardSize).height))
        }
        return HStack(alignment: .top, spacing: gap) {
            ForEach(columns.indices, id: \.self) { c in
                VStack(spacing: LibraryStyle.rowGap) {
                    ForEach(columns[c], id: \.cell.id) { entry in
                        switch entry.cell {
                        case .item(let item, _):
                            GalleryCardCell(workspace: workspace, item: item, height: entry.height,
                                            context: context(item), subtitle: subtitle(item))
                        case .ghost:
                            if let ghostFolder { GhostCard(workspace: workspace, folder: ghostFolder) }
                        }
                    }
                }
                .frame(width: colW)
            }
        }
    }

    private func pack(cols: Int) -> [[Cell]] {
        var rows: [[Cell]] = []
        var row: [Cell] = []
        var used = 0
        var cells = items.map { Cell.item($0, span: cols >= 2 && wideIDs.contains($0.id) ? 2 : 1) }
        if ghostFolder != nil { cells.append(.ghost) }
        for cell in cells {
            let span: Int = { if case .item(_, let s) = cell { return s }; return 1 }()
            if used + span > cols { rows.append(row); row = []; used = 0 }
            row.append(cell)
            used += span
        }
        if !row.isEmpty { rows.append(row) }
        return rows
    }
}

/// Card with gallery gestures: select, double click / ↩ open, menu, drag, drop on folders.
struct GalleryCardCell: View {
    let workspace: Workspace
    let item: KingItem
    var wide = false
    var height: CGFloat?
    var context: CardContext = .gallery
    var subtitle: String?

    var body: some View {
        let trash: TrashEntry? = { if case .trash(let e) = context { return e }; return nil }()
        LibraryCard(workspace: workspace, item: item, wide: wide, height: height, context: context, subtitle: subtitle)
            .onTapGesture(count: 2) { workspace.openLibraryItem(item.url) }
            .simultaneousGesture(TapGesture().onEnded { select() })
            .contextMenu { CardMenu(workspace: workspace, url: item.url, isPinned: item.isPinned, trash: trash) }
            .modifier(LibraryDragDrop(workspace: workspace, item: item, enabled: trash == nil))
            .accessibilityAction(named: L("Open", zh: "打开")) { workspace.openLibraryItem(item.url) }
    }

    private func select() {
        let lib = workspace.libraryRoot
        if let r = lib.renamingURL, r.standardizedFileURL.path != item.url.standardizedFileURL.path { lib.renamingURL = nil }
        workspace.selection = item.url
    }
}

/// Drag source for library items; folders are also drop targets (move or import).
struct LibraryDragDrop: ViewModifier {
    let workspace: Workspace
    let item: KingItem
    var enabled = true
    @State private var targeted = false

    func body(content: Content) -> some View {
        if enabled {
            let base = content.onDrag { NSItemProvider(object: item.url as NSURL) }
            if item.isFolder {
                base.onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                    loadDroppedURLs(providers) { urls in workspace.handleDrop(urls, into: item.url) }
                }
                .onChange(of: targeted) { _, on in
                    let path = item.url.standardizedFileURL.path
                    let lib = workspace.libraryRoot
                    if on { lib.dropTargetPath = path } else if lib.dropTargetPath == path { lib.dropTargetPath = nil }
                }
            } else {
                base
            }
        } else {
            content
        }
    }
}

/// 「＋ 新建 / 或从 Finder 拖入文件」; opens the new menu.
struct GhostCard: View {
    let workspace: Workspace
    let folder: URL
    @State private var hovering = false

    var body: some View {
        Menu {
            NewItemMenuItems(workspace: workspace, folder: folder)
        } label: {
            VStack(spacing: 6) {
                Image(systemName: "plus").font(.ui(size: 20, weight: .light))
                Text(L("New", zh: "新建")).font(.ui(size: 13))
                Text(L("Or drag files from Finder", zh: "或从 Finder 拖入文件")).font(.ui(size: 11)).opacity(0.8)
            }
            .foregroundStyle(hovering ? Color.accentColor : Color.secondary.opacity(0.7))
            .frame(maxWidth: .infinity)
            .frame(height: LibraryStyle.cardHeight)
            .background(hovering ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: LibraryStyle.radius))
            .overlay(RoundedRectangle(cornerRadius: LibraryStyle.radius, style: .continuous)
                .strokeBorder(hovering ? Color.accentColor : LibraryStyle.line2, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])))
            .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .onHover { hovering = $0 }
        .accessibilityLabel(L("New", zh: "新建"))
    }
}

// MARK: List view

struct GalleryList: View {
    let workspace: Workspace
    let items: [KingItem]
    var context: (KingItem) -> CardContext = { _ in .gallery }
    /// Header sort (extension): nil when the view can't be re-sorted.
    var onSort: ((GallerySort) -> Void)?

    var body: some View {
        VStack(spacing: 0) {
            row(header: true) {
                Color.clear
                headerCell(L("Name", zh: "名称"), .name)
                headerCell(L("Type", zh: "类型"), nil)
                headerCell(L("Date Modified", zh: "修改时间"), .modified)
                Text(L("Size", zh: "大小"))
                Color.clear
            }
            ForEach(items) { item in
                GalleryListRow(workspace: workspace, item: item, context: context(item))
            }
        }
        .padding(.top, 24)
    }

    @ViewBuilder
    private func headerCell(_ title: String, _ sort: GallerySort?) -> some View {
        if let sort, let onSort {
            Button { onSort(sort) } label: {
                HStack(spacing: 3) {
                    Text(title)
                    if workspace.gallerySort == sort { Image(systemName: "chevron.down").font(.ui(size: 8, weight: .bold)) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            Text(title)
        }
    }

    private func row<C: View>(header: Bool, @ViewBuilder _ cells: () -> C) -> some View {
        ListColumns()(cells)
            .font(.ui(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 12)
            .frame(height: 32)
    }
}

/// `28 | 1fr | 110 | 120 | 80 | 34` columns, 8 pt gaps, vertically centred.
struct ListColumns: Layout {
    static let widths: [CGFloat?] = [28, nil, 110, 120, 80, 34]
    let spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: proposal.width ?? 600, height: proposal.height ?? 32)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let fixed = Self.widths.compactMap { $0 }.reduce(0, +)
        let flex = max(40, bounds.width - fixed - spacing * CGFloat(Self.widths.count - 1))
        var x = bounds.minX
        for (i, sub) in subviews.enumerated() {
            let w = i < Self.widths.count ? (Self.widths[i] ?? flex) : 0
            let size = sub.sizeThatFits(ProposedViewSize(width: w, height: bounds.height))
            sub.place(at: CGPoint(x: x, y: bounds.midY - size.height / 2), anchor: .topLeading,
                      proposal: ProposedViewSize(width: w, height: size.height))
            x += w + spacing
        }
    }
}

struct GalleryListRow: View {
    let workspace: Workspace
    let item: KingItem
    var context: CardContext = .gallery
    @State private var hovering = false

    var body: some View {
        let selected = workspace.selection?.standardizedFileURL.path == item.url.standardizedFileURL.path
        let trash: TrashEntry? = { if case .trash(let e) = context { return e }; return nil }()
        let c = item.accent.color
        let lib = workspace.libraryRoot
        let dropOn = lib.dropTargetPath == item.url.standardizedFileURL.path
        ListColumns() {
            Image(systemName: item.type.symbolName)
                .font(.ui(size: 11.5))
                .foregroundStyle(c.mix(with: .primary, by: 0.15))
                .frame(width: 22, height: 22)
                .background(c.opacity(0.16), in: RoundedRectangle(cornerRadius: 6))
            HStack(spacing: 6) {
                if lib.renamingURL?.standardizedFileURL.path == item.url.standardizedFileURL.path {
                    InlineRenameField(workspace: workspace, url: item.url)
                } else {
                    Text(item.name).font(.ui(size: 13, weight: .medium)).lineLimit(1).truncationMode(.middle)
                }
                if item.isPinned { Image(systemName: "pin.fill").font(.ui(size: 9)).foregroundStyle(LibraryStyle.pinRed) }
            }
            Text(trash.map { L("From ", zh: "来自 ") + ($0.originalFolder.isEmpty ? L("Space", zh: "空间") : $0.originalFolder) } ?? item.type.title)
                .font(.ui(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
            Text(relativeTime(item.modified))
                .font(.ui(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
            Text(item.isFolder ? L("\(item.childCount ?? 0) items", zh: "\(item.childCount ?? 0) 项") : ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                .font(.ui(size: 12)).foregroundStyle(.tertiary).lineLimit(1)
            Menu { CardMenu(workspace: workspace, url: item.url, isPinned: item.isPinned, trash: trash) } label: {
                Image(systemName: "ellipsis").font(.ui(size: 12)).foregroundStyle(.secondary)
                    .frame(width: 24, height: 24).contentShape(Rectangle())
            }
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .opacity(hovering || selected ? 1 : 0)
        }
        .padding(.horizontal, 12)
        .frame(height: 40)
        .background(selected || dropOn ? Color.selectionFill : (hovering ? Color.hoverFill : .clear))
        .overlay(alignment: .bottom) { Rectangle().fill(LibraryStyle.line).frame(height: 1) }
        .opacity(trash == nil ? 1 : 0.82)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { workspace.openLibraryItem(item.url) }
        .simultaneousGesture(TapGesture().onEnded { workspace.selection = item.url })
        .contextMenu { CardMenu(workspace: workspace, url: item.url, isPinned: item.isPinned, trash: trash) }
        .modifier(LibraryDragDrop(workspace: workspace, item: item, enabled: trash == nil))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }
}

/// Text for 「这里还没有内容」 style empty states.
struct GalleryEmptyText: View {
    let text: String

    var body: some View {
        Text(text)
            .font(.ui(size: 13))
            .foregroundStyle(.tertiary)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 40)
    }
}
