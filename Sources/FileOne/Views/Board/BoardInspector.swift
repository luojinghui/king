import SwiftUI
import KingServices
import FileOneCore

/// Board page of the inspector (spec 06 §4): 「图层 | 属性」 driven by board.js `ui.state`.
struct BoardInspector: View {
    @Bindable var workspace: Workspace
    let session: DocumentSession
    @State private var controller: BoardController?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorSegments(selection: Binding(get: { workspace.inspectorTab == .properties ? .properties : .layers },
                                                 set: { workspace.inspectorTab = $0 }),
                              items: [(InspectorTab.layers, L("Layers", zh: "图层")), (.properties, L("Properties", zh: "属性"))])
                .padding(.bottom, 12)
            if let c = controller ?? BoardController.existing(session.id) {
                if workspace.inspectorTab == .properties {
                    ScrollView { BoardProperties(controller: c) }
                } else {
                    BoardLayers(controller: c)
                }
            } else {
                Spacer()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .onAppear { controller = BoardController.existing(session.id) }
        .task(id: session.id) {
            // The board view may mount after the inspector.
            for _ in 0..<20 where controller == nil {
                controller = BoardController.existing(session.id)
                try? await Task.sleep(for: .milliseconds(150))
            }
        }
    }
}

private struct BoardLayers: View {
    let controller: BoardController

