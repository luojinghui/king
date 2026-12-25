import SwiftUI
import FileOneCore

/// The single 52 pt toolbar row (spec 01 §2): window controls, sidebar, back / forward,
/// breadcrumb, context actions, inspector. The left side says where you are; the right side
/// what you can do.
struct ToolbarView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    @Environment(\.kingColors) private var kingColors
    let layout: ShellLayout
    let showsKeyboardFocus: Bool

    var body: some View {
        HStack(spacing: 2) {
            // Traffic lights sit here; in native full screen they are hidden.
            Spacer().frame(width: workspace.isNativeFullScreen ? 8 : LayoutMetrics.trafficLightsWidth)
            ToolbarButton(symbol: "sidebar.left", help: layout.showSidebar ? L("Hide Sidebar ⌘\\", zh: "隐藏左栏 ⌘\\") : L("Show Sidebar ⌘\\", zh: "显示左栏 ⌘\\")) {
                workspace.toggleSidebar(fits: layout.sidebarFits)
            }
            // macOS can give the first button focus at launch, before any keyboard navigation.
            .focusEffectDisabled(!showsKeyboardFocus)
            .padding(.trailing, 4)
            ToolbarButton(symbol: "chevron.left", help: L("Back ⌘[", zh: "后退 ⌘["), disabled: !workspace.canGoBackInContext) {
                workspace.goBackInContext()
            }
            ToolbarButton(symbol: "chevron.right", help: L("Forward ⌘]", zh: "前进 ⌘]"), disabled: !workspace.canGoForwardInContext) {
                workspace.goForwardInContext()
            }
            if let page = workspace.currentBrowsePage {
                BrowseAddressBar(page: page)
                    .id(page.id)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity)
                    .layoutPriority(-1)
            } else {
                BreadcrumbBar(workspace: workspace)
                    .padding(.leading, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .layoutPriority(-1)
            }
            ContextActions(workspace: workspace)
                .fixedSize()
            AIToolbarButton(assistant: AIAssistant.shared)
                .padding(.leading, 8)
            Rectangle()
                .fill(Color.primary.opacity(0.14))
                .frame(width: 1, height: 18)
                .padding(.horizontal, 10)
                .accessibilityHidden(true)
            ToolbarButton(symbol: "sidebar.right", help: L("Inspector ⌥⌘I", zh: "检查器 ⌥⌘I"), isOn: layout.showInspector) {
                workspace.toggleInspector()
            }
        }
        .padding(.trailing, 12)
        .frame(height: LayoutMetrics.toolbarHeight)
        .background {
            ZStack {
                kingColors.toolbar.chromeSurface()
                WindowDragArea()
            }
        }
        .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
    }
}

/// Right-hand action group; contents follow the table in spec 01 §2.
struct ContextActions: View {
    @Bindable var workspace: Workspace

    var body: some View {
        HStack(spacing: 10) {
            switch workspace.location {
            case .folder(let url):
                galleryControls
                newMenu(in: url)
            case .smart(.trash):
                ToolbarButton(symbol: "trash", title: L("Empty Trash", zh: "清空回收站"), help: L("Empty Trash", zh: "清空回收站"), kind: .soft,
                              disabled: workspace.libraryRoot.trashCount == 0) { workspace.emptyLibraryTrash() }
            case .smart:
                galleryControls
                newMenu(in: workspace.newItemFolder)
            case .document:
                if workspace.projectOfOpenDocument != nil {
                    ToolbarButton(symbol: "rectangle.compress.vertical", title: L("Back to Project", zh: "还原到项目"), help: L("Return to the project view, keeping the folder and selected file.", zh: "回到项目视图，保留目录和选中的文件"),
                                  kind: .soft) { workspace.restoreToProject() }
                }
                if let s = workspace.active { documentActions(s, allowsFocus: true) }
            case .project(let id, let sel):
                projectActions(ProjectModels.shared.model(id, workspace: workspace), selection: sel)
            case .browse(let id):
                if let page = workspace.browser.page(id) { BrowseActions(workspace: workspace, page: page) }
            case .agent, .agents:
                EmptyView()
            }
        }
    }

