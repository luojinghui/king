import SwiftUI
import FileOneCore

/// Right column (spec 01 §4). One page per context; later tracks add board (图层 | 属性),
/// gallery selection, project and trash pages by extending the switch.
struct InspectorView: View {
    @Bindable var workspace: Workspace

    var body: some View {
        Group {
            switch workspace.location {
            case .document:
                if let session = workspace.active, isBoardFile(session.url) {
                    BoardInspector(workspace: workspace, session: session)
                } else if let session = workspace.active {
                    DocumentInspector(workspace: workspace, session: session)
                }
            case .folder, .smart:
                LibraryInspector(workspace: workspace)
            case .project(let id, _):
                if let record = workspace.project(id) { ProjectInspectorPage(workspace: workspace, project: record) }
            case .browse(let id):
                if let page = workspace.browser.page(id) { BrowseInspector(workspace: workspace, page: page) }
            case .agent(let id?):
                if let c = AIAssistant.shared.conversation(id) { AgentInspector(workspace: workspace, conversation: c) }
            case .agent(nil), .agents:
                EmptyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

// MARK: Building blocks

struct InspectorHeading: View {
    let title: String
    var top: CGFloat = 18
    init(_ title: String, top: CGFloat = 18) { self.title = title; self.top = top }

    var body: some View {
        Text(title)
            .font(.ui(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.top, top)
            .padding(.bottom, 8)
            .accessibilityAddTraits(.isHeader)
    }
}

struct InspectorStat: View {
    let value: Int
    let label: String

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(value)").font(.ui(size: 20))
            Text(label).font(.ui(size: 11)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(Color.contentBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.chromeLine))
        .accessibilityElement(children: .combine)
    }
}

struct InspectorInfoRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 12)
            Text(value).multilineTextAlignment(.trailing).textSelection(.enabled)
        }
        .font(.ui(size: 12))
        .padding(.vertical, 3)
    }
}

/// Path box with icon actions (复制路径 · 在 Finder 中显示) in the heading row.
struct InspectorLocation: View {
    let url: URL
    var title = "位置"
    /// Drops the heading's top gap when a divider already separates the section.
    var compact = false

    var body: some View {
        HStack(alignment: .lastTextBaseline, spacing: 2) {
            InspectorHeading(title, top: compact ? 0 : 18)
            Spacer(minLength: 0)
            inspectorIconButton("复制路径", symbol: "doc.on.doc") { FileService.copyPath(url) }
            inspectorIconButton("在 Finder 中显示", symbol: "folder") { FileService.revealInFinder(url) }
        }
        .padding(.bottom, -4)
        Text(AppSettings.displayPath(url))
            .font(.ui(size: 11.5, design: .monospaced))
            .foregroundStyle(.secondary)
            .lineLimit(3)
            .truncationMode(.middle)
            .textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}

/// Small borderless icon button with a tooltip, for inspector heading rows.
func inspectorIconButton(_ help: String, symbol: String, action: @escaping () -> Void) -> some View {
    Button(action: action) {
        ToolbarLabel(symbol: symbol, height: 24)
    }
    .buttonStyle(.plain)
    .hoverTip(help)
    .accessibilityLabel(help)
}

func inspectorButton(_ title: String, symbol: String, kind: ToolbarLabel.Kind = .soft,
                     action: @escaping () -> Void) -> some View {
    Button(action: action) {
        ToolbarLabel(symbol: symbol, title: title, kind: kind, expands: true)
    }
    .buttonStyle(.plain)
}

/// Kind name shown in inspectors.
func kindTitle(_ kind: FileKind) -> String {
    switch kind {
    case .markdown: return "Markdown 文档"
    case .html: return "HTML 页面"
    case .json: return "JSON"
    case .code(let lang): return "代码 · \(lang.rawValue)"
    case .text: return "纯文本"
    case .image: return "图片"
    case .pdf: return "PDF"
    case .media: return "音视频"
    case .document: return "文稿"
    case .binary: return "其他文件"
    }
}

let inspectorDateFormat = Date.FormatStyle(date: .numeric, time: .shortened)

// MARK: Pages

/// Folder without a selection: name, metadata location, counts, location, tips.
struct FolderInspector: View {
    let workspace: Workspace
    let folder: URL

    var body: some View {
        let library = workspace.libraryRoot
        let _ = library.version
        let children = library.contains(folder) ? library.children(of: folder) : FileService.list(folder).map(\.url)
        let kinds = children.map { FileService.isDirectory($0) ? nil : FileKind.forURL($0) }
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeading("当前目录").padding(.top, -2)
            Text(folder.path == library.rootURL.path ? "空间" : folder.lastPathComponent)
                .font(.ui(size: 20))
            if library.contains(folder) {
                Text("元数据存于 \(AppSettings.displayPath(library.rootURL))/.king/meta.json")
                    .font(.ui(size: 11.5))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 4)
            }
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                GridRow {
                    InspectorStat(value: kinds.filter { $0 == nil }.count, label: "文件夹")
                    InspectorStat(value: kinds.filter { $0?.isText == true || $0 == .pdf || $0 == .document }.count,
                                  label: "文档")
                }
                GridRow {
                    InspectorStat(value: kinds.filter { $0 == .image }.count, label: "图片")
                    InspectorStat(value: children.filter { ["kcanvas", "kflow"].contains($0.pathExtension) }.count,
                                  label: "画板")
                }
            }
            .padding(.top, 14)
            InspectorLocation(url: folder)
            InspectorHeading("提示")
            Text("单击选中 · 双击打开 · 空格预览 · ⌘F 筛选\n从 Finder 拖入文件到画廊、文件夹卡片或左栏目录即可导入")
                .font(.ui(size: 12))
                .foregroundStyle(.tertiary)
                .lineSpacing(4)
        }
        .padding(16)
    }
}

/// A selected item in a folder or smart view.
struct ItemInspector: View {
    let workspace: Workspace
    let url: URL

    var body: some View {
        let isFolder = FileService.isDirectory(url)
        let attrs = FileService.attributes(url)
        VStack(alignment: .leading, spacing: 0) {
            Image(systemName: isFolder ? "folder.fill" : FileKind.forURL(url).symbolName)
                .font(.ui(size: 54, weight: .light))
                .foregroundStyle(isFolder ? Color.accentColor.opacity(0.7) : .secondary)
                .frame(maxWidth: .infinity, minHeight: 150)
                .background(Color.contentBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.chromeLine))
            Text(url.lastPathComponent)
                .font(.ui(size: 15, weight: .semibold))
                .padding(.top, 14)
            HStack(spacing: 8) {
                inspectorButton("打开", symbol: "arrow.up.right", kind: .primary) { workspace.open(url) }
            }
            .padding(.top, 12)
            InspectorHeading("信息")
            InspectorInfoRow(label: "类型", value: isFolder ? "文件夹" : kindTitle(FileKind.forURL(url)))
            if !isFolder, let size = attrs?.size {
                InspectorInfoRow(label: "大小", value: ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
            }
            if let date = attrs?.date { InspectorInfoRow(label: "修改时间", value: date.formatted(inspectorDateFormat)) }
            InspectorLocation(url: url)
        }
        .padding(16)
    }
}

struct SmartInspector: View {
    let view: SmartView

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeading(view == .trash ? "回收站" : "智能视图").padding(.top, -2)
            Text(view == .trash
                 ? "删除的文件会先进入回收站，可恢复到原位置。设置中可调整自动清除时间。"
                 : "「最近」与「置顶」跨目录聚合文件，不改变它们在磁盘上的位置。")
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
                .lineSpacing(4)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

