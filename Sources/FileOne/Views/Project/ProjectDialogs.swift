import SwiftUI
import FileOneCore
import KingServices

// MARK: 复制到文库 (spec 03 §5)

struct ProjectCopyDialog: View {
    let workspace: Workspace
    let model: ProjectModel
    let project: Project
    let items: [ProjectItem]
    @Environment(\.dismiss) private var dismiss
    @State private var target: URL?
    @State private var openAfter = false
    @State private var busy = false

    var body: some View {
        let library = workspace.libraryRoot
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Copy to Space", zh: "复制到空间")).font(.ui(size: 15, weight: .semibold))
            Text(L("Copy “\(ProjectDialogText.summary(items))” into the Space as an independent copy. The original Project is unchanged.", zh: "将「\(ProjectDialogText.summary(items))」复制为空间中的独立副本，原项目不受影响。"))
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    ForEach(ProjectDialogText.folderRows(library), id: \.url.path) { row in
                        folderRow(row.url, depth: row.depth, isRoot: row.depth == 0)
                    }
                }
                .padding(6)
            }
            .frame(height: 220)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            Toggle(L("Show in Space when copy finishes", zh: "复制完成后在空间中查看"), isOn: $openAfter)
            HStack {
                Spacer()
                Button(L("Cancel", zh: "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Copy \(items.count) items", zh: "复制 \(items.count) 项")) { copy() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy || target == nil)
            }
        }
        .font(.ui(size: 12.5))
        .padding(20)
        .frame(width: 440)
        .onAppear {
            let inbox = library.store.inbox
            let wantsInbox = workspace.settings.projectCopyDestination == .inbox
            target = wantsInbox && FileService.isDirectory(inbox) ? inbox : library.rootURL
        }
    }

    private func folderRow(_ url: URL, depth: Int, isRoot: Bool) -> some View {
        let on = target?.path == url.path
        return HStack(spacing: 6) {
            Image(systemName: isRoot ? "books.vertical" : (KingLayout.isInboxName(url.lastPathComponent) ? "tray" : "folder"))
                .foregroundStyle(on ? Color.accentColor : .secondary)
                .frame(width: 16)
            Text(isRoot ? L("Space", zh: "空间") : url.lastPathComponent).lineLimit(1)
            Spacer()
            if on { Image(systemName: "checkmark").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor) }
        }
        .padding(.leading, 8 + CGFloat(depth) * 16)
        .padding(.trailing, 8)
        .frame(height: 26)
        .background(on ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { target = url }
    }

    private func copy() {
        guard let target, let root = model.root else { return }
        busy = true
        let ops = workspace.libraryRoot.store.operations
        // Only what the user picked, as-is: no parent folders, and items inside a picked folder aren't copied twice.
        let picked = ProjectDialogText.topLevel(items)
        let urls = picked.map(\.url)
        let rels = items.map(\.rel)
        let open = openAfter
        let folderName = target.path == workspace.libraryRoot.rootURL.path ? L("Space", zh: "空间") : target.lastPathComponent
        Task {
            do {
                let result = try await ops.copyFromProject(urls, projectRoot: root, to: target, keepStructure: false)
                workspace.projects.markCopied(project.id, relativePaths: rels)
                workspace.libraryRoot.refresh()
                workspace.libraryRoot.fresh.formUnion(result.created.map(\.standardizedFileURL.path))
                model.checked = []
                dismiss()
                let view = { [workspace] in
                    if result.created.count == 1, let one = result.created.first, !FileService.isDirectory(one) {
                        workspace.go(.document(one))
                    } else {
                        workspace.go(.folder(target))
                    }
                }
                if open { view() } else {
                    model.showToast(L("Copied \(items.count) items to “\(folderName)”", zh: "已复制 \(items.count) 项到「\(folderName)」"), actionTitle: L("View", zh: "查看"), action: view)
                }
            } catch {
                busy = false
                workspace.errorMessage = error.localizedDescription
            }
        }
    }
}

// MARK: 引用到画板 (spec 03 §6)

struct ProjectBoardDialog: View {
    let workspace: Workspace
    let model: ProjectModel
    let project: Project
    let items: [ProjectItem]
    @Environment(\.dismiss) private var dismiss
    @State private var boards: [URL] = []
    @State private var target: URL?
    @State private var openAfter = false

