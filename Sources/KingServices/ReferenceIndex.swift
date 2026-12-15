import Foundation

/// A card/html node in a board that references a file.
public struct BoardReference: Hashable, Sendable {
    /// Board file URL.
    public var board: URL
    public var nodeID: String
    public var ref: FileRef
}

/// Reverse index `file → [(board, node)]` over the library's boards (09-data §5). Built by `scan`, updated
/// incrementally with `update(board:document:)` whenever a board is saved.
public actor ReferenceIndex {
    private var byKey: [String: Set<BoardReference>] = [:]
    private var byBoard: [String: [BoardReference]] = [:]

    public init() {}

    /// Rebuilds the index from every `.kcanvas` / `.kflow` under `root` (skipping `.king`).
    public func scan(root: URL) {
        byKey = [:]
        byBoard = [:]
        guard let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil, options: []) else { return }
        for case let url as URL in e {
            if url.lastPathComponent == KingLayout.privateFolder { e.skipDescendants(); continue }
            guard ItemType.forFileName(url.lastPathComponent).isBoard,
                  let doc = try? BoardCodec.read(url) else { continue }
            insert(board: url, document: doc)
        }
    }

    /// Replaces the entries of one board (call after saving it).
    public func update(board: URL, document: BoardDocument) {
        remove(board: board)
        insert(board: board, document: document)
    }

    public func remove(board: URL) {
        let key = FileIO.comparablePath(board)
        for r in byBoard[key] ?? [] { byKey[Self.indexKey(r.ref)]?.remove(r) }
        byBoard[key] = nil
    }

    /// Updates board URLs after a board was renamed/moved (folder moves included).
    public func boardMoved(from old: URL, to new: URL) {
        let oldPath = FileIO.comparablePath(old)
        let newPath = FileIO.comparablePath(new)
        for (key, refs) in byBoard where key == oldPath || key.hasPrefix(oldPath + "/") {
            let moved = URL(fileURLWithPath: newPath + key.dropFirst(oldPath.count))
            for r in refs { byKey[Self.indexKey(r.ref)]?.remove(r) }
            byBoard[key] = nil
            let updated = refs.map { BoardReference(board: moved, nodeID: $0.nodeID, ref: $0.ref) }
            byBoard[FileIO.comparablePath(moved)] = updated
            for r in updated { byKey[Self.indexKey(r.ref), default: []].insert(r) }
        }
    }

    /// Boards and nodes referencing a library file id.
    public func references(toLibraryFile id: UUID) -> [BoardReference] {
        references(toKey: "lib:\(id.uuidString)")
    }

    /// Boards and nodes referencing any `FileRef` (by `FileRef.key`).
    public func references(to ref: FileRef) -> [BoardReference] { references(toKey: Self.indexKey(ref)) }

    public func references(toKey key: String) -> [BoardReference] {
        (byKey[key] ?? []).sorted { ($0.board.path, $0.nodeID) < ($1.board.path, $1.nodeID) }
    }

    /// All files referenced by one board.
    public func references(inBoard board: URL) -> [BoardReference] { byBoard[FileIO.comparablePath(board)] ?? [] }

    /// `FileRef.key`, with library UUIDs normalized to upper case.
    static func indexKey(_ ref: FileRef) -> String {
        if let id = ref.libraryID { return "lib:\(id.uuidString)" }
        return ref.key
    }

    private func insert(board: URL, document: BoardDocument) {
        let refs = document.references.map { BoardReference(board: board, nodeID: $0.nodeID, ref: $0.ref) }
        byBoard[FileIO.comparablePath(board)] = refs
        for r in refs { byKey[Self.indexKey(r.ref), default: []].insert(r) }
    }
}