    var body: some View {
        if controller.layers.isEmpty {
            Text(L("This Board is empty", zh: "画板是空的")).font(.ui(size: 12)).foregroundStyle(.tertiary)
            Spacer()
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(controller.layers) { layer in
                        let selected = controller.selection.contains(layer.id)
                        Button { controller.select(layer.id) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: Self.symbol(layer.kind)).frame(width: 14).foregroundStyle(.secondary)
                                if layer.kind == "ink" {
                                    Circle().fill(Self.inkColor(layer.color)).frame(width: 8, height: 8)
                                }
                                Text(layer.label.isEmpty ? layer.kind : layer.label).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .font(.ui(size: 12))
                            .padding(.leading, CGFloat(layer.depth) * 14 + 6)
                            .padding(.vertical, 5)
                            .padding(.trailing, 6)
                            .background(selected ? Color.accentColor.opacity(0.15) : .clear,
                                        in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if let s = controller.stats {
                Text(L("\(s.nodes) nodes · \(s.edges) connectors · \(s.refs) references", zh: "\(s.nodes) 个节点 · \(s.edges) 条连线 · \(s.refs) 个引用"))
                    .font(.ui(size: 11)).foregroundStyle(.tertiary).padding(.top, 8)
            }
        }
    }

    static func inkColor(_ name: String?) -> Color {
        let colors = ["blue": "#366bfa", "violet": "#9054ed", "green": "#12a779",
                      "red": "#f24f50", "orange": "#ff922f", "yellow": "#ffce35", "pink": "#ed6baa"]
        guard let hex = colors[name ?? ""] else { return .primary }
        return Color(css: hex)
    }

    static func symbol(_ kind: String) -> String {
        switch kind {
        case "ink": return "pencil.tip"
        case "frame": return "rectangle.dashed"
        case "idea": return "lightbulb"
        case "text": return "textformat"
        case "sticky": return "note.text"
        case "card": return "doc"
        case "html": return "globe"
        case "mind": return "point.3.connected.trianglepath.dotted"
        case "flow": return "flowchart"
        case "seq": return "arrow.left.arrow.right"
        case "shape": return "square.on.circle"
        case "todo": return "checklist"
        default: return "square"
        }
    }
}

private struct BoardProperties: View {
    let controller: BoardController
    @State private var text = ""

    private var node: [String: JSONValue]? { controller.selected }
    private func string(_ key: String) -> String? { if case .string(let s)? = node?[key] { return s }; return nil }

    /// `ref` of the selected card / embed.
    private var selectedRef: FileRef? {
        guard let v = node?["ref"], let data = try? JSONEncoder().encode(v) else { return nil }
        return try? JSONDecoder().decode(FileRef.self, from: data)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let id = string("id"), let kind = string("k") {
                InspectorHeading(Self.kindName(kind)).padding(.top, -2)
                if kind == "ink", let width = node?["width"]?.doubleValue, let opacity = node?["opacity"]?.doubleValue {
                    InspectorInfoRow(label: L("Brush", zh: "画笔"), value: string("brush") == "marker" ? L("Highlighter", zh: "荧光笔") : L("Pen", zh: "钢笔"))
                    InspectorInfoRow(label: L("Thickness", zh: "粗细"), value: "\(Int(width)) pt")
                    InspectorInfoRow(label: L("Opacity", zh: "透明度"), value: "\(Int((opacity * 100).rounded()))%")
                }
                if let key = Self.textKey(kind) {
                    TextField(L("Title", zh: "标题"), text: $text)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { controller.update(id, [key: .string(text)]) }
                        .onAppear { text = string(key) ?? "" }
                        .onChange(of: id) { text = string(key) ?? "" }
                }
                if kind == "frame", let n = controller.members {
                    InspectorInfoRow(label: L("Members", zh: "成员"), value: L("\(n) nodes", zh: "\(n) 个节点")).padding(.top, 8)
                    inspectorButton(L("Fit Content", zh: "适应内容"), symbol: "arrow.down.right.and.arrow.up.left") { controller.command("fitFrame") }
                        .disabled(n == 0)
                        .help(L("Resize the group to tightly wrap its nodes.", zh: "把分组缩放到刚好包住组内节点"))
                        .padding(.top, 8)
                }
                if let colors = Self.colors(kind) {
                    InspectorHeading(L("Color", zh: "颜色"))
                    HStack(spacing: 8) {
                        ForEach(colors, id: \.self) { c in
                            Button { controller.update(id, ["color": .string(c)]) } label: {
                                Circle().fill(Color(css: Self.swatch(c)))
                                    .frame(width: 18, height: 18)
                                    .overlay(Circle().strokeBorder(Color.primary.opacity(string("color") == c ? 0.6 : 0.1), lineWidth: 2))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(c)
                        }
                    }
                }
                if kind == "mind" {
                    InspectorHeading(L("Layout", zh: "布局"))
                    Picker("", selection: Binding(get: { string("dir") ?? "right" },
                                                  set: { controller.update(id, ["dir": .string($0)]) })) {
                        Text(L("Right", zh: "向右")).tag("right"); Text(L("Down", zh: "向下")).tag("down"); Text(L("Outline", zh: "大纲")).tag("outline")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if kind == "card" || kind == "html", let ref = selectedRef {
                    BoardRefDetails(controller: controller, ref: ref)
                }
            } else if controller.selection.count > 1 {
                Text(L("\(controller.selection.count) objects selected", zh: "已选择 \(controller.selection.count) 个对象"))
                    .font(.ui(size: 12)).foregroundStyle(.tertiary)
            } else {
                BoardOverview(controller: controller)
            }
        }
    }

    static func kindName(_ k: String) -> String {
        ["ink": L("Ink", zh: "笔迹"), "frame": L("Frame", zh: "分组框"), "idea": L("Idea", zh: "想法"), "text": L("Text", zh: "文本"), "sticky": L("Sticky Note", zh: "便签"), "card": L("File Card", zh: "文件卡片"), "html": L("Web Embed", zh: "网页嵌入"),
         "mind": L("Mind Map", zh: "思维导图"), "flow": L("Flowchart (Legacy)", zh: "流程图（旧版）"), "seq": L("Sequence Diagram", zh: "时序图"), "shape": L("Shape", zh: "图形"), "todo": L("To-Do List", zh: "待办清单")][k] ?? k
    }

    static func textKey(_ k: String) -> String? {
        switch k {
        case "frame", "mind", "flow", "seq", "todo": return "title"
        case "idea", "text", "sticky", "shape": return "t"
        default: return nil
        }
    }

    static func colors(_ k: String) -> [String]? {
        switch k {
        case "sticky": return StickyColor.allCases.map(\.rawValue)
        case "frame", "mind", "flow", "seq", "todo", "shape": return Accent.allCases.map(\.rawValue)
        default: return nil
        }
    }

    static func swatch(_ c: String) -> String {
        let cat = ThemeService.shared.catalog
        if let a = Accent(rawValue: c), let hex = cat.color(for: a) { return hex }
        if let s = StickyColor(rawValue: c), let hex = cat.color(for: s) { return hex }
        return "#888"
    }
}

// MARK: Nothing selected: the board itself (spec 06 §4)

private struct BoardOverview: View {
    let controller: BoardController

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeading(L("Board", zh: "画板")).padding(.top, -2)
            if let s = controller.stats {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        InspectorStat(value: s.nodes, label: L("Nodes", zh: "节点"))
                        InspectorStat(value: s.edges, label: L("Connectors", zh: "连线"))
                    }
                    GridRow {
                        InspectorStat(value: s.groups, label: L("Groups / Diagrams", zh: "分组 / 图解"))
                        InspectorStat(value: s.refs, label: L("Referenced Files", zh: "引用文件"))
                    }
                }
            }
            InspectorHeading(L("Referenced Files", zh: "引用的文件"))
            if controller.refs.isEmpty {
                Text(L("No referenced files yet. Click Import Files in the tool dock, or drag from Finder.", zh: "还没有引用文件。点工具坞的「引入文件」，或从 Finder 拖入。"))
                    .font(.ui(size: 12)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(controller.refs, id: \.key) { ref in
                        BoardRefRow(ref: ref, card: controller.cards[ref.key]) { controller.openRef(ref) }
                    }
                }
            }
            InspectorHeading(L("Tips", zh: "提示"))
            Text(L("Drag empty space to pan · ⌘-scroll to zoom\nDouble-click a card to open the original file · ⇧-drag to select\nF group · S sticky · T text · L connector", zh: "拖拽空白处平移 · ⌘滚轮缩放\n双击卡片打开原文件 · ⇧拖拽框选\nF 分组 · S 便签 · T 文本 · L 连线"))
                .font(.ui(size: 12))
                .foregroundStyle(.tertiary)
                .lineSpacing(4)
        }
    }
}