    /// Project file actions (spec 03 §2.3): 编辑 and 全屏查看 (same as for documents) stay visible; everything
    /// else (铺满窗口查看 · 复制路径 · 导出为 PDF · 引用到画板 · 复制到文库 · Finder / 默认应用) lives in one ⋯ menu.
    @ViewBuilder
    private func projectActions(_ m: ProjectModel, selection: URL?) -> some View {
        let rel = m.rel(for: selection) ?? ""
        let item = m.item(for: rel)
        let session = item.map { !$0.isFolder } ?? false ? workspace.active : nil
        let nothingPicked = rel.isEmpty && m.checked.isEmpty
        if let s = session, s.isManualEditing || s.mediaEditor != nil {
            documentActions(s, allowsFocus: false)
        } else {
            if let s = session { documentActions(s, allowsFocus: true) }
            ToolbarMenu(symbol: "ellipsis.circle", help: L("More Actions", zh: "更多操作")) {
                if let item, !item.isFolder {
                    Button { workspace.expandProjectFile(item.url) } label: {
                        Label(L("Fill Window", zh: "铺满窗口查看"), systemImage: "rectangle.expand.vertical")
                    }
                    Divider()
                }
                if let item {
                    Button { FileService.copyPath(item.url) } label: { Label(L("Copy Path", zh: "复制路径"), systemImage: "doc.on.doc") }
                    Button { FileService.revealInFinder(item.url) } label: { Label(L("Show in Finder", zh: "在 Finder 中显示"), systemImage: "folder") }
                    if !item.isFolder {
                        Button { FileService.openWithDefaultApp(item.url) } label: {
                            Label(L("Open with Default App", zh: "用默认应用打开"), systemImage: "arrow.up.forward.app")
                        }
                        ExportPDFMenuItem(workspace: workspace, url: item.url, showsIcon: true)
                    }
                    Divider()
                }
                Button { m.requestBoard(selection: selection) } label: {
                    Label(L("Reference on Board…", zh: "引用到画板…"), systemImage: "rectangle.on.rectangle")
                }
                .disabled(nothingPicked)
                Button { m.requestCopy(selection: selection) } label: {
                    Label(L("Copy to Space…", zh: "复制到空间…"), systemImage: "square.and.arrow.down")
                }
                .disabled(nothingPicked)
            }
        }
    }

    @ViewBuilder
    private func documentActions(_ s: DocumentSession, allowsFocus: Bool) -> some View {
        if let editor = s.mediaEditor {
            ToolbarButton(title: L("Cancel", zh: "取消"), help: L("Discard changes and return to viewing", zh: "放弃修改并返回查看"), kind: .text) { workspace.cancelMediaEditing(s) }
            ToolbarButton(symbol: "checkmark", title: L("Save…", zh: "保存…"), help: L("Choose a format, overwrite the original, or save as a new file ⌘S", zh: "选择格式，覆盖原文件或另存为新文件 ⌘S"), kind: .primary,
                          disabled: editor.content == nil) {
                workspace.requestMediaSave(s)
            }
        } else if s.isManualEditing {
            if s.kind == .html { htmlModeSwitch(s) }
            if s.showsAutosaveNotice {
                Label(L("Autosaved", zh: "已自动保存"), systemImage: "checkmark.circle")
                    .font(.ui(size: 12))
                    .foregroundStyle(.secondary)
                    .padding(.trailing, 4)
                    .transition(.opacity)
            }
            ToolbarButton(title: L("Cancel", zh: "取消"), help: L("Discard changes and return to viewing", zh: "放弃修改并返回查看"), kind: .text) { workspace.cancelEditing(s) }
            ToolbarButton(symbol: "checkmark", title: L("Done", zh: "完成"), help: L("Save and Finish ⌘↩", zh: "保存并完成 ⌘↩"), kind: .primary) {
                workspace.completeEditing(s)
            }
        } else {
            if (s.canEdit && !s.isLive) || s.canEditMedia {
                ToolbarButton(symbol: EditPencilIcon.symbol, help: L("Edit ⌘E", zh: "编辑 ⌘E")) { workspace.beginEditing(s) }
            }
            if allowsFocus {
                ToolbarButton(symbol: "arrow.up.left.and.arrow.down.right",
                              help: AppSettings.shared.focusUsesNativeFullScreen ? L("Full Screen ⌃⌘F", zh: "全屏查看 ⌃⌘F") : L("Focus View ⌃⌘F", zh: "聚焦查看 ⌃⌘F")) {
                    workspace.enterFocusMode()
                }
            }
        }
    }

