import Testing
import Foundation
@testable import KingServices

@Suite struct IdentityTests {
    @Test func assignsPersistsAndResolves() throws {
        let f = LibraryFixture()
        let a = f.write("dir/a.md", "hello")
        let id = try #require(f.identity.id(for: a))
        #expect(f.identity.id(for: a) == id)
        #expect(FileIO.readXattr(FileIdentityService.xattrName, at: a) == id.uuidString)
        let reloaded = FileIdentityService(root: f.root)
        #expect(reloaded.resolve(id)?.lastPathComponent == "a.md")
        #expect(reloaded.relativePath(for: id) == "dir/a.md")
        #expect(f.identity.id(for: URL(fileURLWithPath: "/tmp/elsewhere.md")) == nil)
    }

    @Test func reconcileFollowsExternalRenameAndMove() throws {
        let f = LibraryFixture()
        var ids: [UUID] = []
        for i in 0..<20 { ids.append(try #require(f.identity.id(for: f.write("in/f\(i).md", "content \(i)")))) }
        let dirFile = f.write("folder/deep/x.md", "x")
        let dirFileID = try #require(f.identity.id(for: dirFile))
        let folderID = try #require(f.identity.id(for: f.url("folder")))
        let fm = FileManager.default
        try fm.createDirectory(at: f.url("out"), withIntermediateDirectories: true)
        for i in 0..<20 where i % 2 == 0 {   // "Finder" moves + renames half of them
            try fm.moveItem(at: f.url("in/f\(i).md"), to: f.url("out/renamed \(i).md"))
        }
        try fm.moveItem(at: f.url("folder"), to: f.url("out/Folder2"))   // whole folder renamed + moved

        let report = f.identity.reconcile()
        #expect(report.missing.isEmpty)
        for i in 0..<20 {
            let expected = i % 2 == 0 ? "out/renamed \(i).md" : "in/f\(i).md"
            #expect(f.identity.relativePath(for: ids[i]) == expected)
        }
        #expect(f.identity.relativePath(for: folderID) == "out/Folder2")
        #expect(f.identity.relativePath(for: dirFileID) == "out/Folder2/deep/x.md")
        #expect(report.relocated[ids[0]] == .init(from: "in/f0.md", to: "out/renamed 0.md"))
    }

    @Test func reconcileFallsBackToFingerprintThenMissing() throws {
        let f = LibraryFixture()
        let a = f.write("a.md", "same content")
        let b = f.write("b.md", "will vanish")
        let idA = try #require(f.identity.id(for: a))
        let idB = try #require(f.identity.id(for: b))
        let mtime = Date(timeIntervalSince1970: 1_700_000_000)
        setMTime(a, mtime)
        f.identity.refreshFingerprint(a)
        // Simulate a sync service: delete + recreate elsewhere (new inode, no xattr), same bytes and mtime.
        try FileManager.default.removeItem(at: a)
        let c = f.write("moved/c.md", "same content")
        setMTime(c, mtime)
        try FileManager.default.removeItem(at: b)

        let report = f.identity.reconcile()
        #expect(f.identity.relativePath(for: idA) == "moved/c.md")
        #expect(report.missing == [idB])
        #expect(f.identity.isMissing(idB))
        #expect(f.identity.resolve(idB) == nil)

        // The missing record is recovered when the file shows up again (xattr hint path).
        let back = f.write("b-again.md", "will vanish")
        FileIO.writeXattr(FileIdentityService.xattrName, value: idB.uuidString, at: back)
        _ = f.identity.reconcile()
        #expect(f.identity.relativePath(for: idB) == "b-again.md")
        #expect(!f.identity.isMissing(idB))
    }

    @Test func finderCopyWithXattrGetsNewID() throws {
        let f = LibraryFixture()
        let a = f.write("a.md", "a")
        let id = try #require(f.identity.id(for: a))
        try FileManager.default.copyItem(at: a, to: f.url("a copy.md"))   // copies the xattr too
        let copyID = try #require(f.identity.id(for: f.url("a copy.md")))
        #expect(copyID != id)
    }

    @Test func lostIdsFileIsRebuiltFromXattr() throws {
        let f = LibraryFixture()
        let a = f.write("a.md", "a")
        let id = try #require(f.identity.id(for: a))
        try FileManager.default.removeItem(at: f.url(".king/ids.json"))
        let fresh = FileIdentityService(root: f.root)
        #expect(fresh.id(for: a) == id)
    }

    @Test func metadataFollowsIdentityAcrossExternalMove() throws {
        let f = LibraryFixture()
        let a = f.write("a.md", "a")
        let id = try #require(f.identity.id(for: a))
        f.metadata.update(id) { $0.pinned = true; $0.color = .blue }
        try FileManager.default.moveItem(at: a, to: f.dir.mkdir("Library/sub").appendingPathComponent("b.md"))
        f.identity.reconcile()
        let found = try #require(f.identity.existingID(for: f.url("sub/b.md")))
        #expect(found == id)
        #expect(f.metadata.meta(for: found).pinned)
    }
}
