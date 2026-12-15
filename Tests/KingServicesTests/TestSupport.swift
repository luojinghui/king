import Foundation
@testable import KingServices

/// A throwaway directory under the system temp folder. Never touches real user folders.
final class TempDir {
    let url: URL
    init(_ label: String = "king") {
        url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        try! FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }
    deinit { try? FileManager.default.removeItem(at: url) }

    func path(_ rel: String) -> URL { url.appendingPathComponent(rel) }

    @discardableResult
    func write(_ rel: String, _ text: String = "x") -> URL {
        let u = path(rel)
        try! FileManager.default.createDirectory(at: u.deletingLastPathComponent(), withIntermediateDirectories: true)
        try! Data(text.utf8).write(to: u)
        return u
    }

    @discardableResult
    func mkdir(_ rel: String) -> URL {
        let u = path(rel)
        try! FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: path(rel).path) }

    func read(_ rel: String) -> String? { try? String(contentsOf: path(rel), encoding: .utf8) }

    var directories: KingDirectories {
        KingDirectories(appSupport: path("AppSupport/King"), caches: path("Caches/King"))
    }
}

func setMTime(_ url: URL, _ date: Date) {
    try! FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
}

/// Library services rooted in a temp folder.
struct LibraryFixture {
    let dir: TempDir
    let root: URL
    let identity: FileIdentityService
    let metadata: MetadataStore
    let ops: FileOperations
    let trash: TrashService

    init(_ dir: TempDir = TempDir()) {
        self.dir = dir
        root = dir.mkdir("Library")
        identity = FileIdentityService(root: root)
        metadata = MetadataStore(root: root)
        ops = FileOperations(root: root, identity: identity, metadata: metadata)
        trash = TrashService(root: root, identity: identity, metadata: metadata)
    }

    @discardableResult
    func write(_ rel: String, _ text: String = "x") -> URL { dir.write("Library/" + rel, text) }
    func url(_ rel: String) -> URL { root.appendingPathComponent(rel) }
    func exists(_ rel: String) -> Bool { FileManager.default.fileExists(atPath: url(rel).path) }
}