    /// HTML editing: 可视化 (click-to-edit on the page) · 源码 (code editor with preview).
    private func htmlModeSwitch(_ s: DocumentSession) -> some View {
        HStack(spacing: 0) {
            htmlModeSegment(s, source: false, title: L("Visual", zh: "可视化"), help: L("Edit text directly on the page", zh: "在页面上直接编辑文字"))
            htmlModeSegment(s, source: true, title: L("Source", zh: "源码"), help: L("Edit HTML Source", zh: "编辑 HTML 源码"))
        }
        .padding(2)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.trailing, 4)
    }

    private func htmlModeSegment(_ s: DocumentSession, source: Bool, title: String, help: String) -> some View {
        let on = s.htmlSourceMode == source
        return Button { workspace.setHTMLSourceMode(source, for: s) } label: {
            Text(title)
                .font(.ui(size: 12))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .padding(.horizontal, 9)
                .frame(height: 24)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.raisedBackground)
                            .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTip(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var galleryControls: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                segment(.grid, symbol: "square.grid.2x2", help: L("Cards", zh: "卡片"))
                segment(.list, symbol: "list.bullet", help: L("List", zh: "列表"))
            }
            .padding(2)
            .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            ToolbarMenu(symbol: "arrow.up.arrow.down", help: L("Sort", zh: "排序")) {
                Picker(L("Sort By", zh: "排序方式"), selection: $workspace.gallerySort) {
                    ForEach(GallerySort.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                Divider()
                Toggle(L("Pinned Items Always First", zh: "置顶项始终在前"), isOn: $workspace.pinnedFirst)
            }
        }
    }

    private func segment(_ layout: GalleryLayout, symbol: String, help: String) -> some View {
        let on = workspace.galleryLayout == layout
        return Button { workspace.galleryLayout = layout } label: {
            Image(systemName: symbol)
                .font(.ui(size: 12.5))
                .foregroundStyle(on ? Color.primary : Color.secondary)
                .frame(width: 26, height: 24)
                .background {
                    if on {
                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                            .fill(Color.raisedBackground)
                            .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hoverTip(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private func newMenu(in folder: URL) -> some View {
        ToolbarMenu(symbol: "plus", title: L("New", zh: "新建"), trailingSymbol: "chevron.down", help: L("New", zh: "新建"), kind: .primary) {
            NewItemMenuItems(workspace: workspace, folder: folder)
        }
    }
}

/// 「新建」 entries shared by the toolbar, the sidebar ＋ buttons and context menus.
struct NewItemMenuItems: View {
    let workspace: Workspace
    let folder: URL

    var body: some View {
        Section(L("New in “\(workspace.folderTitle(folder))”", zh: "新建到「\(workspace.folderTitle(folder))」")) {
            Button { workspace.newDocumentNow(.markdown, in: folder) } label: { Label(L("MD Document", zh: "MD 文档"), systemImage: "doc.richtext") }
            Button { workspace.newDocumentNow(.txt, in: folder) } label: { Label(L("Text Document", zh: "文本文档"), systemImage: "doc.plaintext") }
            Button { workspace.newItem(.document, in: folder) } label: { Label(L("Other Document…", zh: "其他文档…"), systemImage: "doc.badge.plus") }
            Button { workspace.newItem(.canvas, in: folder) } label: { Label(L("Canvas…", zh: "无限画板…"), systemImage: "square.on.square.dashed") }
            Button { workspace.newItem(.folder, in: folder) } label: { Label(L("Folder", zh: "文件夹"), systemImage: "folder") }
        }
        Divider()
        Button { workspace.importWithPanel(into: folder) } label: { Label(L("Import Files…", zh: "导入文件…"), systemImage: "square.and.arrow.down") }
        Button { workspace.copyFromProjectGuide() } label: { Label(L("Copy from Project…", zh: "从项目复制…"), systemImage: "shippingbox") }
    }
}
