import Testing
import Foundation
@testable import KingServices

@Suite struct RelocationTests {
    static func makeLibrary(_ tmp: TempDir) throws -> (URL, UUID) {
        let f = LibraryFixture(tmp)
        let root = f.root
        let a = f.write("docs/a.md", "a")
        f.identity.id(for: f.write("b.txt", "b"))
        let id = try #require(f.identity.id(for: a))
        f.metadata.update(id) { $0.pinned = true }
        _ = try f.trash.moveToTrash(f.write("gone.md", "g"))
        return (root, id)
    }

    @Test func sameVolumeEmptyTargetIsARename() async throws {
        let tmp = TempDir()
        let (root, id) = try Self.makeLibrary(tmp)
        let target = tmp.path("Moved/King")
        let seen = Locked<[RelocationProgress]>([])
        let out = try await LibraryRelocation(from: root, to: target).run { p in seen.withLock { $0.append(p) } }
        #expect(out == target && !FileManager.default.fileExists(atPath: root.path))
        #expect(seen.current.last?.completed == 1)
        let identity = FileIdentityService(root: target)
        #expect(identity.resolve(id)?.lastPathComponent == "a.md")
        #expect(MetadataStore(root: target).meta(for: id).pinned)
    }

    @Test func crossVolumeCopyVerifiesAndDeletesSource() async throws {
        let tmp = TempDir()
        let (root, id) = try Self.makeLibrary(tmp)
        let target = tmp.path("Other/King")
        var reloc = LibraryRelocation(from: root, to: target)
        reloc.forceCopy = true
        let count = Locked(0)
        try await reloc.run { p in count.withLock { $0 = p.completed }; #expect(p.total >= 4) }
        #expect(count.current >= 4)
        #expect(!FileManager.default.fileExists(atPath: root.path))
        #expect(FileIdentityService(root: target).resolve(id) != nil)
        let trash = TrashService(root: target, identity: FileIdentityService(root: target), metadata: MetadataStore(root: target))
        #expect(trash.entries.map(\.name) == ["gone.md"])
        #expect(FileManager.default.fileExists(atPath: trash.storedURL(trash.entries[0]).path))
    }

    @Test func failureRollsBackAndKeepsOriginalUsable() async throws {
        for forceCopy in [true, false] {
            let tmp = TempDir()
            let (root, id) = try Self.makeLibrary(tmp)
            let target = tmp.mkdir("Busy")
            tmp.write("Busy/existing.md", "keep")          // non-empty → item-by-item path
            var reloc = LibraryRelocation(from: root, to: target)
            reloc.forceCopy = forceCopy
            reloc.failureHook = { rel in if rel == "docs/a.md" { throw CocoaError(.fileWriteOutOfSpace) } }
            await #expect(throws: CocoaError.self) { try await reloc.run() }
            // Original library intact, target back to its previous content.
            #expect(tmp.read("Library/b.txt") == "b" && tmp.read("Library/docs/a.md") == "a")
            #expect(FileIdentityService(root: root).resolve(id) != nil)
            #expect(MetadataStore(root: root).meta(for: id).pinned)
            let left = try FileManager.default.contentsOfDirectory(atPath: target.path)
            #expect(left == ["existing.md"], "forceCopy=\(forceCopy)")
        }
    }

    @Test func mergeIntoNonEmptyTargetSuffixesConflictsAndMergesPrivateData() async throws {
        let tmp = TempDir()
        let (root, id) = try Self.makeLibrary(tmp)
        // Target is another library with its own .king and a clashing b.txt.
        let other = LibraryFixture(TempDir())
        let otherFile = other.write("b.txt", "theirs")
        let otherID = try #require(other.identity.id(for: otherFile))
        other.metadata.update(otherID) { $0.color = .green }
        let target = tmp.path("Merged")
        try FileManager.default.copyItem(at: other.root, to: target)

        let movedRoot = try await LibraryRelocation(from: root, to: target).run()
        #expect(tmp.read("Merged/b.txt") == "theirs" && tmp.read("Merged/b 2.txt") == "b")
        let identity = FileIdentityService(root: movedRoot)
        #expect(identity.relativePath(for: id) == "docs/a.md")
        #expect(identity.relativePath(for: otherID) == "b.txt")
        #expect(identity.records.contains { $0.value.path == "b 2.txt" })
        let meta = MetadataStore(root: movedRoot)        // absorbs "meta 2.json"
        #expect(meta.meta(for: id).pinned && meta.meta(for: otherID).color == .green)
        #expect(!FileManager.default.fileExists(atPath: tmp.path("Merged/.king/meta 2.json").path))
        #expect(!FileManager.default.fileExists(atPath: tmp.path("Merged/.king/ids 2.json").path))
    }

    @Test func rejectsSameAndNestedTargets() async throws {
        let tmp = TempDir()
        let (root, _) = try Self.makeLibrary(tmp)
        await #expect(throws: RelocationError.sameLocation) { try await LibraryRelocation(from: root, to: root).run() }
        await #expect(throws: RelocationError.nestedLocation) {
            try await LibraryRelocation(from: root, to: root.appendingPathComponent("docs/inner")).run()
        }
    }

    @Test @MainActor func storeRelocateSwitchesRoot() async throws {
        let tmp = TempDir()
        let store = LibraryStore(root: tmp.path("A"))
        try store.initializeIfNeeded()
        try await store.relocate(to: tmp.path("B"))
        #expect(FileIO.comparablePath(store.root) == FileIO.comparablePath(tmp.path("B")))
        #expect(store.pinnedItems().map(\.name) == [KingLayout.welcomeName])
    }
}
