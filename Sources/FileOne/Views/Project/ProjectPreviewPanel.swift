import SwiftUI
import KingServices
import FileOneCore

/// Preview side (spec 03 §2.3): the selected file's viewer / editor, or a static card grid for
/// folders. File actions live in the toolbar (`ContextActions`).
struct ProjectPreviewPanel: View {
    @Bindable var workspace: Workspace
    let model: ProjectModel
    let project: Project
    let selection: URL?

    var body: some View {
        let rel = model.rel(for: selection) ?? ""
        let item = model.item(for: rel)
        let isFile = item.map { !$0.isFolder } ?? false
        let session = isFile ? workspace.active : nil
        VStack(spacing: 0) {
            Group {
                if model.showsChanges, !(session?.isManualEditing ?? false), session?.mediaEditor == nil {
                    changesContent
                } else if isFile {
                    if let session {
                        DocumentPane(workspace: workspace, session: session)
                    } else {
                        MessageView(symbol: "doc.questionmark", title: L("Can’t Preview", zh: "无法预览"), message: L("The file may have been moved or deleted.", zh: "文件可能已被移动或删除。")) {
                            Button(L("Refresh", zh: "刷新")) { model.refresh() }
                        }
                    }
                } else {
                    ProjectFolderGrid(workspace: workspace, model: model, rel: rel)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 变更 page: the selected change's diff (spec/v7/12-git.md §3), or a hint.
    @ViewBuilder
    private var changesContent: some View {
        let git = model.git
        if let c = git.change(model.selectedChange) {
            GitDiffPanel(workspace: workspace, model: model, change: c)
                .id(c.rel)
        } else if let rel = model.selectedChange, git.snapshot != nil {
            MessageView(symbol: "checkmark.circle", title: L("This file has no changes", zh: "此文件已无变更"),
                        message: L("“\((rel as NSString).lastPathComponent)” matches HEAD.", zh: "“\((rel as NSString).lastPathComponent)”与 HEAD 一致。")) {
                if let url = model.url(for: rel), FileManager.default.fileExists(atPath: url.path) {
                    Button(L("Open File", zh: "打开文件")) { model.openChangeInFiles(rel) }
                }
            }
        } else if git.snapshot != nil, git.changes.isEmpty {
            MessageView(symbol: "checkmark.circle", title: L("Working tree is clean", zh: "工作区很干净"), message: L("The current Branch has no uncommitted changes.", zh: "当前分支没有未提交的变更。")) { EmptyView() }
        } else {
            MessageView(symbol: "arrow.left.arrow.right", title: L("Select a changed file", zh: "选择一个变更文件"),
                        message: L("Click a file in the list on the left to view its diff against HEAD.", zh: "在左侧列表中点击文件，查看它与 HEAD 的差异。")) { EmptyView() }
        }
    }
}

/// Static cards for a folder's children (same look as gallery cards); double-click selects.
private struct ProjectFolderGrid: View {
    let workspace: Workspace
    let model: ProjectModel
    let rel: String

    var body: some View {
        let items = model.children[rel] ?? []
        ScrollView {
            if items.isEmpty {
                Text(L("Empty Folder", zh: "空文件夹"))
                    .font(.ui(size: 13))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 80)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 168, maximum: 240), spacing: 16)], spacing: 16) {
                    ForEach(items) { item in
                        ProjectCard(item: item, copied: model.copied.contains(item.rel))
                            .onTapGesture(count: 2) {
                                if item.isFolder { model.ensureChildren(item.rel) }
                                workspace.selectInProject(item.url)
                            }
                            .onDrag { NSItemProvider(object: item.url as NSURL) }
                    }
                }
                .padding(24)
            }
        }
        .task(id: rel) { model.ensureChildren(rel) }
    }
}

