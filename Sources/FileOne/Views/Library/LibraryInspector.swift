import SwiftUI
import KingServices
import FileOneCore

/// Inspector for `.folder` / `.smart` locations: the selected item, else folder stats or the
/// smart-view explanation.
struct LibraryInspector: View {
    let workspace: Workspace

    var body: some View {
        ScrollView {
            switch workspace.location {
            case .folder(let folder):
                if let sel = workspace.selection, sel.standardizedFileURL.path != folder.standardizedFileURL.path {
                    LibraryItemInspector(workspace: workspace, url: sel)
                } else {
                    LibraryFolderInspector(workspace: workspace, folder: folder)
                }
            case .smart(let view):
                if let sel = workspace.selection {
                    LibraryItemInspector(workspace: workspace, url: sel)
                } else {
                    SmartInspector(view: view)
                }
            default:
                EmptyView()
            }
        }
    }
}

/// Folder without a selection: name, metadata location, counts by kind, location, tips.
struct LibraryFolderInspector: View {
    let workspace: Workspace
    let folder: URL

    var body: some View {
        let lib = workspace.libraryRoot
        let items = lib.items(in: folder)
        let count = { (f: (KingItem) -> Bool) in items.filter(f).count }
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeading(L("Current Folder", zh: "当前目录")).padding(.top, -2)
            Text(workspace.folderTitle(folder)).font(.ui(size: 20))
            if lib.contains(folder) {
                Text(L("Metadata stored in \(AppSettings.displayPath(lib.rootURL))/.king/meta.json", zh: "元数据存于 \(AppSettings.displayPath(lib.rootURL))/.king/meta.json"))
                    .font(.ui(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    InspectorStat(value: count(\.isFolder), label: L("Folder", zh: "文件夹"))
                    InspectorStat(value: count { [.md, .txt, .json, .js, .css, .html, .pdf, .other].contains($0.type) }, label: L("Documents", zh: "文档"))
                }
                GridRow {
                    InspectorStat(value: count { $0.type == .png }, label: L("Image", zh: "图片"))
                    InspectorStat(value: count { $0.type.isBoard }, label: L("Board", zh: "画板"))
                }
            }
            .padding(.top, 14)
            InspectorLocation(url: folder)
            InspectorHeading(L("Tips", zh: "提示"))
            Text(L("Click to select · Double-click to open · Space to preview · ⌘F to filter\nDrag files from Finder onto the gallery, a folder card, or a Sidebar folder to import.", zh: "单击选中 · 双击打开 · 空格预览 · ⌘F 筛选\n从 Finder 拖入文件到画廊、文件夹卡片或左栏目录即可导入"))
                .font(.ui(size: 12))
                .foregroundStyle(.tertiary)
                .lineSpacing(4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Selected card: preview, actions, pin switch, colours, info, referenced-by, location.
struct LibraryItemInspector: View {
    let workspace: Workspace
    let url: URL

    var body: some View {
        let lib = workspace.libraryRoot
        let trash = workspace.isTrashURL(url) ? workspace.trashEntry(for: url) : nil
        if let item = trash.map({ trashItem($0) }) ?? lib.item(at: url) {
            VStack(alignment: .leading, spacing: 0) {
                LibraryCard(workspace: workspace, item: item, height: 170, context: .preview)
                    .allowsHitTesting(false)
                Text(item.name)
                    .font(.ui(size: 15, weight: .semibold))
                    .lineLimit(2)
                    .padding(.top, 14)
                HStack(spacing: 8) {
                    if let trash {
                        inspectorButton(L("Restore", zh: "恢复"), symbol: "arrow.uturn.backward", kind: .primary) { workspace.restoreFromTrash(trash) }
                        inspectorButton(L("Delete", zh: "删除"), symbol: "trash") { workspace.purgeFromTrash(trash) }
                    } else {
                        inspectorButton(L("Open", zh: "打开"), symbol: "arrow.up.right", kind: .primary) { workspace.open(item.url) }
                        inspectorButton(L("Preview", zh: "预览"), symbol: "eye") { lib.quickLookURL = item.url }
                    }
                }
                .padding(.top, 12)
                if trash == nil && lib.contains(item.url) {
                    InspectorHeading(L("Properties", zh: "属性"))
                    Toggle(isOn: Binding(get: { item.isPinned }, set: { _ in workspace.togglePin(item.url) })) {
                        Label(L("Pin", zh: "置顶"), systemImage: "pin").font(.ui(size: 12.5))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    HStack {
                        Text(L("Color", zh: "颜色")).font(.ui(size: 12.5)).foregroundStyle(.secondary)
                        Spacer()
                        if item.meta.color != nil {
                            Button(L("Auto", zh: "自动")) { workspace.setAccent(nil, for: item.url) }
                                .buttonStyle(.plain).font(.ui(size: 11)).foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.top, 10)
                    AccentSwatches(selected: item.meta.color, automatic: Accent.automatic(for: item.name)) {
                        workspace.setAccent($0, for: item.url)
                    }
                    .padding(.top, 6)
                    InspectorHeading(L("Tags", zh: "标签"))
                    TagEditor(tags: item.meta.tags, suggestions: workspace.allTags) { workspace.setTags($0, for: item.url) }
                }
                InspectorHeading(L("Info", zh: "信息"))
                InspectorInfoRow(label: L("Type", zh: "类型"), value: item.type.title)
                if item.isFolder {
                    InspectorInfoRow(label: L("Items", zh: "项数"), value: "\(item.childCount ?? 0)")
                } else {
                    InspectorInfoRow(label: L("Size", zh: "大小"), value: ByteCountFormatter.string(fromByteCount: item.size, countStyle: .file))
                }
                if let trash {
                    InspectorInfoRow(label: L("Deleted", zh: "删除时间"), value: trash.deletedAt.formatted(inspectorDateFormat))
                    InspectorInfoRow(label: L("Original Location", zh: "原位置"), value: trash.originalFolder.isEmpty ? L("Space", zh: "空间") : trash.originalFolder)
                } else {
                    InspectorInfoRow(label: L("Date Modified", zh: "修改时间"), value: item.modified.formatted(inspectorDateFormat))
                    InspectorInfoRow(label: L("Date Created", zh: "创建时间"), value: item.created.formatted(inspectorDateFormat))
                    if !item.isFolder {
                        InspectorHeading(L("Referenced By", zh: "被引用"))
                        Text(L("No Boards reference this file", zh: "暂无画板引用此文件"))
                            .font(.ui(size: 12))
                            .foregroundStyle(.tertiary)
                    }
                    InspectorLocation(url: item.url)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func trashItem(_ e: TrashEntry) -> KingItem {
        let lib = workspace.libraryRoot
        let stored = lib.store.trash.storedURL(e)
        let size = (try? stored.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return KingItem(id: e.id, url: stored, name: e.name, type: ItemType.forURL(stored, isDirectory: e.isFolder),
                           created: e.deletedAt, modified: e.deletedAt, size: Int64(size),
                           childCount: e.isFolder ? FileService.list(stored).count : nil,
                           meta: lib.store.metadata.meta(for: e.id))
    }
}

/// Tag chips with remove buttons, an add field (↩ adds, comma separates) and suggestions from other items.
struct TagEditor: View {
    let tags: [String]
    let suggestions: [String]
    let onChange: ([String]) -> Void
    @State private var draft = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(tags, id: \.self) { tag in
                        HStack(spacing: 3) {
                            Text("#" + tag).font(.ui(size: 12))
                            Button { onChange(tags.filter { $0 != tag }) } label: {
                                Image(systemName: "xmark").font(.ui(size: 8, weight: .bold))
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                            .accessibilityLabel(L("Remove tag \(tag)", zh: "移除标签 \(tag)"))
                        }
                        .padding(.leading, 8).padding(.trailing, 6)
                        .frame(height: 22)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                    }
                }
            }
            HStack(spacing: 6) {
                TextField(L("Add tag, ↩ to confirm", zh: "添加标签，↩ 确认"), text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.ui(size: 12))
                    .onSubmit(commit)
                let rest = suggestions.filter { s in !tags.contains { $0.lowercased() == s.lowercased() } }
                if !rest.isEmpty {
                    Menu {
                        ForEach(rest.prefix(20), id: \.self) { s in Button("#" + s) { onChange(tags + [s]) } }
                    } label: { Image(systemName: "tag") }
                    .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                    .help(L("Existing Tags", zh: "已有标签"))
                }
            }
            Text(L("Tags are stored in Space metadata and do not modify files; type #tag in ⌘F to filter", zh: "标签只写入空间元数据，不修改文件；⌘F 输入 #标签 可筛选"))
                .font(.ui(size: 11)).foregroundStyle(.tertiary)
        }
    }

    private func commit() {
        let parts = draft.split(whereSeparator: { $0 == "," || $0 == "，" }).map(String.init)
        draft = ""
        guard !parts.isEmpty else { return }
        onChange(tags + parts)
    }
}

/// Wrapping row layout for chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        let h = rows.map(\.height).reduce(0, +) + spacing * CGFloat(max(rows.count - 1, 0))
        let w = rows.map(\.width).max() ?? 0
        return CGSize(width: proposal.width ?? w, height: h)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var y = bounds.minY
        for row in arrange(width: bounds.width, subviews: subviews) {
            var x = bounds.minX
            for i in row.indices {
                let size = subviews[i].sizeThatFits(.unspecified)
                subviews[i].place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += row.height + spacing
        }
    }

    private struct Row { var indices: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    private func arrange(width: CGFloat, subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var cur = Row()
        for (i, v) in subviews.enumerated() {
            let size = v.sizeThatFits(.unspecified)
            let next = cur.indices.isEmpty ? size.width : cur.width + spacing + size.width
            if next > width && !cur.indices.isEmpty { rows.append(cur); cur = Row() }
            cur.width = cur.indices.isEmpty ? size.width : cur.width + spacing + size.width
            cur.height = max(cur.height, size.height)
            cur.indices.append(i)
        }
        if !cur.indices.isEmpty { rows.append(cur) }
        return rows
    }
}
