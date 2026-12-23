import Testing
import Foundation
@testable import KingServices

@Suite @MainActor struct ProjectStoreTests {
    @Test func addRemoveReorderPersist() throws {
        let tmp = TempDir()
        let p1 = tmp.mkdir("xy-web"), p2 = tmp.mkdir("brand-assets"), p3 = tmp.mkdir("third")
        let store = ProjectStore(directories: tmp.directories)
        let a = store.add(p1, color: .blue)
        store.add(p2); store.add(p3)
        #expect(store.add(p1).id == a.id)            // dedupe by path
        store.move(fromOffsets: [2], toOffset: 0)
        #expect(store.projects.map(\.name) == ["third", "xy-web", "brand-assets"])
        store.update(a.id) { $0.outlineCollapsed = true; $0.expanded = ["docs"] }
        store.markCopied(a.id, relativePaths: ["docs/设计规范.md", "docs/设计规范.md"])
        let reloaded = ProjectStore(directories: tmp.directories)
        let r = try #require(reloaded.project(a.id))
        #expect(r.outlineCollapsed && r.expanded == ["docs"] && r.color == .blue && r.copiedToLibrary == ["docs/设计规范.md"])
        #expect(r.bookmark != nil)
        reloaded.remove(a.id)
        #expect(FileManager.default.fileExists(atPath: p1.path))
        #expect(ProjectStore(directories: tmp.directories).projects.count == 2)
    }

    @Test func accessFollowsBookmarkAndReportsMissing() throws {
        let tmp = TempDir()
        let p = tmp.mkdir("proj")
        let store = ProjectStore(directories: tmp.directories)
        let project = store.add(p)
        guard case .available = store.access(project.id) else { Issue.record("should be available"); return }
        store.endAccess(project.id)
        try FileManager.default.moveItem(at: p, to: tmp.path("proj-renamed"))
        if case .available(let url) = store.access(project.id) {
            #expect(url.lastPathComponent == "proj-renamed")       // followed the bookmark
            #expect(store.project(project.id)?.path.hasSuffix("proj-renamed") == true)
        } else {
            Issue.record("bookmark should resolve")
        }
        store.endAccess(project.id)
        try FileManager.default.removeItem(at: tmp.path("proj-renamed"))
        #expect(store.access(project.id) == .missing)
        store.reauthorize(project.id, with: tmp.mkdir("again"))
        #expect(store.project(project.id)?.path.hasSuffix("again") == true)
    }

