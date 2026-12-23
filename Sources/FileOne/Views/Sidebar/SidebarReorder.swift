import KingServices
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Marks a drag that started on a sidebar row (declared in Info.plist).
    static let kingSidebarRow = UTType(exportedAs: "com.xylink.fileone.sidebar-row")
}

/// The sidebar row being dragged. `current` outlives a cancelled drag, so read it only when the drop
/// carries `.kingSidebarRow` (see `item(in:)`).
@MainActor
enum SidebarDrag {
    enum Kind { case project, page }
    enum Item: Equatable {
        case folder(URL)
        case row(Kind, UUID)
    }

    private static var current: Item?

    /// Starts a drag. Folders also carry their file URL (gallery, canvas and AI drops); projects and pages
    /// don't, so dropping a project on a folder can't import the whole project.
    static func begin(_ item: Item) -> NSItemProvider {
        current = item
        let provider: NSItemProvider
        if case .folder(let url) = item { provider = NSItemProvider(object: url as NSURL) } else { provider = NSItemProvider() }
        provider.registerDataRepresentation(forTypeIdentifier: UTType.kingSidebarRow.identifier, visibility: .all) { done in
            done(Data([1]), nil)
            return nil
        }
        return provider
    }

    static func item(in info: DropInfo) -> Item? {
        info.hasItemsConforming(to: [.kingSidebarRow]) ? current : nil
    }
}

/// Whole-row highlight: the drop goes into this folder.
struct SidebarDropHighlight: View {
    var body: some View {
        RoundedRectangle(cornerRadius: 7, style: .continuous)
            .strokeBorder(Color.accentColor, lineWidth: 2)
            .background(Color.selectionFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .allowsHitTesting(false)
    }
}

/// Insertion line in the gap above or below a row.
private struct SidebarInsertionLine: View {
    let edge: VerticalEdge
    var leading: CGFloat = 8

    var body: some View {
        HStack(spacing: 0) {
            Circle().strokeBorder(Color.accentColor, lineWidth: 1.5).frame(width: 6, height: 6)
            Rectangle().fill(Color.accentColor).frame(height: 2)
        }
        .padding(.leading, leading)
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity, alignment: edge == .top ? .top : .bottom)
        .offset(y: edge == .top ? -3.5 : 3.5)
        .allowsHitTesting(false)
    }
}

private let sidebarRowHeight: CGFloat = 28

// MARK: Projects and browse pages

/// Drag to reorder within one flat sidebar section.
struct SidebarReorderable: ViewModifier {
    let kind: SidebarDrag.Kind
    let id: UUID
    let ids: [UUID]
    let place: (_ moving: UUID, _ before: UUID?) -> Void
    @State private var edge: VerticalEdge?

    func body(content: Content) -> some View {
        content
            .overlay { if let edge { SidebarInsertionLine(edge: edge) } }
            .zIndex(edge == nil ? 0 : 1)
            .onDrop(of: [.kingSidebarRow], delegate: Delegate(row: self, edge: $edge))
            .onDrag { SidebarDrag.begin(.row(kind, id)) }
    }

    private struct Delegate: DropDelegate {
        let row: SidebarReorderable
        @Binding var edge: VerticalEdge?

        private func moving(_ info: DropInfo) -> UUID? {
            guard case .row(row.kind, let id) = SidebarDrag.item(in: info) else { return nil }
            return id
        }

        /// Where the row would land; nil when nothing would change.
        private func slot(_ info: DropInfo) -> (moving: UUID, edge: VerticalEdge, before: UUID?)? {
            guard let moving = moving(info) else { return nil }
            let edge: VerticalEdge = info.location.y < sidebarRowHeight / 2 ? .top : .bottom
            var before: UUID? = row.id
            if edge == .bottom {
                before = row.ids.firstIndex(of: row.id).flatMap { $0 + 1 < row.ids.count ? row.ids[$0 + 1] : nil }
            }
            guard ListReorder.place(moving, before: before, in: row.ids) != row.ids else { return nil }
            return (moving, edge, before)
        }

        func validateDrop(info: DropInfo) -> Bool { moving(info) != nil }
        func dropEntered(info: DropInfo) { edge = slot(info)?.edge }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            let new = slot(info)?.edge
            if edge != new { edge = new }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { edge = nil }
        func performDrop(info: DropInfo) -> Bool {
            let slot = slot(info)
            edge = nil
            if let slot { withAnimation(.easeOut(duration: 0.15)) { row.place(slot.moving, slot.before) } }
            return true
        }
    }
}

// MARK: Space folders

/// Drop target of a folder row. A sidebar folder dropped near the top or bottom edge is placed there (moving to
/// that level if needed); dropped in the middle it moves into the folder. Gallery items and Finder files always go
/// into the folder. Hovering the folder 0.6 s expands it (spec 02 §6).
struct FolderRowDropTarget: ViewModifier {
    let workspace: Workspace
    let library: any LibraryProviding
    let folder: URL
    let depth: Int
    let hasSubfolders: Bool
    let isExpanded: Bool
    @State private var hint: Hint?

