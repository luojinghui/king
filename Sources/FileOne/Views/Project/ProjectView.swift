import SwiftUI
import KingServices
import FileOneCore

/// Project view (spec 03 §2): header, resizable outline (default 300 pt) and preview. Selecting changes
/// `Location.project.selection` without history.
struct ProjectView: View {
    @Bindable var workspace: Workspace
    let project: Project
    let selection: URL?
    @AppStorage("king.project.outlineWidth") private var outlineWidth: Double = 300

    static let outlineWidthRange: ClosedRange<CGFloat> = 220...640
    /// Room always left for the preview when the outline is dragged wide.
    private static let minPreviewWidth: CGFloat = 360

    var body: some View {
        @Bindable var m = ProjectModels.shared.model(project.id, workspace: workspace)
        Group {
            switch m.access {
            case .available?:
                content(m)
            case .missing?:
                MessageView(symbol: "exclamationmark.triangle", title: L("Couldn’t find “\(project.name)”", zh: "找不到“\(project.name)”"),
                            message: L("Project folder \(ProjectStyle.abbreviated(project.path)) was moved or deleted.", zh: "项目目录 \(ProjectStyle.abbreviated(project.path)) 已被移动或删除。")) {
                    Button(L("Relocate…", zh: "重新定位…")) { ProjectActions.reauthorize(project, workspace: workspace) }
                    Button(L("Remove Project", zh: "移除项目"), role: .destructive) { workspace.removeProject(project.id) }
                }
            case .unauthorized?:
                MessageView(symbol: "lock", title: L("Reauthorization required", zh: "需要重新授权"),
                            message: L("King can’t access \(ProjectStyle.abbreviated(project.path)). Choose the folder again to restore access.", zh: "King 无法访问 \(ProjectStyle.abbreviated(project.path))。重新选择该文件夹以恢复访问。")) {
                    Button(L("Reauthorize", zh: "重新授权")) { ProjectActions.reauthorize(project, workspace: workspace) }
                    Button(L("Remove Project", zh: "移除项目"), role: .destructive) { workspace.removeProject(project.id) }
                }
            case nil:
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: project.id) {
            m.load()
        }
        .onDisappear {
            m.git.deactivate()
        }
        .sheet(item: Bindable(m.git).pendingSwitch) { p in
            SwitchBranchDialog(workspace: workspace, git: m.git, pending: p)
        }
        .sheet(item: $m.copyRequest) { req in
            ProjectCopyDialog(workspace: workspace, model: m, project: project, items: req.items)
        }
        .sheet(item: $m.boardRequest) { req in
            ProjectBoardDialog(workspace: workspace, model: m, project: project, items: req.items)
        }
    }

    private func content(_ m: ProjectModel) -> some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                let range = outlineRange(available: geo.size.width)
                let width = min(max(CGFloat(outlineWidth), range.lowerBound), range.upperBound)
                HStack(spacing: 0) {
                    if m.outlineCollapsed {
                        CollapsedOutlineRail(model: m)
                        Rectangle().fill(Color.chromeLine).frame(width: 1)
                    } else {
                        ProjectOutlinePanel(workspace: workspace, model: m, selection: selection)
                            .frame(width: width)
                        ColumnDivider(label: L("Outline width", zh: "目录大纲宽度"), currentWidth: width, range: range) {
                            outlineWidth = Double($0)
                        }
                    }
                    ProjectPreviewPanel(workspace: workspace, model: m, project: project, selection: selection)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .overlay(alignment: .bottom) {
                if !m.checked.isEmpty {
                    ProjectMultiSelectBar(model: m, selection: selection)
                        .padding(.bottom, 22)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .overlay(alignment: .top) {
                if let t = m.toast { ProjectToastView(toast: t) { m.toast = nil }.padding(.top, 12) }
            }
            .animation(.easeOut(duration: 0.18), value: m.checked.isEmpty)
        }
        .background { shortcuts(m) }
    }

    /// Outline width limits, with the upper bound shrunk so the preview keeps `minPreviewWidth`.
    private func outlineRange(available: CGFloat) -> ClosedRange<CGFloat> {
        let r = Self.outlineWidthRange
        let upper = min(r.upperBound, max(r.lowerBound, available - Self.minPreviewWidth - 1))
        return r.lowerBound...upper
    }

    /// ⌥⌘L, ⌥⌘0 and esc (clear checks) while the project is on screen.
    private func shortcuts(_ m: ProjectModel) -> some View {
        Group {
            Button(L("Reveal Current File", zh: "聚焦当前文件")) { m.focus(on: selection) }
                .keyboardShortcut("l", modifiers: [.command, .option])
            Button(L("Collapse outline", zh: "收起目录大纲")) { m.toggleOutline() }
                .keyboardShortcut("0", modifiers: [.command, .option])
            if m.git.isRepo {
                Button(L("Files", zh: "文件")) { m.setOutlineMode(.files, selection: selection) }.keyboardShortcut("1", modifiers: [.command, .option])
                Button(L("Changes", zh: "变更")) { m.setOutlineMode(.changes, selection: selection) }.keyboardShortcut("2", modifiers: [.command, .option])
            }
            if !m.checked.isEmpty {
                Button(L("Clear checks", zh: "清除勾选")) { m.checked = [] }.keyboardShortcut(.cancelAction)
            }
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }
}

// MARK: Collapsed outline

/// Narrow rail left when the outline is collapsed: the way back.
private struct CollapsedOutlineRail: View {
    let model: ProjectModel

    var body: some View {
        VStack {
            ToolbarButton(symbol: "sidebar.left", help: L("Show outline ⌥⌘0", zh: "展开目录大纲 ⌥⌘0")) { model.setOutlineCollapsed(false) }
                .padding(.top, 8)
            Spacer()
        }
        .frame(width: 40)
        .frame(maxHeight: .infinity)
        .background(Color.sidebarBackground.opacity(0.55))
    }
}

struct ProjectBadge: View {
    let text: String
    var tint: Color?

    var body: some View {
        Text(text)
            .font(.ui(size: 10.5, weight: .medium))
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, 6)
            .frame(height: 18)
            .background((tint ?? .primary).opacity(tint == nil ? 0.06 : 0.12), in: RoundedRectangle(cornerRadius: 5))
            .fixedSize()
    }
}

// MARK: Multi-select bar and toast

private struct ProjectMultiSelectBar: View {
    let model: ProjectModel
    let selection: URL?
    @AppStorage("king.project.outlineWidth") private var outlineWidth: Double = 300

    static let outlineWidthRange: ClosedRange<CGFloat> = 220...640
    /// Room always left for the preview when the outline is dragged wide.
    private static let minPreviewWidth: CGFloat = 360

    var body: some View {
        HStack(spacing: 10) {
            Text(L("\(model.checked.count) selected", zh: "已选 \(model.checked.count) 项")).font(.ui(size: 13, weight: .medium))
            barButton(L("Copy to Space", zh: "复制到空间"), symbol: "square.and.arrow.down") { model.requestCopy(selection: selection) }
            barButton(L("Reference on Board", zh: "引用到画板"), symbol: "rectangle.on.rectangle") { model.requestBoard(selection: selection) }
            Button { model.checked = [] } label: {
                Image(systemName: "xmark").font(.ui(size: 11, weight: .semibold)).frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .hoverTip(L("Clear checks esc", zh: "清除勾选 esc"))
            .accessibilityLabel(L("Clear checks", zh: "清除勾选"))
        }
        .foregroundStyle(.white)
        .padding(.leading, 16)
        .padding(.trailing, 8)
        .frame(height: 42)
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.25), radius: 12, y: 4)
    }

    private func barButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.ui(size: 12.5))
                .padding(.horizontal, 9)
                .frame(height: 26)
                .background(Color.white.opacity(0.12), in: RoundedRectangle(cornerRadius: 7))
        }
        .buttonStyle(.plain)
    }
}

private struct ProjectToastView: View {
    let toast: ProjectToast
    let dismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(toast.text).font(.ui(size: 12.5))
            if let title = toast.actionTitle, let action = toast.action {
                Button(title) { action(); dismiss() }
                    .buttonStyle(.plain)
                    .font(.ui(size: 12.5, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 34)
        .floatingSurface(Capsule(), stroke: 0, shadow: 0.15, radius: 8, y: 2)
    }
}