    @Test func treeListingIgnoresAndSorts() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("xy-web")
        tmp.write("xy-web/node_modules/x.js"); tmp.write("xy-web/.git/HEAD"); tmp.write("xy-web/dist/a.js")
        tmp.write("xy-web/docs/a.md"); tmp.write("xy-web/docs/secret.log"); tmp.write("xy-web/src/b.js")
        tmp.write("xy-web/file10.txt"); tmp.write("xy-web/file2.txt"); tmp.write("xy-web/README.md")
        tmp.write("xy-web/coverage/c.txt"); tmp.write("xy-web/.DS_Store")
        tmp.write("xy-web/.gitignore", "# comment\n*.log\ncoverage/\ndist/\n/file10.txt\n!keep.log\n")
        let store = ProjectStore(directories: tmp.directories)
        let p = store.add(root)
        let rows = store.children(of: p.id)
        #expect(rows.map(\.name) == ["docs", "src", ".gitignore", "file2.txt", "README.md"])
        #expect(rows[0].childCount == 1 && rows[0].isFolder)
        let docs = store.children(of: p.id, directory: rows[0].url)
        #expect(docs.map(\.relativePath) == ["docs/a.md"])
        let noGit = store.ignoreRules(for: p.id, respectGitignore: false)
        #expect(ProjectTree.children(of: root, root: root, rules: noGit).map(\.name).contains("coverage"))
        #expect(ProjectTree.fileCount(root: root, rules: store.ignoreRules(for: p.id)) == 5)
    }

    @Test func projectShowsDotFilesAndHonorsNegation() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("proj")
        tmp.write("proj/.env"); tmp.write("proj/.github/ci.yml"); tmp.write("proj/.git/HEAD"); tmp.write("proj/.DS_Store")
        tmp.write("proj/a.log"); tmp.write("proj/keep.log"); tmp.write("proj/.cache/x")
        tmp.write("proj/.gitignore", "*.log\n!keep.log\n.cache/\n")
        let rules = IgnoreRules.forProject(root: root)
        let names = Set(ProjectTree.children(of: root, root: root, rules: rules).map(\.name))
        #expect(names == [".env", ".github", ".gitignore", "keep.log"])
        let hidden = IgnoreRules.forProject(root: root, names: [".env"])
        #expect(!ProjectTree.children(of: root, root: root, rules: hidden).map(\.name).contains(".env"))
        // Last matching pattern wins.
        let r = IgnoreRules(patterns: IgnoreRules.parseGitignore("*.md\n!README.md\nREADME.md\n"))
        #expect(r.isIgnored(name: "README.md", relativePath: "README.md", isDirectory: false))
        #expect(!IgnoreRules(patterns: IgnoreRules.parseGitignore("*.md\n!README.md\n")).isIgnored(name: "README.md", relativePath: "README.md", isDirectory: false))
    }

    @Test func gitIgnoredEntriesListDimmedAndHiddenNamesAreEditable() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("proj")
        tmp.write("proj/docs/a.md"); tmp.write("proj/build/out.js"); tmp.write("proj/node_modules/x/i.js"); tmp.write("proj/src/m.ts")
        tmp.write("proj/.gitignore", "docs/\n")
        let rules = IgnoreRules.forProject(root: root, names: ["node_modules"])
        let kids = ProjectTree.children(of: root, root: root, rules: rules, includeGitIgnored: true)
        // build is no longer forced hidden; node_modules stays hidden; docs is listed but ignored.
        #expect(Set(kids.map(\.name)) == [".gitignore", "build", "docs", "src"])
        #expect(kids.first { $0.name == "docs" }?.ignored == true)
        #expect(kids.first { $0.name == "build" }?.ignored == false)
        let inside = ProjectTree.children(of: root.appendingPathComponent("docs"), root: root, rules: rules, includeGitIgnored: true)
        #expect(inside.map(\.ignored) == [true])
        #expect(!ProjectTree.children(of: root, root: root, rules: rules).map(\.name).contains("docs"))
        #expect(ProjectTree.fileCount(root: root, rules: rules) == 3)
    }

    @Test func placeReordersAndPersists() {
        let tmp = TempDir()
        let store = ProjectStore(directories: tmp.directories)
        let ids = ["a", "b", "c"].map { store.add(tmp.mkdir($0)).id }
        store.place(ids[2], before: ids[0])
        store.place(ids[0], before: nil)
        #expect(ProjectStore(directories: tmp.directories).projects.map(\.name) == ["c", "b", "a"])
    }

        @Test func migratesV6ReadOnly() throws {
        let tmp = TempDir()
        let legacy = tmp.mkdir("FileOne")
        let projDir = tmp.mkdir("old-project")
        let lib = LibraryFixture(tmp)
        let inLib = lib.write("notes/n.md", "n")
        let outside = tmp.write("elsewhere/e.md", "e")
        let json = """
        {"projects":[{"id":"\(UUID().uuidString)","ref":{"path":"\(projDir.path)"}}],
         "recents":[{"ref":{"path":"\(inLib.path)"},"lastOpened":10},{"ref":{"path":"\(outside.path)"},"lastOpened":20}]}
        """
        try Data(json.utf8).write(to: legacy.appendingPathComponent("library.json"))
        let before = try Data(contentsOf: legacy.appendingPathComponent("library.json"))
        let data = try #require(V6Data.load(from: legacy))
        let projects = ProjectStore(directories: tmp.directories)
        #expect(projects.migrateV6(from: data) == 1)
        #expect(projects.migrateV6(from: data) == 0)
        #expect(projects.projects.first?.name == "old-project")
        let recents = RecentsStore(directories: tmp.directories)
        recents.migrateV6(data, libraryRoot: lib.root, identity: lib.identity)
        #expect(recents.entries.count == 2)
        #expect(recents.entries[0].isExternal && recents.entries[0].path == outside.path)
        #expect(recents.entries[1].fileID == lib.identity.existingID(for: inLib) && recents.entries[1].path == "notes/n.md")
        #expect(try Data(contentsOf: legacy.appendingPathComponent("library.json")) == before)
    }
}

