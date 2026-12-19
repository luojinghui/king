import Testing
import Foundation
@testable import KingServices

@Suite struct BoardTests {
    static func samples() throws -> [String: Data] {
        let all = try JSONDecoder().decode([String: JSONValue].self, from: Data(sampleBoardsJSON.utf8))
        return try all.mapValues { try JSONEncoder().encode($0) }
    }

    /// Compares JSON structurally (number formatting and key order don't matter).
    static func sameJSON(_ a: Data, _ b: Data) throws -> Bool {
        let x = try JSONSerialization.jsonObject(with: a) as! NSObject
        let y = try JSONSerialization.jsonObject(with: b) as! NSObject
        return x.isEqual(y)
    }

    @Test func prototypeBoardsRoundTripLosslessly() throws {
        for (name, data) in try Self.samples() {
            let doc = try BoardCodec.decode(data)
            let out = try BoardCodec.encode(doc)
            #expect(try Self.sameJSON(data, out), "round trip changed \(name)")
            #expect(try BoardCodec.decode(out) == doc)
        }
    }

    @Test func decodesAllNodeKinds() throws {
        let s = try Self.samples()
        let canvas = try BoardCodec.decode(try #require(s["产品构思.kcanvas"]))
        #expect(canvas.kind == .canvas && canvas.camera == Camera(x: 60, y: 80, z: 0.8))
        #expect(canvas.nodes.count == 15 && canvas.edges.count == 5)
        #expect(Set(canvas.nodes.map(\.kind)) == ["text", "idea", "frame", "card", "sticky", "html"])
        #expect(canvas.edges[2].dash == true && canvas.edges[0].dash == nil)
        guard case .sticky(let sticky) = canvas.nodes[5] else { Issue.record("not sticky"); return }
        #expect(sticky.t == "目录是空间，\n文档是卡片。" && sticky.color == .yellow)
        #expect(canvas.references.count == 7)
        #expect(canvas.references.last?.ref == .project(project: "P-xy-web", path: "docs/设计规范.md"))
        #expect(canvas.references.last?.ref.key == "prj:P-xy-web:docs/设计规范.md")

        let flow = try BoardCodec.decode(try #require(s["路线规划.kflow"]))
        guard case .mind(let mind) = flow.nodes[0], case .flow(let fl) = flow.nodes[1],
              case .seq(let seq) = flow.nodes[2] else { Issue.record("diagram kinds"); return }
        #expect(mind.tree.c.count == 4 && mind.dir == .right && mind.tree.c[0].c.map(\.t) == ["目录树", "卡片画廊", "置顶 / 颜色"])
        #expect(fl.flow.edges[1] == FlowEdge(from: "b", fromSide: .t, to: "c", toSide: .l, label: "文库"))
        #expect(fl.flow.edges[0].label == nil)
        #expect(seq.seq.msgs[3] == SeqMsg(from: 3, to: 2, label: "url", isReturn: true))
        #expect(seq.seq.msgs[0].isReturn == nil)
        guard case .unknown(let raw) = flow.nodes.last else { Issue.record("unknown kept"); return }
        #expect(raw["k"] == .string("shape") && flow.nodes.last?.id == "x1")
    }

    @Test func inkRoundTripAndMalformedSamples() throws {
        let json = #"{"format":"king.board","version":1,"kind":"canvas","nodes":[{"id":"i1","k":"ink","x":-15.5,"y":5,"brush":"marker","color":"yellow","width":20,"opacity":0.4,"points":[[0,0],[12.5,-2]]},{"id":"label","k":"text","t":"Title","x":0,"y":0,"size":38,"bold":true,"color":"blue"},{"id":"bad","k":"ink","x":0,"y":0,"brush":"pen","color":"ink","width":4,"opacity":1,"points":[[1]]}],"edges":[]}"#
        let data = Data(json.utf8)
        let board = try BoardCodec.decode(data)
        guard case .ink(let ink) = board.nodes.first else { Issue.record("missing ink"); return }
        #expect(ink.points == [[0, 0], [12.5, -2]])
        #expect(ink.opacity == 0.4 && board.references.isEmpty)
        guard case .unknown = board.nodes.last else { Issue.record("invalid ink should be preserved"); return }
        #expect(try Self.sameJSON(data, BoardCodec.encode(board)))
    }

    @Test func resizedStickyKeepsItsSize() throws {
        let json = #"{"format":"king.board","version":1,"kind":"canvas","nodes":[{"id":"s","k":"sticky","x":0,"y":0,"t":"a","color":"blue","w":260,"h":180}],"edges":[]}"#
        let board = try BoardCodec.decode(Data(json.utf8))
        guard case .sticky(let sticky) = board.nodes.first else { Issue.record("not sticky"); return }
        #expect(sticky.w == 260 && sticky.h == 180)
        #expect(try Self.sameJSON(BoardCodec.encode(board), Data(json.utf8)))
    }

    @Test func prototypeNumericReturnFlagIsAccepted() throws {
        let json = #"{"format":"king.board","version":1,"kind":"flow","nodes":[{"id":"q","k":"seq","x":0,"y":0,"title":"t","seq":{"parts":["a","b"],"msgs":[[1,0,"r",1]]}}],"edges":[]}"#
        let doc = try BoardCodec.decode(Data(json.utf8))
        guard case .seq(let s) = doc.nodes[0] else { Issue.record(); return }
        #expect(s.seq.msgs[0].isReturn == true)
    }

    @Test func migrationsRunInOrderAndFutureVersionsAreRejected() throws {
        let v0 = #"{"format":"king.board","version":0,"kind":"canvas","items":[{"id":"a","k":"idea","x":1,"y":2,"t":"hi"}],"edges":[]}"#
        let migrations: [Int: BoardCodec.Migration] = [0: { raw in
            guard case .object(var o) = raw else { return raw }
            o["nodes"] = o.removeValue(forKey: "items")
            return .object(o)
        }]
        let doc = try BoardCodec.decode(Data(v0.utf8), migrations: migrations)
        #expect(doc.version == 1 && doc.nodes.map(\.id) == ["a"])
        #expect(throws: BoardCodecError.unsupportedVersion(0)) { try BoardCodec.decode(Data(v0.utf8)) }
        let v9 = #"{"format":"king.board","version":9,"kind":"canvas","nodes":[],"edges":[]}"#
        #expect(throws: BoardCodecError.unsupportedVersion(9)) { try BoardCodec.decode(Data(v9.utf8)) }
        #expect(throws: BoardCodecError.notABoard) { try BoardCodec.decode(Data(#"{"format":"other"}"#.utf8)) }
    }

    @Test func referenceIndexScansAndUpdatesIncrementally() async throws {
        let tmp = TempDir()
        let root = tmp.mkdir("Lib")
        let s = try Self.samples()
        let canvasURL = root.appendingPathComponent("产品设计/2026/产品构思.kcanvas")
        try FileManager.default.createDirectory(at: canvasURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try s["产品构思.kcanvas"]!.write(to: canvasURL)
        let flowURL = root.appendingPathComponent("路线规划.kflow")
        try s["路线规划.kflow"]!.write(to: flowURL)
        tmp.write("Lib/.king/trash/ignored.kcanvas", String(decoding: s["产品构思.kcanvas"]!, as: UTF8.self))

        let canvas = try BoardCodec.read(canvasURL)
        guard case .card(let c1) = canvas.nodes[3], let planID = c1.ref.libraryID else { Issue.record(); return }

        let index = ReferenceIndex()
        await index.scan(root: root)
        let refs = await index.references(toLibraryFile: planID)
        #expect(refs.map(\.nodeID).sorted() == ["c1", "c1"])
        #expect(Set(refs.map { $0.board.lastPathComponent }) == ["产品构思.kcanvas", "路线规划.kflow"])
        #expect(await index.references(to: .project(project: "P-xy-web", path: "docs/设计规范.md")).count == 1)

        // Save the flow board without its card → incremental update.
        var flow = try BoardCodec.read(flowURL)
        flow.nodes.removeAll { $0.id == "c1" }
        try BoardCodec.write(flow, to: flowURL)
        await index.update(board: flowURL, document: flow)
        #expect(await index.references(toLibraryFile: planID).map(\.board.lastPathComponent) == ["产品构思.kcanvas"])

        let moved = root.appendingPathComponent("Boards/产品构思.kcanvas")
        await index.boardMoved(from: canvasURL, to: moved)
        #expect(await index.references(toLibraryFile: planID).first?.board.lastPathComponent == "产品构思.kcanvas")
        #expect(await index.references(inBoard: moved).count == 7)
        await index.remove(board: moved)
        #expect(await index.references(toLibraryFile: planID).isEmpty)
    }
}
