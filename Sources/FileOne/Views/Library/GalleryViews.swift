import SwiftUI
import KingServices
import FileOneCore

extension GallerySort {
    var sortMode: SortMode {
        switch self {
        case .modified: return .modified
        case .name: return .name
        case .created: return .created
        case .manual: return .manual
        }
    }

    init(_ mode: SortMode) {
        switch mode {
        case .modified: self = .modified
        case .name: self = .name
        case .created: self = .created
        case .manual: self = .manual
        }
    }
}

/// A folder's card gallery (spec 02 §2): header, 置顶 / 文件夹 / 文档 sections or list.
struct FolderGalleryView: View {
    @Bindable var workspace: Workspace
    let folder: URL

    var body: some View {
        let lib = workspace.libraryRoot
        let all = lib.items(in: folder)
        let sort = lib.sort(of: folder)
        let query = lib.filterQuery
        let shown = query.isEmpty ? all : LibrarySorting.filter(all, query: query)
        let isRoot = folder.standardizedFileURL.path == lib.rootURL.path
        let grouped = LibrarySorting.sections(shown, by: sort.mode, manualOrder: sort.order)
        let sections = isRoot ? grouped.mergingPinned : grouped
        let flat = LibrarySorting.list(shown, by: sort.mode, manualOrder: sort.order, pinnedFirst: sort.pinnedFirst)
        let isList = workspace.galleryLayout == .list
        let meta = workspace.folderMeta(folder)
        GalleryPage(workspace: workspace, allItems: all, order: isList ? flat.map(\.url) : sections.all.map(\.url),
                    dropFolder: folder) { width in
            GalleryHeader(workspace: workspace, title: workspace.folderTitle(folder), emoji: meta.emoji,
                          desc: meta.desc, descFolder: lib.contains(folder) ? folder : nil,
                          meta: metaLine(all: all, matches: query.isEmpty ? nil : shown.count),
                          spaceTab: isRoot ? .some(nil) : .none)
            if isList {
                if !flat.isEmpty {
                    GalleryList(workspace: workspace, items: flat) { s in workspace.gallerySort = s }
                }
                if all.isEmpty { emptyState(width) }
            } else if all.isEmpty {
                emptyState(width)
            } else {
                if !sections.pinned.isEmpty {
                    GallerySectionHeader(symbol: "pin", title: L("Pin", zh: "置顶"))
                    CardGrid(workspace: workspace, items: sections.pinned, wideIDs: sections.wideIDs, width: width)
                }
                if !sections.folders.isEmpty {
                    GallerySectionHeader(symbol: "folder", title: L("Folder", zh: "文件夹"))
                    CardGrid(workspace: workspace, items: sections.folders, width: width)
                }
                if !sections.documents.isEmpty || query.isEmpty {
                    GallerySectionHeader(symbol: "doc.text", title: L("Documents", zh: "文档"), trailing: GallerySort(sort.mode).title)
                    CardGrid(workspace: workspace, items: sections.documents, width: width,
                             ghostFolder: query.isEmpty ? folder : nil)
                }
                if !query.isEmpty && shown.isEmpty { GalleryEmptyText(text: L("No items matching “\(query)”", zh: "没有匹配「\(query)」的项")) }
            }
        }
        .task(id: folder.path) { syncSortFromStore() }
        .onChange(of: workspace.gallerySort) { syncSortToStore() }
        .onChange(of: workspace.pinnedFirst) { syncSortToStore() }
    }

    @ViewBuilder
    private func emptyState(_ width: CGFloat) -> some View {
        CardGrid(workspace: workspace, items: [], width: width, ghostFolder: folder)
            .padding(.top, 30)
        GalleryEmptyText(text: L("Nothing here yet · Create a document, or drag files from Finder", zh: "这里还没有内容 · 新建文档，或把文件从 Finder 拖进来"))
    }

    private func metaLine(all: [KingItem], matches: Int?) -> String {
        var s = L("\(all.count) items", zh: "\(all.count) 项")
        let latest = all.map(\.modified).max()
            ?? (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let latest { s += L(" · Updated ", zh: " · 更新于 ") + relativeTime(latest) }
        if let matches { s += L(" · \(matches) matches", zh: " · 匹配 \(matches) 项") }
        return s
    }

    private func syncSortFromStore() {
        let s = workspace.libraryRoot.sort(of: folder)
        let g = GallerySort(s.mode)
        if workspace.gallerySort != g { workspace.gallerySort = g }
        if workspace.pinnedFirst != s.pinnedFirst { workspace.pinnedFirst = s.pinnedFirst }
    }

    private func syncSortToStore() {
        workspace.libraryRoot.setSort(workspace.gallerySort.sortMode, pinnedFirst: workspace.pinnedFirst, for: folder)
    }
}

/// 最近 / 置顶 / 回收站 (spec 02 §7–8).
struct SmartGalleryView: View {
    @Bindable var workspace: Workspace
    let view: SmartView