@Suite @MainActor struct RecentsSessionDraftTests {
    @Test func recentsDedupeLimitAndClear() {
        let tmp = TempDir()
        let store = RecentsStore(directories: tmp.directories)
        let ids = (0..<210).map { _ in UUID() }
        for (i, id) in ids.enumerated() { store.note(fileID: id, path: "f\(i).md") }
        #expect(store.entries.count == 200)
        store.note(fileID: ids[205], path: "moved.md")
        #expect(store.entries.count == 200 && store.entries[0].path == "moved.md")
        #expect(store.entries.filter { $0.fileID == ids[205] }.count == 1)
        store.remove(fileID: ids[205])
        store.updatePath(fileID: ids[209], to: "renamed.md")
        let reloaded = RecentsStore(directories: tmp.directories)
        #expect(reloaded.entries.count == 199 && reloaded.entries[0].path == "renamed.md")
        reloaded.clear()
        #expect(RecentsStore(directories: tmp.directories).entries.isEmpty)
    }

    @Test func sessionRoundTripAndHistoryTrim() throws {
        let tmp = TempDir()
        let store = SessionStore(directories: tmp.directories)
        #expect(store.load().windows.isEmpty)
        let fileID = UUID()
        var w = WindowSession(sidebarWidth: 248)
        w.history = (0..<60).map { i in
            HistoryEntry(location: NavLocation(kind: .document, fileID: fileID, path: "a/\(i).md"),
                         snapshot: ["scrollY": .number(Double(i)), "sel": .array([.string("c1")])])
        }
        w.historyIndex = 59
        let snap = SessionSnapshot(windows: [w], files: [fileID.uuidString: FileViewState(zoom: 1.2, editing: true)],
                                   boards: ["b": BoardViewState(camera: Camera(x: 1, y: 2, z: 0.5), selection: ["n1"])],
                                   projects: ["p": ProjectViewState(selectedPath: "docs/a.md", expanded: ["docs"], outlineCollapsed: true)])
        try store.save(snap)
        let loaded = store.load()
        #expect(loaded.windows[0].history.count == 50 && loaded.windows[0].historyIndex == 49)
        #expect(loaded.windows[0].current?.snapshot["scrollY"] == .number(59))
        #expect(loaded.boards["b"]?.camera?.z == 0.5 && loaded.projects["p"]?.outlineCollapsed == true)
        #expect(loaded.files[fileID.uuidString]?.zoom == 1.2)
    }

    @Test func draftsSaveLoadRemove() throws {
        let tmp = TempDir()
        let drafts = DraftStore(directories: tmp.directories)
        let id = UUID().uuidString
        try drafts.save(Draft(fileID: id, text: "草稿", cursor: 3))
        try drafts.save(Draft(fileID: "prj:P:docs/a.md", text: "p"))
        #expect(drafts.load(id)?.text == "草稿" && drafts.load(id)?.cursor == 3)
        #expect(drafts.load("prj:P:docs/a.md")?.text == "p")
        #expect(Set(drafts.allIDs()).count == 2)
        #expect(FileManager.default.fileExists(atPath: tmp.path("AppSupport/King/drafts/\(id).draft").path))
        drafts.remove(id)
        #expect(drafts.load(id) == nil)
    }
}
