import Testing
import Foundation
@testable import KingServices

@Suite struct FileOperationsTests {
    @Test func createUsesNumberedDefaultNames() throws {
        let f = LibraryFixture()
        let names = try (0..<3).map { _ in try f.ops.create(.document, in: f.root).lastPathComponent }
        let base = NewItemKind.document.baseName
        #expect(names == ["\(base).md", "\(base) 2.md", "\(base) 3.md"])
        #expect(try String(contentsOf: f.url("\(base).md"), encoding: .utf8) == "# \n\n")
        #expect(try f.ops.create(.folder, in: f.root).lastPathComponent == NewItemKind.folder.baseName)
        let canvas = try f.ops.create(.canvas, in: f.root)
        #expect(canvas.lastPathComponent == "\(NewItemKind.canvas.baseName).kcanvas")
        let doc = try BoardCodec.read(canvas)
        #expect(doc.kind == .canvas && doc.nodes.isEmpty && doc.format == "king.board" && doc.version == 1)
        #expect(f.identity.existingID(for: canvas) != nil)
    }

    @Test func createFileUsesTheChosenNameAndStarterContent() throws {
        let f = LibraryFixture()
        let md = try f.ops.createFile(named: "  周报.md ", in: f.root)
        #expect(md.lastPathComponent == "周报.md")
        #expect(try String(contentsOf: md, encoding: .utf8) == "# 周报\n\n")
        let untitled = try f.ops.createFile(named: "未命名文档 2.md", in: f.root)
        #expect(try String(contentsOf: untitled, encoding: .utf8) == "# \n\n")
        let json = try f.ops.createFile(named: "config.json", in: f.root)
        #expect(try String(contentsOf: json, encoding: .utf8) == "{\n}\n")
        let board = try f.ops.createFile(named: "草图.kcanvas", in: f.root)
        #expect(try BoardCodec.read(board).kind == .canvas)
        let other = try f.ops.createFile(named: "notes.yaml", in: f.root)
        #expect(try Data(contentsOf: other).isEmpty)
        #expect(f.identity.existingID(for: md) != nil)
        #expect(throws: FileOperationError.exists("周报.md")) { try f.ops.createFile(named: "周报.md", in: f.root) }
        #expect(throws: (any Error).self) { try f.ops.createFile(named: "a/b.md", in: f.root) }
    }

    @Test func filterMatchesNamesAndTags() {
        func item(_ name: String, _ tags: [String]) -> LibraryItem {
            LibraryItem(id: UUID(), url: URL(fileURLWithPath: "/l/" + name), name: name, type: .md, created: Date(),
                        modified: Date(), size: 0, childCount: nil, meta: ItemMeta(tags: tags))
        }
        let items = [item("方案.md", ["v7"]), item("周报.md", ["工作"]), item("v7 笔记.md", [])]
        #expect(LibrarySorting.filter(items, query: "v7").map(\.name) == ["方案.md", "v7 笔记.md"])
        #expect(LibrarySorting.filter(items, query: "#v7").map(\.name) == ["方案.md"])
        #expect(LibrarySorting.filter(items, query: "#").map(\.name) == ["方案.md", "周报.md"])
    }

    @Test func renameValidatesAndKeepsIdentity() throws {
        let f = LibraryFixture()
        let a = f.write("a.md")
        f.write("b.md")
        let id = try #require(f.identity.id(for: a))
        #expect(throws: FileOperationError.invalidName(.empty)) { try f.ops.rename(a, to: "  ") }
        #expect(throws: FileOperationError.invalidName(.invalidCharacters)) { try f.ops.rename(a, to: "x/y.md") }
        #expect(throws: FileOperationError.invalidName(.invalidCharacters)) { try f.ops.rename(a, to: "x:y.md") }
        #expect(throws: FileOperationError.exists("b.md")) { try f.ops.rename(a, to: "b.md") }
        let c = try f.ops.rename(a, to: "c.md")
        #expect(f.identity.resolve(id)?.lastPathComponent == "c.md")
        let upper = try f.ops.rename(c, to: "C.md")   // case-only rename allowed
        #expect(upper.lastPathComponent == "C.md")
        #expect(f.identity.resolve(id)?.lastPathComponent == "C.md")
    }