    fileprivate enum Hint: Equatable {
        case into
        case insert(VerticalEdge, depth: Int)
    }

    func body(content: Content) -> some View {
        content
            .overlay {
                switch hint {
                case .into: SidebarDropHighlight()
                case .insert(let edge, let depth): SidebarInsertionLine(edge: edge, leading: 8 + CGFloat(depth) * 10)
                case nil: EmptyView()
                }
            }
            .zIndex(hint == nil ? 0 : 1)
            .onDrop(of: [.fileURL, .kingSidebarRow], delegate: Delegate(row: self, hint: $hint))
            .task(id: hint) {
                guard hint == .into, hasSubfolders else { return }
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled, hint == .into else { return }
                withAnimation(.easeOut(duration: 0.12)) { _ = workspace.treeExpanded.insert(folder.path) }
            }
    }

    private struct Delegate: DropDelegate {
        let row: FolderRowDropTarget
        @Binding var hint: Hint?

        private enum Action {
            /// Gallery items or Finder files into the folder.
            case files
            case moveInto(URL)
            case place(URL, before: URL?, parent: URL, edge: VerticalEdge, depth: Int)

            var hint: Hint {
                switch self {
                case .files, .moveInto: return .into
                case .place(_, _, _, let edge, let depth): return .insert(edge, depth: depth)
                }
            }
        }

        /// What dropping here does; nil when it isn't allowed or changes nothing.
        private func action(_ info: DropInfo) -> Action? {
            guard let item = SidebarDrag.item(in: info) else {
                return info.hasItemsConforming(to: [.fileURL]) ? .files : nil
            }
            guard case .folder(let moving) = item else { return nil }
            let y = info.location.y
            let parent: URL, before: URL?, edge: VerticalEdge, depth: Int
            if y < 8 {
                (parent, before, edge, depth) = (row.folder.deletingLastPathComponent(), row.folder, .top, row.depth)
            } else if y > sidebarRowHeight - 8 {
                edge = .bottom
                (parent, before, depth) = below(x: info.location.x)
            } else {
                let current = moving.deletingLastPathComponent().standardizedFileURL.path
                if FileService.isAncestor(moving, of: row.folder) || current == row.folder.standardizedFileURL.path { return nil }
                return .moveInto(moving)
            }
            if FileService.isAncestor(moving, of: parent) { return nil }
            let siblings = row.library.subfolders(of: parent).map(\.standardizedFileURL.path)
            let path = moving.standardizedFileURL.path
            if siblings.contains(path),
               ListReorder.place(path, before: before?.standardizedFileURL.path, in: siblings) == siblings { return nil }
            return .place(moving, before: before, parent: parent, edge: edge, depth: depth)
        }

        /// The slot under this row: its first child when expanded, else the next sibling. Below the last child,
        /// moving the pointer left picks an outer level.
        private func below(x: CGFloat) -> (parent: URL, before: URL?, depth: Int) {
            if row.isExpanded, row.hasSubfolders {
                return (row.folder, row.library.subfolders(of: row.folder).first, row.depth + 1)
            }
            let wanted = Int(((x - 17) / 10).rounded(.down))
            var node = row.folder, depth = row.depth
            while true {
                let parent = node.deletingLastPathComponent()
                let siblings = row.library.subfolders(of: parent)
                let path = node.standardizedFileURL.path
                if let i = siblings.firstIndex(where: { $0.standardizedFileURL.path == path }), i + 1 < siblings.count {
                    return (parent, siblings[i + 1], depth)
                }
                if depth == 0 || wanted >= depth { return (parent, nil, depth) }
                node = parent
                depth -= 1
            }
        }

        func validateDrop(info: DropInfo) -> Bool {
            if case .row = SidebarDrag.item(in: info) { return false }
            return true
        }
        func dropEntered(info: DropInfo) { hint = action(info)?.hint }
        func dropUpdated(info: DropInfo) -> DropProposal? {
            let action = action(info)
            if hint != action?.hint { hint = action?.hint }
            if case .files = action { return DropProposal(operation: .copy) }
            return DropProposal(operation: .move)
        }
        func dropExited(info: DropInfo) { hint = nil }
        func performDrop(info: DropInfo) -> Bool {
            let action = action(info)
            hint = nil
            let workspace = row.workspace, folder = row.folder
            switch action {
            case .files:
                return loadDroppedURLs(info.itemProviders(for: [.fileURL])) { workspace.handleDrop($0, into: folder) }
            case .moveInto(let url):
                withAnimation(.easeOut(duration: 0.15)) { workspace.handleDrop([url], into: folder) }
            case .place(let url, let before, let parent, _, _):
                withAnimation(.easeOut(duration: 0.15)) { workspace.placeFolder(url, before: before, in: parent) }
            case nil:
                break
            }
            return true
        }
    }
}
