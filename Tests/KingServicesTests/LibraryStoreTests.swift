import Testing
import Foundation
@testable import KingServices

@Suite @MainActor struct LibraryStoreTests {
    @Test func firstRunCreatesInboxWelcomeAndPrivateFolder() throws {
        let tmp = TempDir()
        let store = LibraryStore(root: tmp.path("King"))
        #expect(try store.initializeIfNeeded() == true)
        #expect(tmp.exists("King/\(KingLayout.inboxName)"))
        #expect(tmp.exists("King/.king"))
        #expect(tmp.read("King/\(KingLayout.welcomeName)")?.hasPrefix(KingLayout.welcomeContent.prefix(12)) == true)
        let welcome = try #require(store.item(at: tmp.path("King/\(KingLayout.welcomeName)")))
        #expect(welcome.meta.pinned && welcome.meta.emoji == "👋" && welcome.accent == .teal)
        // Second run doesn't recreate deleted content.
        try FileManager.default.removeItem(at: tmp.path("King/\(KingLayout.welcomeName)"))
        try FileManager.default.createDirectory(at: tmp.path("King/Notes"), withIntermediateDirectories: true)
        #expect(try store.initializeIfNeeded() == false)
        #expect(!tmp.exists("King/\(KingLayout.welcomeName)"))
    }

    @Test func listingHidesPrivateAndDotFiles() throws {
        let tmp = TempDir()
        let store = LibraryStore(root: tmp.path("King"))
        try store.initializeIfNeeded()
        tmp.write("King/.hidden", "h")
        tmp.write("King/.DS_Store", "")
        tmp.write("King/a.json", "{}")
        var names = Set(try store.items().map(\.name))
        #expect(names == [KingLayout.inboxName, KingLayout.welcomeName, "a.json"])
        store.showHiddenFiles = true
        names = Set(try store.items().map(\.name))
        #expect(names.contains(".hidden") && !names.contains(".king") && !names.contains(".DS_Store"))
    }

    @Test func itemsCarryTypeSizeAndChildCount() throws {
        let tmp = TempDir()
        let store = LibraryStore(root: tmp.mkdir("K"))
        tmp.write("K/d/a.md", "# A"); tmp.write("K/d/b.png", "png"); tmp.write("K/d/.x", "")
        tmp.write("K/c.kcanvas", "{}"); tmp.write("K/f.kflow", "{}"); tmp.write("K/s.css", "a{}")
        tmp.write("K/z.zip", "zz"); tmp.write("K/n.txt", "hello")
        let items = Dictionary(uniqueKeysWithValues: try store.items().map { ($0.name, $0) })
        #expect(items["d"]?.type == .folder && items["d"]?.childCount == 2)
        #expect(items["c.kcanvas"]?.type == .canvas)
        #expect(items["f.kflow"]?.type == .flow)
        #expect(items["s.css"]?.type == .css)
        #expect(items["z.zip"]?.type == .other)
        #expect(items["n.txt"]?.type == .txt && items["n.txt"]?.size == 5)
        // Ids are stable across listings.
        #expect(try store.items().first { $0.name == "d" }?.id == items["d"]?.id)
    }

    @Test func itemTypeMapping() {
        #expect(ItemType.forFileName("a.MD") == .md)
        #expect(ItemType.forFileName("a.ts") == .js)
        #expect(ItemType.forFileName("a.jpeg") == .png)
        #expect(ItemType.forFileName("a.htm") == .html)
        #expect(ItemType.forFileName("a.log") == .txt)
        #expect(ItemType.forFileName("a.swift") == .txt)
        #expect(ItemType.forFileName("a.docx") == .other)
    }

    @Test func sortingAndSections() {
        let now = Date()
        func item(_ name: String, _ type: ItemType, age: Double, created: Double = 0, pinned: Bool = false, cover: Bool = false) -> LibraryItem {
            LibraryItem(id: UUID(), url: URL(fileURLWithPath: "/l/\(name)"), name: name, type: type,
                        created: now.addingTimeInterval(-created), modified: now.addingTimeInterval(-age), size: 0,
                        childCount: type == .folder ? 0 : nil,
                        meta: ItemMeta(pinned: pinned, cover: cover ? .art("dusk") : nil))
        }
        let a = item("a10.md", .md, age: 5, created: 1)
        let b = item("a2.md", .md, age: 1, created: 9)
        let f1 = item("F", .folder, age: 3)
        let f2 = item("E", .folder, age: 9, pinned: true)
        let p1 = item("plan.md", .md, age: 7, pinned: true, cover: true)
        let p2 = item("board.kcanvas", .canvas, age: 8, pinned: true)
        let p3 = item("x.kflow", .flow, age: 9, pinned: true)
        let all = [a, b, f1, f2, p1, p2, p3]

        #expect(LibrarySorting.sort([a, b], by: .modified).map(\.name) == ["a2.md", "a10.md"])
        #expect(LibrarySorting.sort([a, b], by: .name).map(\.name) == ["a2.md", "a10.md"])
        #expect(LibrarySorting.sort([a, b], by: .created).map(\.name) == ["a10.md", "a2.md"])
        #expect(LibrarySorting.sort([a, b, f1], by: .manual, manualOrder: [f1.id, a.id]).map(\.name) == ["F", "a10.md", "a2.md"])
        #expect(LibrarySorting.sort([a, p1], by: .modified, pinnedFirst: true).first?.name == "plan.md")

        let s = LibrarySorting.sections(all, by: .modified)
        #expect(s.pinned.map(\.name) == ["plan.md", "board.kcanvas", "x.kflow"])
        #expect(s.folders.map(\.name) == ["E", "F"])          // pinned folder first, not in pinned section
        #expect(s.documents.map(\.name) == ["a2.md", "a10.md"])
        #expect(s.wideIDs == [p1.id, p2.id])
        #expect(Set(s.all.map(\.id)).count == all.count)
        let merged = s.mergingPinned   // Space page: no pinned section, nothing lost
        #expect(merged.pinned.isEmpty && merged.wideIDs.isEmpty)
        #expect(merged.documents.map(\.name) == ["plan.md", "board.kcanvas", "x.kflow", "a2.md", "a10.md"])
        #expect(Set(merged.all.map(\.id)) == Set(s.all.map(\.id)))
    }