private struct BoardRefRow: View {
    let ref: FileRef
    let card: CardData?
    let open: () -> Void

    var body: some View {
        let name = card?.name ?? (ref.path as NSString).lastPathComponent
        let type = ItemType(rawValue: card?.type ?? "") ?? ItemType.forFileName(name)
        Button(action: open) {
            HStack(spacing: 6) {
                Image(systemName: type.symbolName).frame(width: 14).foregroundStyle(.secondary)
                Text(name).lineLimit(1).truncationMode(.middle)
                    .foregroundStyle(card?.missing == nil ? .primary : .tertiary)
                Spacer(minLength: 4)
                if let missing = card?.missing {
                    Text(missing == "trashed" ? L("Trash", zh: "回收站") : L("Missing", zh: "缺失")).font(.ui(size: 10)).foregroundStyle(.tertiary)
                } else if case .project = ref {
                    Text(L("Project", zh: "项目"))
                        .font(.ui(size: 10, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5).padding(.vertical, 1)
                        .background(Color.hoverFill, in: Capsule())
                }
            }
            .font(.ui(size: 12))
            .frame(height: 24)
            .padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(ref.path)
    }
}

// MARK: Selected card / embed: the referenced file

private struct BoardRefDetails: View {
    let controller: BoardController
    let ref: FileRef

    var body: some View {
        let workspace = Workspace.shared
        let card = controller.cards[ref.key]
        let url = CardProvider.url(for: ref)
        let name = card?.name ?? (ref.path as NSString).lastPathComponent
        let item = url.flatMap { workspace.libraryRoot.contains($0) ? workspace.libraryRoot.item(at: $0) : nil }
        VStack(alignment: .leading, spacing: 0) {
            if let item {
                LibraryCard(workspace: workspace, item: item, height: 150, context: .preview)
                    .allowsHitTesting(false)
                    .padding(.top, 14)
            }
            Text(name)
                .font(.ui(size: 15, weight: .semibold))
                .lineLimit(2)
                .padding(.top, 14)
            if case .project = ref, let project = card?.projectName {
                Text(L("Project · \(project)", zh: "项目 · \(project)")).font(.ui(size: 11.5)).foregroundStyle(.secondary).padding(.top, 4)
            }
            if let missing = card?.missing {
                Text(missing == "trashed" ? L("Original file is in Trash", zh: "原文件已在回收站") : L("Original file not found", zh: "找不到原文件"))
                    .font(.ui(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                HStack(spacing: 8) {
                    if missing == "trashed" {
                        inspectorButton(L("Restore", zh: "恢复"), symbol: "arrow.uturn.backward", kind: .primary) {
                            Task { await controller.refAction("restore", on: ref) }
                        }
                    } else {
                        inspectorButton(L("Relocate…", zh: "重新定位…"), symbol: "scope", kind: .primary) {
                            Task { await controller.refAction("relocate", on: ref) }
                        }
                    }
                    inspectorButton(L("Remove Reference", zh: "移除引用"), symbol: "minus.circle") { controller.command("delete") }
                }
                .padding(.top, 10)
            } else if let url {
                HStack(spacing: 8) {
                    inspectorButton(L("Open Original", zh: "打开原文件"), symbol: "arrow.up.right", kind: .primary) { controller.openRef(ref) }
                    if case .project = ref {
                        inspectorButton(L("Copy to Space", zh: "复制到空间"), symbol: "square.and.arrow.down") { controller.copyToLibrary(ref) }
                    }
                }
                .padding(.top, 12)
                InspectorHeading(L("Info", zh: "信息"))
                let isDir = FileService.isDirectory(url) && !FileService.isPackage(url)
                let type = item?.type ?? ItemType.forURL(url, isDirectory: isDir)
                InspectorInfoRow(label: L("Type", zh: "类型"), value: type.title)
                if isDir {
                    InspectorInfoRow(label: L("Items", zh: "项数"), value: "\(card?.childCount ?? item?.childCount ?? 0)")
                } else if let size = item?.size ?? FileService.attributes(url)?.size {
                    InspectorInfoRow(label: L("Size", zh: "大小"), value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let date = item?.modified ?? FileService.attributes(url)?.date {
                    InspectorInfoRow(label: L("Date Modified", zh: "修改时间"), value: date.formatted(inspectorDateFormat))
                }
                if let created = item?.created {
                    InspectorInfoRow(label: L("Date Created", zh: "创建时间"), value: created.formatted(inspectorDateFormat))
                }
                InspectorLocation(url: url)
            }
        }
    }
}