private struct ProjectCard: View {
    let item: ProjectItem
    let copied: Bool
    @State private var hovering = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color.primary.opacity(0.04)
                cover
            }
            .frame(height: 96)
            .frame(maxWidth: .infinity)
            .clipped()
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(item.name).font(.ui(size: 12.5, weight: .medium)).lineLimit(1).truncationMode(.middle)
                    if copied { ProjectBadge(text: L("Copied", zh: "已复制"), tint: .green) }
                }
                Text(detail).font(.ui(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
            }
            .padding(10)
        }
        .opacity(item.ignored ? 0.45 : 1)
        .background(Color.contentBackground)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
            .strokeBorder(Color.primary.opacity(hovering ? 0.18 : 0.09)))
        .shadow(color: .black.opacity(hovering ? 0.08 : 0.03), radius: hovering ? 6 : 2, y: 1)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .help(L("Double-click to preview", zh: "双击预览"))
    }

    /// Images and video fill the cover; pages (PDF, documents) sit inset so the whole page shows.
    @ViewBuilder
    private var cover: some View {
        let symbol = Image(systemName: ProjectStyle.symbol(item))
            .font(.ui(size: 30, weight: .light))
            .foregroundStyle(item.isFolder ? Color.accentColor.opacity(0.8) : .secondary)
        switch FileKind.forURL(item.url) {
        case .image, .media:
            FileThumbnail(url: item.url, modified: item.modified, size: CGSize(width: 480, height: 192)) { symbol }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
                .overlay {
                    if FileThumbnailCache.isVideo(item.url) {
                        Image(systemName: "play.circle.fill")
                            .font(.ui(size: 24))
                            .foregroundStyle(.white, .black.opacity(0.35))
                            .shadow(color: .black.opacity(0.25), radius: 3)
                    }
                }
        case .pdf, .document:
            FileThumbnail(url: item.url, modified: item.modified, size: CGSize(width: 160, height: 160),
                          contentMode: .fit) { symbol }
                .shadow(color: .black.opacity(0.15), radius: 2, y: 1)
                .padding(.vertical, 10)
        case .markdown:
            MarkdownCardCover(url: item.url, modified: item.modified) { symbol }
        default:
            symbol
        }
    }

    private var detail: String {
        if item.isFolder { return L("\(item.childCount ?? 0) items", zh: "\(item.childCount ?? 0) 项") }
        var parts = [ProjectStyle.size(item.size)]
        if let m = item.modified { parts.append(m.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }
}

/// Markdown card cover: the document's first local image, else a paper with its title and excerpt.
private struct MarkdownCardCover<Placeholder: View>: View {
    let url: URL
    var modified: Date?
    @ViewBuilder var placeholder: Placeholder
    @State private var summary: CardSummary?
    @State private var loaded = false

    var body: some View {
        Group {
            if let cover = coverURL {
                FileThumbnail(url: cover, size: CGSize(width: 480, height: 192)) { paper }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
            } else if summary != nil {
                paper
            } else if loaded {
                placeholder
            } else {
                Color.clear
            }
        }
        .task(id: "\(url.path)|\(modified?.timeIntervalSinceReferenceDate ?? 0)") {
            let u = url
            summary = await Task.detached(priority: .utility) { ThumbnailService.markdownSummary(u) }.value
            loaded = true
        }
    }

    private var paper: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(summary?.title ?? (url.lastPathComponent as NSString).deletingPathExtension)
                .font(.ui(size: 12.5, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            if let ex = summary?.excerpt {
                Text(ex)
                    .font(.ui(size: 10))
                    .lineSpacing(2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(EdgeInsets(top: 12, leading: 12, bottom: 0, trailing: 12))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(LibraryStyle.paper)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.7),
                                     .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
    }

    /// First image referenced by the document, when it is a local file that exists.
    private var coverURL: URL? {
        guard let ref = summary?.firstImage, !ref.hasPrefix("http"), !ref.hasPrefix("data:") else { return nil }
        let path = ref.removingPercentEncoding ?? ref
        let target = path.hasPrefix("/") ? URL(fileURLWithPath: path)
            : url.deletingLastPathComponent().appendingPathComponent(path).standardizedFileURL
        return FileManager.default.fileExists(atPath: target.path) ? target : nil
    }
}