    @Test func listReorderPlacesBeforeTarget() {
        #expect(ListReorder.place("c", before: "a", in: ["a", "b", "c"]) == ["c", "a", "b"])
        #expect(ListReorder.place("a", before: "c", in: ["a", "b", "c"]) == ["b", "a", "c"])
        #expect(ListReorder.place("a", before: nil, in: ["a", "b", "c"]) == ["b", "c", "a"])
        #expect(ListReorder.place("a", before: "a", in: ["a", "b"]) == ["a", "b"])
        #expect(ListReorder.place("a", before: "x", in: ["a", "b"]) == ["a", "b"])
        #expect(ListReorder.place("x", before: "a", in: ["a", "b"]) == ["a", "b"])
    }

    @Test func folderOrderIsSharedAndPersisted() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("K")
        for n in ["A", "B", "C"] { tmp.mkdir("K/\(n)") }
        tmp.write("K/x.md")
        let store = LibraryStore(root: root)
        func names(_ s: LibraryStore) -> [String] { s.subfolders().map(\.name).filter { ["A", "B", "C", "D", "B2"].contains($0) } }
        #expect(names(store) == ["A", "B", "C"])
        #expect(!store.hasFolderOrder(in: root))
        store.placeFolder(tmp.path("K/C"), before: tmp.path("K/A"), in: root)
        #expect(names(store) == ["C", "A", "B"])
        // Sidebar and gallery agree in every sort mode, and dragging doesn't change the mode.
        #expect(store.sortMode(of: root).mode == .modified)
        for mode in SortMode.allCases {
            store.setSort(mode, for: root)
            #expect(try store.sections(in: root).folders.map(\.id) == store.subfolders().map(\.id))
            #expect(try store.sortedItems(in: root).filter(\.isFolder).map(\.id) == store.subfolders().map(\.id))
        }
        // New folders go last; a rename keeps the place.
        tmp.mkdir("K/D")
        try store.rename(tmp.path("K/A"), to: "B2")
        #expect(names(store) == ["C", "B2", "B", "D"])
        let reopened = LibraryStore(root: root)
        #expect(names(reopened) == ["C", "B2", "B", "D"])
        reopened.resetFolderOrder(in: root)
        #expect(names(LibraryStore(root: root)) == ["B", "B2", "C", "D"])
    }

    @Test func movedFolderCanBePlacedAndReturnsToItsSpot() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("K")
        for n in ["A", "B", "C", "P/x", "P/y"] { tmp.mkdir("K/\(n)") }
        let store = LibraryStore(root: root)
        let parent = tmp.path("K/P")
        store.placeFolder(tmp.path("K/C"), before: tmp.path("K/A"), in: root)
        let moved = try store.move(tmp.path("K/C"), into: parent)
        store.placeFolder(moved, before: tmp.path("K/P/y"), in: parent)
        #expect(store.subfolders(of: parent).map(\.name) == ["x", "C", "y"])
        try store.move(moved, into: root)
        #expect(store.subfolders().map(\.name).filter { $0.count == 1 } == ["C", "A", "B", "P"])
    }

    @Test func folderSortSettingsArePersisted() throws {
        let tmp = TempDir()
        let root = tmp.mkdir("K")
        let store = LibraryStore(root: root)
        let sub = tmp.mkdir("K/sub")
        store.setSort(.name, pinnedFirst: true, for: sub)
        store.setSort(.created, for: root)
        let reopened = LibraryStore(root: root)
        #expect(reopened.sortMode(of: sub).mode == .name)
        #expect(reopened.sortMode(of: sub).pinnedFirst)
        #expect(reopened.sortMode(of: root).mode == .created)
    }

    @Test func switchRootLoadsOrInitializes() throws {
        let tmp = TempDir()
        let store = LibraryStore(root: tmp.path("A"))
        try store.initializeIfNeeded()
        let pinnedID = try #require(store.item(at: tmp.path("A/\(KingLayout.welcomeName)"))?.id)
        try store.switchRoot(to: tmp.path("B"))
        #expect(tmp.exists("B/.king") && tmp.exists("B/\(KingLayout.inboxName)"))
        try store.switchRoot(to: tmp.path("A"))
        #expect(store.metadata.meta(for: pinnedID).pinned)
        #expect(store.pinnedItems().map(\.name) == [KingLayout.welcomeName])
    }
}