    private var files: [ProjectItem] { items.filter { !$0.isFolder } }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L("Reference on Board", zh: "引用到画板")).font(.ui(size: 15, weight: .semibold))
            Text(L("Place \(files.count) reference cards to the right of existing Board content. They point to the original files and are not copied.", zh: "在画板现有内容的右侧放置 \(files.count) 张引用卡片，引用原文件，不复制。"))
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
            if files.count < items.count {
                Text(L("Ignored \(items.count - files.count) folders: a Board can only reference files.", zh: "已忽略 \(items.count - files.count) 个文件夹：画板只能引用文件。"))
                    .font(.ui(size: 12))
                    .foregroundStyle(.orange)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: 1) {
                    if boards.isEmpty {
                        Text(L("This Space has no Boards yet", zh: "空间中还没有画板")).foregroundStyle(.tertiary).padding(10)
                    }
                    ForEach(boards, id: \.path) { url in boardRow(url) }
                }
                .padding(6)
            }
            .frame(height: 200)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8))
            Toggle(L("Open Board when done", zh: "完成后打开画板"), isOn: $openAfter)
            HStack {
                Spacer()
                Button(L("Cancel", zh: "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
                Button(L("Reference \(files.count) items", zh: "引用 \(files.count) 项")) { insert() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(target == nil || files.isEmpty)
            }
        }
        .font(.ui(size: 12.5))
        .padding(20)
        .frame(width: 440)
        .task {
            let root = workspace.libraryRoot.rootURL
            boards = await Task.detached { ProjectBoardRefs.boards(in: root) }.value
            target = boards.first
        }
    }

    private func boardRow(_ url: URL) -> some View {
        let on = target?.path == url.path
        let folder = url.deletingLastPathComponent()
        let root = workspace.libraryRoot.rootURL
        let where_ = folder.path == root.path ? L("Space", zh: "空间") : String(folder.path.dropFirst(root.path.count + 1))
        return HStack(spacing: 8) {
            Image(systemName: url.pathExtension == ItemType.flowExtension ? "point.3.connected.trianglepath.dotted" : "square.on.square.dashed")
                .foregroundStyle(on ? Color.accentColor : .secondary)
                .frame(width: 16)
            Text(url.deletingPathExtension().lastPathComponent).lineLimit(1)
            Text(where_).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
            Spacer()
            if on { Image(systemName: "checkmark").font(.ui(size: 11, weight: .semibold)).foregroundStyle(Color.accentColor) }
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(on ? Color.selectionFill : .clear, in: RoundedRectangle(cornerRadius: 6))
        .contentShape(Rectangle())
        .onTapGesture { target = url }
    }

    private func insert() {
        guard let target else { return }
        do {
            try ProjectBoardRefs.append(files.map(\.rel), types: files.map(\.type), project: project.id, to: target)
            dismiss()
            if openAfter { workspace.go(.document(target)) }
            else { model.showToast(L("Referenced \(files.count) items on “\(target.deletingPathExtension().lastPathComponent)”", zh: "已引用 \(files.count) 项到「\(target.deletingPathExtension().lastPathComponent)」")) }
        } catch {
            workspace.errorMessage = L("Couldn’t write Board: \(error.localizedDescription)", zh: "无法写入画板：\(error.localizedDescription)")
        }
    }
}

// MARK: Helpers

enum ProjectDialogText {
    /// Drops items that sit inside another picked folder (`rel` is the project-relative path).
    static func topLevel(_ items: [ProjectItem]) -> [ProjectItem] {
        let rels = Set(items.map(\.rel))
        return items.filter { item in
            var parent = (item.rel as NSString).deletingLastPathComponent
            while !parent.isEmpty, parent != "/" {
                if rels.contains(parent) { return false }
                parent = (parent as NSString).deletingLastPathComponent
            }
            return true
        }
    }

    static func summary(_ items: [ProjectItem]) -> String {
        let names = items.prefix(3).map(\.name).joined(separator: "、")
        return items.count > 3 ? L("\(names) · \(items.count) items", zh: "\(names) 等 \(items.count) 项") : names
    }

    /// Library folder tree (root first), depth-first, capped for very large libraries.
    @MainActor
    static func folderRows(_ library: any LibraryProviding) -> [(url: URL, depth: Int)] {
        var out: [(URL, Int)] = [(library.rootURL, 0)]
        func walk(_ dir: URL, _ depth: Int) {
            for f in library.subfolders(of: dir) where out.count < 500 {
                out.append((f, depth))
                if depth < 6 { walk(f, depth + 1) }
            }
        }
        walk(library.rootURL, 1)
        return out
    }
}

/// Finds boards in the library and appends project reference nodes (via `BoardCodec`).
enum ProjectBoardRefs {
    static func boards(in root: URL) -> [URL] {
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                     options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        var out: [URL] = []
        for case let url as URL in e {
            let ext = url.pathExtension.lowercased()
            if ext == ItemType.canvasExtension || ext == ItemType.flowExtension { out.append(url) }
        }
        return out.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
    }

    /// Places cards in a column to the right of the existing content. HTML files become web embeds.
    static func append(_ rels: [String], types: [ItemType], project: UUID, to board: URL) throws {
        var doc = try BoardCodec.read(board)
        var right = 0.0, top = Double.greatestFiniteMagnitude
        for node in doc.nodes {
            guard let data = try? JSONEncoder().encode(node),
                  let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let x = o["x"] as? Double, let y = o["y"] as? Double else { continue }
            right = max(right, x + ((o["w"] as? Double) ?? 240))
            top = min(top, y)
        }
        if top == .greatestFiniteMagnitude { top = 0 }
        let x = doc.nodes.isEmpty ? 0 : right + 80
        var y = top
        for (rel, type) in zip(rels, types) {
            let id = "n" + UUID().uuidString.prefix(8).lowercased()
            let ref = FileRef.project(project: project.uuidString, path: rel)
            if type == .html {
                let raw: [String: Any] = ["k": "html", "id": id, "x": x, "y": y, "w": 480, "h": 320,
                                          "ref": ["scope": "project", "project": project.uuidString, "path": rel]]
                let data = try JSONSerialization.data(withJSONObject: raw)
                doc.nodes.append(try JSONDecoder().decode(BoardNode.self, from: data))
                y += 360
            } else {
                doc.nodes.append(.card(.init(id: id, x: x, y: y, ref: ref, w: 260)))
                y += 200
            }
        }
        try BoardCodec.write(doc, to: board)
    }
}
