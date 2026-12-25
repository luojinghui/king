import Testing
import Foundation
@testable import KingServices

@Suite struct TrashTests {
    @Test func trashAndRestoreRecreatesMissingAncestors() throws {
        let f = LibraryFixture()
        let doc = f.write("产品设计/2026/旧草稿.md", "# 旧草稿")
        let id = try #require(f.identity.id(for: doc))
        f.metadata.update(id) { $0.color = .amber }
        let entry = try #require(try f.trash.moveToTrash(doc))
        #expect(entry.originalPath == "产品设计/2026/旧草稿.md" && entry.originalFolder == "产品设计/2026")
        #expect(f.exists(".king/trash/产品设计/2026/旧草稿.md"))
        #expect(!f.exists("产品设计/2026/旧草稿.md"))
        #expect(f.identity.resolve(id) == nil)

        try FileManager.default.removeItem(at: f.url("产品设计"))   // ancestors gone
        let reloaded = TrashService(root: f.root, identity: f.identity, metadata: f.metadata)
        #expect(reloaded.entries.count == 1)
        let restored = try reloaded.restore(reloaded.entries[0])
        #expect(FileIO.relativePath(of: restored, to: f.root) == "产品设计/2026/旧草稿.md")
        #expect(f.identity.resolve(id) != nil)
        #expect(f.metadata.meta(for: id).color == .amber)
        #expect(reloaded.entries.isEmpty)
        #expect(!f.exists(".king/trash/产品设计"))   // empty trash folders pruned
    }

    @Test func restoreConflictAppendsSuffix() throws {
        let f = LibraryFixture()
        let a = f.write("收件箱/临时截图.png", "1")
        let e1 = try #require(try f.trash.moveToTrash(a))
        f.write("收件箱/临时截图.png", "2")
        let r1 = try f.trash.restore(e1)
        #expect(r1.lastPathComponent == "临时截图\(TrashService.restoreSuffix).png")
        // Trash the same name twice: stored side by side, both restorable.
        let e2 = try #require(try f.trash.moveToTrash(f.url("收件箱/临时截图.png")))
        f.write("收件箱/临时截图.png", "3")
        let e3 = try #require(try f.trash.moveToTrash(f.url("收件箱/临时截图.png")))
        #expect(e2.storedPath != e3.storedPath)
        f.write("收件箱/临时截图.png", "4")
        #expect(try f.trash.restore(e2).lastPathComponent == "临时截图\(TrashService.restoreSuffix) 2.png")
    }

    @Test func folderRestoreKeepsChildIDs() throws {
        let f = LibraryFixture()
        let child = f.write("F/sub/c.md")
        let childID = try #require(f.identity.id(for: child))
        let folderID = try #require(f.identity.id(for: f.url("F")))
        let entry = try #require(try f.trash.moveToTrash(f.url("F")))
        #expect(entry.isFolder && entry.id == folderID)
        #expect(f.identity.resolve(childID) == nil)
        try f.trash.restore(entry)
        #expect(f.identity.relativePath(for: childID) == "F/sub/c.md")
        #expect(f.identity.relativePath(for: folderID) == "F")
    }

    @Test func purgeEmptyAndAutoPurge() throws {
        let f = LibraryFixture()
        let now = Date()
        let old = try #require(try f.trash.moveToTrash(f.write("old.md"), now: now.addingTimeInterval(-40 * 86_400)))
        let mid = try #require(try f.trash.moveToTrash(f.write("mid.md"), now: now.addingTimeInterval(-10 * 86_400)))
        _ = try f.trash.moveToTrash(f.write("new.md"), now: now)
        f.metadata.update(old.id) { $0.pinned = true }
        #expect(f.trash.autoPurge(retention: .never, now: now).isEmpty)
        #expect(f.trash.autoPurge(retention: .days30, now: now).map(\.id) == [old.id])
        #expect(f.metadata.meta(for: old.id).isEmpty)
        #expect(f.trash.autoPurge(retention: .days7, now: now).map(\.id) == [mid.id])
        #expect(f.trash.entries.map(\.name) == ["new.md"])
        try f.trash.emptyAll()
        #expect(f.trash.entries.isEmpty && !f.exists(".king/trash/new.md"))
    }

    @Test func rejectsItemsOutsideLibrary() {
        let f = LibraryFixture()
        let outside = TempDir("o").write("x.md")
        #expect(throws: TrashError.notInLibrary) { try f.trash.moveToTrash(outside) }
        #expect(throws: TrashError.notInLibrary) { try f.trash.moveToTrash(f.root) }
    }
}
