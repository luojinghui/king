import Testing
import Foundation
@testable import KingServices

@Suite struct MetadataTests {
    @Test func roundTripAndOnDiskShape() throws {
        let f = LibraryFixture()
        let id = UUID()
        let other = UUID()
        f.metadata.set(ItemMeta(pinned: true, color: .blue, cover: .art("dusk"), tags: ["v7", "方案"], emoji: "✏️",
                                desc: "说明", sort: .manual, pinnedFirst: true, order: [other]), for: id)
        let reloaded = MetadataStore(root: f.root)
        let m = reloaded.meta(for: id)
        #expect(m.pinned && m.color == .blue && m.cover == .art("dusk") && m.tags == ["v7", "方案"])
        #expect(m.emoji == "✏️" && m.desc == "说明" && m.sort == .manual && m.pinnedFirst == true && m.order == [other])
        let json = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: f.url(".king/meta.json")))
        #expect(json["version"] == .number(1))
        #expect(json["items"]?[id.uuidString]?["cover"] == .string("art:dusk"))
        #expect(json["items"]?[id.uuidString]?["sort"] == .string("manual"))
        #expect(CoverRef(rawValue: "file:\(id.uuidString)") == .file(id))
        #expect(CoverRef(rawValue: "first-image") == .firstImage)
    }

    @Test func readsSpecExampleWithoutStamps() throws {
        let f = LibraryFixture()
        let id = UUID()
        let json = #"{"version":1,"items":{"\#(id.uuidString)":{"pinned":true,"color":"blue","cover":"art:dusk","tags":["v7"],"emoji":null}}}"#
        try FileManager.default.createDirectory(at: f.url(".king"), withIntermediateDirectories: true)
        try Data(json.utf8).write(to: f.url(".king/meta.json"))
        let store = MetadataStore(root: f.root)
        #expect(store.meta(for: id).pinned && store.meta(for: id).color == .blue)
    }

    @Test func fieldLevelLastWriterWinsAcrossWriters() throws {
        let f = LibraryFixture()
        let id = UUID()
        let deviceA = MetadataStore(root: f.root)
        let deviceB = MetadataStore(root: f.root)
        deviceA.now = { Date(timeIntervalSince1970: 100) }
        deviceB.now = { Date(timeIntervalSince1970: 200) }
        deviceA.update(id) { $0.color = .rose; $0.pinned = true }   // A writes color + pinned
        deviceB.update(id) { $0.desc = "from B" }                    // B (stale memory) writes desc only
        let merged = MetadataStore(root: f.root).meta(for: id)
        #expect(merged.color == .rose && merged.pinned && merged.desc == "from B")
        // Newer write wins per field; older write of a different field survives.
        deviceA.now = { Date(timeIntervalSince1970: 300) }
        deviceA.update(id) { $0.color = .green }
        deviceB.update(id) { $0.emoji = "🌙" }   // stamp 200 < 300 for color, but B doesn't touch color
        let final = MetadataStore(root: f.root).meta(for: id)
        #expect(final.color == .green && final.emoji == "🌙" && final.desc == "from B")
    }

    @Test func absorbsSyncConflictCopies() throws {
        let f = LibraryFixture()
        let id = UUID(), id2 = UUID()
        let store = MetadataStore(root: f.root)
        store.now = { Date(timeIntervalSince1970: 100) }
        store.update(id) { $0.color = .blue; $0.tags = ["a"] }
        // Another device's version, saved by the sync service as "meta 2.json".
        let conflict = """
        {"version":1,"items":{
          "\(id.uuidString)":{"color":"amber","emoji":"📚","_t":{"color":50,"emoji":150}},
          "\(id2.uuidString)":{"pinned":true,"_t":{"pinned":120}}}}
        """
        try Data(conflict.utf8).write(to: f.url(".king/meta 2.json"))
        try Data(conflict.utf8).write(to: f.url(".king/meta (1).json"))
        let reopened = MetadataStore(root: f.root)
        let m = reopened.meta(for: id)
        #expect(m.color == .blue)        // ours (100) beats conflict (50)
        #expect(m.emoji == "📚")         // only in conflict copy
        #expect(m.tags == ["a"])
        #expect(reopened.meta(for: id2).pinned)
        #expect(!f.exists(".king/meta 2.json") && !f.exists(".king/meta (1).json"))
        #expect(MetadataStore.isConflictCopy("meta 2.json") && !MetadataStore.isConflictCopy("meta.json"))
    }

    @Test func removeTombstonesFields() {
        let f = LibraryFixture()
        let id = UUID()
        f.metadata.update(id) { $0.pinned = true }
        f.metadata.remove(id)
        #expect(MetadataStore(root: f.root).meta(for: id).isEmpty)
        #expect(f.metadata.pinnedIDs.isEmpty)
    }
}
