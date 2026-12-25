import SwiftUI
import KingServices
import FileOneCore

/// Sidebar row for a mounted project (spec 03 §1): colored icon, name, file count, ⋯ menu.
struct ProjectSidebarRow: View {
    let workspace: Workspace
    let project: Project

    var body: some View {
        let m = ProjectModels.shared.model(project.id, workspace: workspace)
        let warn = m.access != nil && !m.isAvailable
        let isOn: Bool = {
            if case .project(project.id, _) = workspace.location { return true }
            return false
        }()
        SidebarRow(isSelected: isOn) {
            workspace.go(.project(id: project.id, selection: nil))
        } content: { hovering in
            Image(systemName: warn ? "exclamationmark.triangle" : "shippingbox.fill")
                .font(.ui(size: 12.5))
                .foregroundStyle(warn ? Color.orange : project.accentColor)
                .frame(width: 18)
            Text(project.name)
                .font(.ui(size: 13.5))
                .foregroundStyle(warn ? .secondary : .primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if hovering {
                SidebarRowMenu(symbol: "ellipsis", help: L("More", zh: "更多")) { ProjectMenuItems(workspace: workspace, project: project, warn: warn) }
            } else if let n = m.fileCount {
                SidebarCount(n)
            }
        }
        .hoverTip(warn ? L("Can’t access \(project.path)", zh: "无法访问 \(project.path)") : ProjectStyle.abbreviated(project.path))
        .contextMenu { ProjectMenuItems(workspace: workspace, project: project, warn: warn) }
        .task(id: project.id) { m.load() }
    }
}

struct ProjectMenuItems: View {
    let workspace: Workspace
    let project: Project
    let warn: Bool

    var body: some View {
        Button(L("Rename…", zh: "重命名…")) { workspace.projectRenameTarget = project.id }
        Divider()
        Button(L("Refresh", zh: "刷新")) { ProjectModels.shared.model(project.id, workspace: workspace).refresh() }.disabled(warn)
        Button(L("Copy Path", zh: "复制路径")) { FileService.copyPath(project.rootURL) }
        Button(L("Show in Finder", zh: "在 Finder 中显示")) { FileService.revealInFinder(project.rootURL) }.disabled(warn)
        Menu(L("Change Color", zh: "更改颜色")) {
            ForEach(Accent.allCases, id: \.self) { a in
                Button { workspace.projects.update(project.id) { $0.color = a } } label: {
                    Label(ProjectStyle.accentName(a), systemImage: project.color == a ? "checkmark.circle.fill" : "circle.fill")
                }
            }
            Divider()
            Button(L("Auto", zh: "自动")) { workspace.projects.update(project.id) { $0.color = nil } }
        }
        Button(warn ? L("Reauthorize…", zh: "重新授权…") : L("Relocate…", zh: "重新定位…")) { ProjectActions.reauthorize(project, workspace: workspace) }
        Divider()
        Button(L("Remove Project…", zh: "移除项目…")) { workspace.confirmRemoveProject(project) }
    }
}

/// Inspector page for the project view. A selected file gets the document page (大纲 | 信息)
/// with the project as a footer under 信息; otherwise the project summary and its location.
struct ProjectInspectorPage: View {
    let workspace: Workspace
    let project: Project

    var body: some View {
        let m = ProjectModels.shared.model(project.id, workspace: workspace)
        if let file = selectedFile(m) {
            DocumentInspector(workspace: workspace, session: file) {
                InspectorDivider()
                InspectorHeading(L("Project", zh: "所属项目"), top: 0)
                summaryRow(m)
            }
        } else {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    summaryRow(m)
                    InspectorDivider()
                    InspectorLocation(url: m.root ?? project.rootURL, compact: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    /// The active session when the project selection is a file (folders keep the summary page).
    private func selectedFile(_ m: ProjectModel) -> DocumentSession? {
        guard case .project(_, let sel?) = workspace.location,
              let item = m.item(for: m.rel(for: sel) ?? ""), !item.isFolder,
              let s = workspace.active, s.url.standardizedFileURL == item.url.standardizedFileURL else { return nil }
        return s
    }

    private func summaryRow(_ m: ProjectModel) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "shippingbox.fill")
                .font(.ui(size: 15))
                .foregroundStyle(project.accentColor)
                .frame(width: 34, height: 34)
                .background(project.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(project.name).font(.ui(size: 13.5, weight: .semibold)).lineLimit(1)
                Text(summary(m)).font(.ui(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func summary(_ m: ProjectModel) -> String {
        var parts = [L("\((m.fileCount ?? 0).formatted()) files", zh: "\((m.fileCount ?? 0).formatted()) 个文件")]
        if !project.copiedToLibrary.isEmpty { parts.append(L("Copied \(project.copiedToLibrary.count)", zh: "已复制 \(project.copiedToLibrary.count)")) }
        if !m.checked.isEmpty { parts.append(L("Checked \(m.checked.count)", zh: "已勾选 \(m.checked.count)")) }
        return parts.joined(separator: " · ")
    }
}
