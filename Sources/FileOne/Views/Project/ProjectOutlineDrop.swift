import KingServices
import SwiftUI
import UniformTypeIdentifiers

extension UTType {
    /// Marks a drag that started on a project outline row (declared in Info.plist).
    static let kingProjectItem = UTType(exportedAs: "com.xylink.fileone.project-item")
}

/// The outline rows being dragged. `current` outlives a cancelled drag, so read it only when the drop carries
/// `.kingProjectItem` (see `rels(in:project:)`).
@MainActor
enum ProjectDrag {
    private static var current: (project: UUID, rels: [String])?

    /// Starts a drag. The file URL goes along for the other targets (space folders copy, boards reference, AI attaches).
    static func begin(_ rels: [String], url: URL, project: UUID) -> NSItemProvider {
        current = (project, rels)
        let provider = NSItemProvider(object: url as NSURL)
        provider.registerDataRepresentation(forTypeIdentifier: UTType.kingProjectItem.identifier, visibility: .all) { done in
            done(Data([1]), nil)
            return nil
        }
        return provider
    }

    static func rels(in info: DropInfo, project: UUID) -> [String]? {
        guard info.hasItemsConforming(to: [.kingProjectItem]), let current, current.project == project else { return nil }
        return current.rels
    }
}

/// Moves dragged outline rows into `folder`: the row's own folder, or the one its file is in. There is no insertion
/// line, the outline keeps its sort order. Hovering a collapsed folder 0.6 s expands it.
struct ProjectOutlineDropTarget: ViewModifier {
    let workspace: Workspace
    let model: ProjectModel
    /// nil: the empty space around the rows.
    let row: String?
    let folder: String

    private var hoverID: String { row ?? "/" }   // no relative path is "/"
    private var isFolderRow: Bool { row == folder }
    private var opensOnHover: Bool {
        isFolderRow && model.dropHover?.row == hoverID && model.trimmedFilter.isEmpty && !model.expanded.contains(folder)
    }

    func body(content: Content) -> some View {
        let target = model.dropHover?.folder
        content
            .background {
                if let row, let target, !(row == target), ProjectMove.contains(target, row) {
                    Color.accentColor.opacity(0.07).allowsHitTesting(false)
                }
            }
            .overlay { if let row, row == target { SidebarDropHighlight() } }
            .onDrop(of: [.kingProjectItem], delegate: Delegate(target: self))
            .task(id: opensOnHover) {
                guard opensOnHover else { return }
                try? await Task.sleep(for: .seconds(0.6))
                guard !Task.isCancelled, opensOnHover else { return }
                withAnimation(.easeOut(duration: 0.12)) { model.toggleExpanded(folder) }
            }
    }

    private struct Delegate: DropDelegate {
        let target: ProjectOutlineDropTarget

        private var model: ProjectModel { target.model }

        private func rels(_ info: DropInfo) -> [String]? { ProjectDrag.rels(in: info, project: model.id) }

        private func update(_ info: DropInfo) -> Bool {
            let allowed = rels(info).map { !ProjectMove.steps($0, into: target.folder).isEmpty } ?? false
            let hover = ProjectModel.DropHover(row: target.hoverID, folder: allowed ? target.folder : nil)
            if model.dropHover != hover { model.dropHover = hover }
            return allowed
        }

        /// Rows take every outline drag, also one they can't use; otherwise it would fall through to the root.
        func validateDrop(info: DropInfo) -> Bool { rels(info) != nil }
        func dropEntered(info: DropInfo) { _ = update(info) }
        func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: update(info) ? .move : .forbidden) }
        func dropExited(info: DropInfo) {
            // The next row may already have taken over.
            if model.dropHover?.row == target.hoverID { model.dropHover = nil }
        }
        func performDrop(info: DropInfo) -> Bool {
            let rels = rels(info)
            model.dropHover = nil
            guard let rels, !ProjectMove.steps(rels, into: target.folder).isEmpty else { return false }
            withAnimation(.easeOut(duration: 0.15)) {
                target.workspace.moveProjectItems(rels, into: target.folder, project: model.id)
            }
            return true
        }
    }
}