    var body: some View {
        let lib = workspace.libraryRoot
        let _ = lib.version
        let all = items
        let query = lib.filterQuery
        let shown = query.isEmpty ? all : LibrarySorting.filter(all, query: query)
        let isList = workspace.galleryLayout == .list
        GalleryPage(workspace: workspace, allItems: all, order: shown.map(\.url), dropFolder: nil) { width in
            header(metaLine(all.count, matches: query.isEmpty ? nil : shown.count))
            if all.isEmpty {
                GalleryEmptyText(text: emptyText).padding(.top, 30)
            } else if isList {
                GalleryList(workspace: workspace, items: shown, context: context)
            } else if view == .recent {
                ForEach(recentGroups(shown), id: \.title) { group in
                    GallerySectionHeader(symbol: "clock", title: group.title)
                    CardGrid(workspace: workspace, items: group.items, width: width, context: context)
                }
            } else {
                CardGrid(workspace: workspace, items: shown, width: width, context: context, subtitle: subtitle)
                    .padding(.top, 30)
            }
            if !all.isEmpty && !query.isEmpty && shown.isEmpty {
                GalleryEmptyText(text: L("No items matching “\(query)”", zh: "没有匹配「\(query)」的项"))
            }
        }
    }

    /// 最近 and 置顶 keep the Space header, so switching tabs moves nothing.
    @ViewBuilder
    private func header(_ meta: String) -> some View {
        if view.isSpaceTab {
            let root = workspace.libraryRoot.rootURL
            let info = workspace.folderMeta(root)
            GalleryHeader(workspace: workspace, title: workspace.folderTitle(root), emoji: info.emoji,
                          desc: info.desc, descFolder: root, meta: meta, spaceTab: .some(view))
        } else {
            GalleryHeader(workspace: workspace, title: view.title, meta: meta)
        }
    }

    private var emptyText: String {
        switch view {
        case .recent: return L("Recently opened or edited files in this Space appear here", zh: "最近打开或编辑的空间文件会出现在这里")
        case .pinned: return L("No pinned files · Hover a card and click 📌 to pin", zh: "还没有置顶的文件 · 悬停卡片点 📌 即可置顶")
        case .trash: return L("Trash is empty", zh: "回收站是空的")
        }
    }

    private func metaLine(_ n: Int, matches: Int?) -> String {
        var s: String
        switch view {
        case .trash:
            s = L("\(n) items · Kept 30 days, then auto-deleted · Can restore to original location", zh: "\(n) 项 · 保留 30 天后自动清除 · 可恢复到原位置")
        case .recent: s = L("\(n) items · Recently opened or edited", zh: "\(n) 项 · 最近打开或编辑")
        case .pinned: s = L("\(n) items · From all folders", zh: "\(n) 项 · 来自所有文件夹")
        }
        if let matches { s += L(" · \(matches) matches", zh: " · 匹配 \(matches) 项") }
        return s
    }

    private var items: [KingItem] {
        let lib = workspace.libraryRoot
        switch view {
        case .pinned:
            return lib.pinnedItems
        case .recent:
            var seen = Set<String>()
            return workspace.spaceRecents.compactMap { r -> KingItem? in
                let url = r.ref.url.standardizedFileURL
                guard seen.insert(url.path).inserted, FileManager.default.fileExists(atPath: url.path),
                      !FileService.isDirectory(url), var item = lib.item(at: url) else { return nil }
                item.modified = r.lastOpened
                return item
            }
        case .trash:
            return lib.trashEntries.map { e in
                let stored = lib.store.trash.storedURL(e)
                let size = (try? stored.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
                return KingItem(id: e.id, url: stored, name: e.name,
                                   type: ItemType.forURL(stored, isDirectory: e.isFolder),
                                   created: e.deletedAt, modified: e.deletedAt, size: Int64(size),
                                   childCount: e.isFolder ? FileService.list(stored).count : nil,
                                   meta: lib.store.metadata.meta(for: e.id))
            }
        }
    }

    private func context(_ item: KingItem) -> CardContext {
        guard view == .trash, let e = workspace.libraryRoot.trashEntries.first(where: { $0.id == item.id }) else { return .gallery }
        return .trash(e)
    }

    private func subtitle(_ item: KingItem) -> String? {
        guard case .trash(let e) = context(item) else { return nil }
        return L("From ", zh: "来自 ") + (e.originalFolder.isEmpty ? L("Space", zh: "空间") : e.originalFolder)
    }

    private func recentGroups(_ items: [KingItem]) -> [(title: String, items: [KingItem])] {
        let cal = Calendar.current
        let now = Date()
        var today: [KingItem] = [], week: [KingItem] = [], older: [KingItem] = []
        for i in items {
            if cal.isDateInToday(i.modified) { today.append(i) }
            else if cal.isDate(i.modified, equalTo: now, toGranularity: .weekOfYear) { week.append(i) }
            else { older.append(i) }
        }
        return [(L("Today", zh: "今天"), today), (L("This Week", zh: "本周"), week), (L("Earlier", zh: "更早"), older)].filter { !$0.1.isEmpty }
    }
}
