import SwiftUI
import KingServices
import FileOneCore

/// ⌘K quick open (spec 05 §2): recents when empty; otherwise fuzzy matches over the library and project
/// index (file names, Markdown titles and headings, `a/b` path fragments), at most 9 rows.
struct QuickOpenPanel: View {
    @Bindable var workspace: Workspace
    var service = QuickOpenService.shared
    @State private var query = ""
    @State private var selected = 0

    private struct Row: Identifiable {
        var entry: QuickOpenEntry
        var heading: String?
        var id: String { entry.path }
    }

    private var rows: [Row] {
        let _ = service.revision
        let q = query.trimmingCharacters(in: .whitespaces)
        if q.isEmpty { return recents }
        return service.index.search(q, limit: 9).map { Row(entry: $0.entry, heading: $0.heading) }
    }

    /// The first 6 existing recents, described like index entries.
    private var recents: [Row] {
        var seen = Set<String>()
        var out: [Row] = []
        for r in workspace.library.recents {
            let url = r.ref.url.standardizedFileURL
            guard seen.insert(url.path).inserted, FileManager.default.fileExists(atPath: url.path),
                  let entry = entry(for: url) else { continue }
            out.append(Row(entry: entry))
            if out.count == 6 { break }
        }
        return out
    }

    private func entry(for url: URL) -> QuickOpenEntry? {
        let isFolder = FileService.isDirectory(url)
        let lib = workspace.libraryRoot
        if lib.contains(url) {
            let rel = lib.store.relativePath(of: url.deletingLastPathComponent()) ?? ""
            return QuickOpenEntry(path: url.path, name: url.lastPathComponent, isFolder: isFolder, scope: .library,
                                  folder: rel, modified: 0)
        }
        if let p = workspace.projectContaining(url) {
            let root = p.rootURL.standardizedFileURL.path
            let parent = url.deletingLastPathComponent().path
            let rel = parent == root ? "" : String(parent.dropFirst(root.count + 1))
            return QuickOpenEntry(path: url.path, name: url.lastPathComponent, isFolder: isFolder, scope: .project(p.id),
                                  folder: rel, modified: 0)
        }
        return QuickOpenEntry(path: url.path, name: url.lastPathComponent, isFolder: isFolder, scope: .library,
                              folder: AppSettings.displayPath(url.deletingLastPathComponent()), modified: 0)
    }

    var body: some View {
        let items = rows
        ZStack(alignment: .top) {
            Color.black.opacity(0.12)
                .ignoresSafeArea()
                .onTapGesture { workspace.showQuickOpen = false }
            VStack(spacing: 0) {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 17)).foregroundStyle(.secondary)
                    KeyCommandField(text: $query, placeholder: L("Quick Open: filename, title, or path (e.g. 2026/plan)", zh: "快速打开：文件名、标题或路径（如 2026/方案）"), focusRequest: 1, fontSize: 18,
                                    onChange: { selected = 0 },
                                    onSubmit: { _ in open(items) },
                                    onCancel: { workspace.showQuickOpen = false },
                                    onMove: { delta in
                                        guard !items.isEmpty else { return }
                                        selected = (selected + delta + items.count) % items.count
                                    })
                        .frame(height: 26)
                    if service.isScanning {
                        ProgressView().controlSize(.small).help(L("Updating index…", zh: "正在更新索引…"))
                    }
                }
                .padding(.horizontal, 18)
                .frame(height: 54)
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        if query.trimmingCharacters(in: .whitespaces).isEmpty && !items.isEmpty {
                            sectionTitle(L("Recents", zh: "最近"))
                        }
                        if items.isEmpty {
                            Text(query.isEmpty ? L("No recently opened files", zh: "还没有最近打开的文件") : (service.isScanning ? L("Building index…", zh: "正在建立索引…") : L("No matching files", zh: "没有匹配的文件")))
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity)
                                .padding(20)
                        }
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, row in
                            rowView(row, isSelected: i == selected)
                                .onTapGesture { selected = i; open(items) }
                        }
                    }
                    .padding(6)
                }
                .frame(maxHeight: 380)
                .fixedSize(horizontal: false, vertical: true)
                Divider()
                Text(L("↑↓ Select · ↩ Open · esc Close · ⌘F to find in document", zh: "↑↓ 选择 · ↩ 打开 · esc 关闭 · 文档内查找用 ⌘F"))
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
            }
            .frame(width: 600)
            .floatingSurface(RoundedRectangle(cornerRadius: 14, style: .continuous), lineWidth: 1, shadow: 0.25, radius: 30, y: 16)
            .padding(.top, 90)
        }
        .onAppear { service.refresh(workspace) }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s)
            .font(.system(size: 11, weight: .semibold))
            .foregroundStyle(.tertiary)
            .padding(.horizontal, 10)
            .padding(.top, 4)
            .padding(.bottom, 2)
    }

    private func locationText(_ e: QuickOpenEntry) -> String {
        var parts: [String]
        switch e.scope {
        case .library:
            if e.folder.hasPrefix("~") || e.folder.hasPrefix("/") { return e.folder }
            parts = [L("Space", zh: "空间")]
        case .project(let id):
            parts = [L("Project", zh: "项目"), workspace.project(id)?.name ?? L("Project", zh: "项目")]
        }
        parts += e.folder.split(separator: "/").map(String.init)
        return parts.joined(separator: " / ")
    }

    private func tint(_ type: ItemType) -> Color {
        switch type {
        case .folder: return Accent.slate.color
        case .md, .txt: return Accent.blue.color
        case .canvas, .flow: return Accent.violet.color
        case .json, .js, .css: return Accent.amber.color
        case .html: return Accent.green.color
        case .png: return Accent.green.color
        case .pdf: return Accent.rose.color
        case .other: return Accent.slate.color
        }
    }

    private func rowView(_ row: Row, isSelected: Bool) -> some View {
        let e = row.entry
        let type = e.type
        let c = tint(type)
        return HStack(spacing: 10) {
            Image(systemName: type.symbolName)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(isSelected ? Color.white : c)
                .frame(width: 24, height: 24)
                .background((isSelected ? Color.white.opacity(0.2) : c.opacity(0.15)),
                            in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text(e.title.map { $0 == e.name ? e.name : $0 } ?? e.name).lineLimit(1)
                if let h = row.heading {
                    Text("# " + h).font(.system(size: 11.5)).lineLimit(1).opacity(0.75)
                } else if e.title != nil && e.title != e.name {
                    Text(e.name).font(.system(size: 11.5)).lineLimit(1).opacity(0.6)
                }
            }
            Spacer(minLength: 12)
            Text(locationText(e))
                .font(.system(size: 11.5))
                .lineLimit(1)
                .truncationMode(.head)
                .opacity(0.7)
        }
        .font(.system(size: 13.5))
        .foregroundStyle(isSelected ? Color.white : Color.primary)
        .padding(.horizontal, 10)
        .frame(minHeight: 40)
        .background(isSelected ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }

    private func open(_ items: [Row]) {
        guard items.indices.contains(selected) else { return }
        let e = items[selected].entry
        workspace.showQuickOpen = false
        switch e.scope {
        case .library:
            workspace.open(e.url)
        case .project(let id):
            workspace.go(.project(id: id, selection: e.url))
        }
    }
}