    @Test func moveRulesAndDescendantIdentity() throws {
        let f = LibraryFixture()
        let dir = f.dir.mkdir("Library/A/B")
        let inner = f.write("A/B/x.md")
        let target = f.dir.mkdir("Library/T")
        let innerID = try #require(f.identity.id(for: inner))
        let a = f.url("A")
        #expect(throws: FileOperationError.moveIntoSelf) { try f.ops.move(a, into: dir) }
        #expect(throws: FileOperationError.moveIntoSelf) { try f.ops.move(a, into: a) }
        #expect(try f.ops.move(inner, into: dir) == inner)   // same folder → no-op
        let moved = try f.ops.move(a, into: target)
        #expect(moved.lastPathComponent == "A")
        #expect(f.identity.resolve(innerID).map { FileIO.relativePath(of: $0, to: f.root) } == "T/A/B/x.md")
        // Name clash on move gets a numbered name.
        f.write("A/n.md"); f.write("T/n.md")
        #expect(try f.ops.move(f.url("A/n.md"), into: target).lastPathComponent == "n 2.md")
    }

    @Test func importCopiesFoldersWithConflictPolicies() async throws {
        let f = LibraryFixture()
        let ext = TempDir("ext")
        ext.write("src/one.md", "1"); ext.write("src/sub/two.md", "2"); ext.write("note.txt", "new")
        f.write("note.txt", "old")
        let counter = Locked(0)
        let r1 = try await f.ops.importItems([ext.path("src"), ext.path("note.txt")], into: f.root) { p in
            counter.withLock { $0 = p.completedFiles }
            #expect(p.totalFiles == 3)
        }
        #expect(counter.current == 3)
        #expect(r1.created.map(\.lastPathComponent) == ["src", "note 2.txt"])
        #expect(f.exists("src/sub/two.md") && ext.exists("src/sub/two.md"))
        #expect(f.identity.existingID(for: f.url("src/sub/two.md")) != nil)

        let r2 = try await f.ops.importItems([ext.path("note.txt")], into: f.root, policy: .skip)
        #expect(r2.skipped.count == 1 && r2.created.isEmpty)

        let r3 = try await f.ops.importItems([ext.path("note.txt")], into: f.root, policy: .replace)
        #expect(r3.created.map(\.lastPathComponent) == ["note.txt"])
        #expect(try String(contentsOf: f.url("note.txt"), encoding: .utf8) == "new")

        // Per-conflict resolver overrides the policy; move mode removes the source.
        let r4 = try await f.ops.importItems([ext.path("note.txt")], into: f.root, mode: .move,
                                             resolve: { _ in .keepBoth })
        #expect(r4.created.map(\.lastPathComponent) == ["note 3.txt"])
        #expect(!ext.exists("note.txt"))
    }

    @Test func importIsCancellable() async throws {
        let f = LibraryFixture()
        let ext = TempDir("ext")
        for i in 0..<50 { ext.write("big/f\(i).txt", "\(i)") }
        let task = Task { () -> TransferResult in
            withUnsafeCurrentTask { $0?.cancel() }
            return try await f.ops.importItems([ext.path("big")], into: f.root)
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test func copyFromProjectKeepsStructure() async throws {
        let f = LibraryFixture()
        let proj = TempDir("proj")
        let spec = proj.write("docs/设计规范.md", "# 规范")
        let btn = proj.write("src/components/Button.js", "export")
        let inbox = f.dir.mkdir("Library/收件箱")

        let flat = try await f.ops.copyFromProject([spec], projectRoot: proj.url, to: inbox, keepStructure: false)
        #expect(flat.created.map { FileIO.relativePath(of: $0, to: f.root) } == ["收件箱/设计规范.md"])

        let kept = try await f.ops.copyFromProject([spec, btn], projectRoot: proj.url, to: inbox, keepStructure: true)
        #expect(kept.created.map { FileIO.relativePath(of: $0, to: f.root) }
                == ["收件箱/docs/设计规范.md", "收件箱/src/components/Button.js"])
        // Second copy merges into existing folders and numbers the file.
        let again = try await f.ops.copyFromProject([spec], projectRoot: proj.url, to: inbox, keepStructure: true)
        #expect(again.created.map { FileIO.relativePath(of: $0, to: f.root) } == ["收件箱/docs/设计规范 2.md"])
        #expect(proj.exists("docs/设计规范.md"))
        #expect(f.identity.existingID(for: f.url("收件箱/docs")) != nil)
    }

    @Test func duplicateGetsNewIDAndCopiesMeta() throws {
        let f = LibraryFixture()
        let a = f.write("a.md")
        let id = try #require(f.identity.id(for: a))
        f.metadata.set(ItemMeta(color: .rose), for: id)
        let copy = try f.ops.duplicate(a)
        #expect(copy.lastPathComponent == "a 2.md")
        let copyID = try #require(f.identity.id(for: copy))
        #expect(copyID != id)
        #expect(f.metadata.meta(for: copyID).color == .rose)
    }
}
