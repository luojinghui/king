import SwiftUI
import KingServices

/// Board page of the inspector (spec 06 §4): 「图层 | 属性」 driven by board.js `ui.state`.
struct BoardInspector: View {
    @Bindable var workspace: Workspace
    let session: DocumentSession
    @State private var controller: BoardController?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorSegments(selection: Binding(get: { workspace.inspectorTab == .properties ? .properties : .layers },
                                                 set: { workspace.inspectorTab = $0 }),
                              items: [(InspectorTab.layers, "图层"), (.properties, "属性")])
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
            Text("画板是空的").font(.ui(size: 12)).foregroundStyle(.tertiary)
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
                Text("\(s.nodes) 个节点 · \(s.edges) 条连线 · \(s.refs) 个引用")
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
                    InspectorInfoRow(label: "画笔", value: string("brush") == "marker" ? "荧光笔" : "钢笔")
                    InspectorInfoRow(label: "粗细", value: "\(Int(width)) pt")
                    InspectorInfoRow(label: "透明度", value: "\(Int((opacity * 100).rounded()))%")
                }
                if let key = Self.textKey(kind) {
                    TextField("标题", text: $text)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { controller.update(id, [key: .string(text)]) }
                        .onAppear { text = string(key) ?? "" }
                        .onChange(of: id) { text = string(key) ?? "" }
                }
                if kind == "frame", let n = controller.members {
                    InspectorInfoRow(label: "成员", value: "\(n) 个节点").padding(.top, 8)
                    inspectorButton("适应内容", symbol: "arrow.down.right.and.arrow.up.left") { controller.command("fitFrame") }
                        .disabled(n == 0)
                        .help("把分组缩放到刚好包住组内节点")
                        .padding(.top, 8)
                }
                if let colors = Self.colors(kind) {
                    InspectorHeading("颜色")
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
                    InspectorHeading("布局")
                    Picker("", selection: Binding(get: { string("dir") ?? "right" },
                                                  set: { controller.update(id, ["dir": .string($0)]) })) {
                        Text("向右").tag("right"); Text("向下").tag("down"); Text("大纲").tag("outline")
                    }
                    .pickerStyle(.segmented).labelsHidden()
                }
                if kind == "card" || kind == "html", let ref = selectedRef {
                    BoardRefDetails(controller: controller, ref: ref)
                }
            } else if controller.selection.count > 1 {
                Text("已选择 \(controller.selection.count) 个对象")
                    .font(.ui(size: 12)).foregroundStyle(.tertiary)
            } else {
                BoardOverview(controller: controller)
            }
        }
    }

    static func kindName(_ k: String) -> String {
        ["ink": "笔迹", "frame": "分组框", "idea": "想法", "text": "文本", "sticky": "便签", "card": "文件卡片", "html": "网页嵌入",
         "mind": "思维导图", "flow": "流程图（旧版）", "seq": "时序图", "shape": "图形", "todo": "待办清单"][k] ?? k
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
            InspectorHeading("画板").padding(.top, -2)
            if let s = controller.stats {
                Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                    GridRow {
                        InspectorStat(value: s.nodes, label: "节点")
                        InspectorStat(value: s.edges, label: "连线")
                    }
                    GridRow {
                        InspectorStat(value: s.groups, label: "分组 / 图解")
                        InspectorStat(value: s.refs, label: "引用文件")
                    }
                }
            }
            InspectorHeading("引用的文件")
            if controller.refs.isEmpty {
                Text("还没有引用文件。点工具坞的「引入文件」，或从 Finder 拖入。")
                    .font(.ui(size: 12)).foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(controller.refs, id: \.key) { ref in
                        BoardRefRow(ref: ref, card: controller.cards[ref.key]) { controller.openRef(ref) }
                    }
                }
            }
            InspectorHeading("提示")
            Text("拖拽空白处平移 · ⌘滚轮缩放\n双击卡片打开原文件 · ⇧拖拽框选\nF 分组 · S 便签 · T 文本 · L 连线")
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
                    Text(missing == "trashed" ? "回收站" : "缺失").font(.ui(size: 10)).foregroundStyle(.tertiary)
                } else if case .project = ref {
                    Text("项目")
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
                Text("项目 · \(project)").font(.ui(size: 11.5)).foregroundStyle(.secondary).padding(.top, 4)
            }
            if let missing = card?.missing {
                Text(missing == "trashed" ? "原文件已在回收站" : "找不到原文件")
                    .font(.ui(size: 12)).foregroundStyle(.secondary).padding(.top, 8)
                HStack(spacing: 8) {
                    if missing == "trashed" {
                        inspectorButton("恢复", symbol: "arrow.uturn.backward", kind: .primary) {
                            Task { await controller.refAction("restore", on: ref) }
                        }
                    } else {
                        inspectorButton("重新定位…", symbol: "scope", kind: .primary) {
                            Task { await controller.refAction("relocate", on: ref) }
                        }
                    }
                    inspectorButton("移除引用", symbol: "minus.circle") { controller.command("delete") }
                }
                .padding(.top, 10)
            } else if let url {
                HStack(spacing: 8) {
                    inspectorButton("打开原文件", symbol: "arrow.up.right", kind: .primary) { controller.openRef(ref) }
                    if case .project = ref {
                        inspectorButton("复制到空间", symbol: "square.and.arrow.down") { controller.copyToLibrary(ref) }
                    }
                }
                .padding(.top, 12)
                InspectorHeading("信息")
                let isDir = FileService.isDirectory(url) && !FileService.isPackage(url)
                let type = item?.type ?? ItemType.forURL(url, isDirectory: isDir)
                InspectorInfoRow(label: "类型", value: type.title)
                if isDir {
                    InspectorInfoRow(label: "项数", value: "\(card?.childCount ?? item?.childCount ?? 0)")
                } else if let size = item?.size ?? FileService.attributes(url)?.size {
                    InspectorInfoRow(label: "大小", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
                }
                if let date = item?.modified ?? FileService.attributes(url)?.date {
                    InspectorInfoRow(label: "修改时间", value: date.formatted(inspectorDateFormat))
                }
                if let created = item?.created {
                    InspectorInfoRow(label: "创建时间", value: created.formatted(inspectorDateFormat))
                }
                InspectorLocation(url: url)
            }
        }
    }
}
