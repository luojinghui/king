import Foundation

// Swift mirror of the board schema in web/src/bridge/schema.ts (09-data §4). Keep both in sync.

/// Reference to a file: library refs key by stable UUID (path is a hint); project refs by project id + path.
public enum FileRef: Codable, Hashable, Sendable {
    case library(id: String, path: String)
    case project(project: String, path: String)

    enum CodingKeys: String, CodingKey { case scope, id, project, path }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let scope = try c.decode(String.self, forKey: .scope)
        let path = try c.decode(String.self, forKey: .path)
        switch scope {
        case "library": self = .library(id: try c.decode(String.self, forKey: .id), path: path)
        case "project": self = .project(project: try c.decode(String.self, forKey: .project), path: path)
        default: throw DecodingError.dataCorruptedError(forKey: .scope, in: c, debugDescription: "unknown scope \(scope)")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .library(let id, let path):
            try c.encode("library", forKey: .scope); try c.encode(id, forKey: .id); try c.encode(path, forKey: .path)
        case .project(let project, let path):
            try c.encode("project", forKey: .scope); try c.encode(project, forKey: .project); try c.encode(path, forKey: .path)
        }
    }

    /// Same as `refKey()` in schema.ts: `lib:<id>` / `prj:<project>:<path>`.
    public var key: String {
        switch self {
        case .library(let id, _): return "lib:\(id)"
        case .project(let p, let path): return "prj:\(p):\(path)"
        }
    }

    public var path: String {
        switch self { case .library(_, let p), .project(_, let p): return p }
    }

    /// Library file id, when this is a library reference with a valid UUID.
    public var libraryID: UUID? {
        if case .library(let id, _) = self { return UUID(uuidString: id) }
        return nil
    }
}

public struct Camera: Codable, Hashable, Sendable {
    public var x: Double
    public var y: Double
    public var z: Double
    public init(x: Double, y: Double, z: Double) { self.x = x; self.y = y; self.z = z }
}

public enum MindDir: String, Codable, Sendable { case right, down, outline }

public struct MindTopic: Codable, Hashable, Sendable {
    public var id: String
    public var t: String
    public var c: [MindTopic]
    public var collapsed: Bool?
    public init(id: String, t: String, c: [MindTopic] = [], collapsed: Bool? = nil) {
        self.id = id; self.t = t; self.c = c; self.collapsed = collapsed
    }
}

public enum FlowNodeKind: String, Codable, Sendable { case start, end, proc, dec }
public enum Side: String, Codable, Sendable { case l, r, t, b }

public struct FlowNode: Codable, Hashable, Sendable {
    public var id: String
    public var k: FlowNodeKind
    public var x: Double, y: Double, w: Double, h: Double
    public var t: String
}

/// `[from, fromSide, to, toSide, label?]`
public struct FlowEdge: Codable, Hashable, Sendable {
    public var from: String
    public var fromSide: Side
    public var to: String
    public var toSide: Side
    public var label: String?

    public init(from: String, fromSide: Side, to: String, toSide: Side, label: String? = nil) {
        self.from = from; self.fromSide = fromSide; self.to = to; self.toSide = toSide; self.label = label
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        from = try c.decode(String.self)
        fromSide = try c.decode(Side.self)
        to = try c.decode(String.self)
        toSide = try c.decode(Side.self)
        label = c.isAtEnd ? nil : try c.decodeIfPresent(String.self)
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(from); try c.encode(fromSide); try c.encode(to); try c.encode(toSide)
        if let label { try c.encode(label) }
    }
}

public struct FlowGraph: Codable, Hashable, Sendable {
    public var nodes: [FlowNode]
    public var edges: [FlowEdge]
}

/// `[fromParticipant, toParticipant, label, isReturn?]`
public struct SeqMsg: Codable, Hashable, Sendable {
    public var from: Int
    public var to: Int
    public var label: String
    public var isReturn: Bool?

    public init(from: Int, to: Int, label: String, isReturn: Bool? = nil) {
        self.from = from; self.to = to; self.label = label; self.isReturn = isReturn
    }

    public init(from decoder: Decoder) throws {
        var c = try decoder.unkeyedContainer()
        from = try c.decode(Int.self)
        to = try c.decode(Int.self)
        label = try c.decode(String.self)
        if c.isAtEnd { isReturn = nil }
        else if let b = try? c.decode(Bool.self) { isReturn = b }
        else if let n = try? c.decode(Int.self) { isReturn = n != 0 }   // prototype used 1 for true
        else { isReturn = nil }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.unkeyedContainer()
        try c.encode(from); try c.encode(to); try c.encode(label)
        if let isReturn { try c.encode(isReturn) }
    }
}

public struct SeqDiagram: Codable, Hashable, Sendable {
    public var parts: [String]
    public var msgs: [SeqMsg]
    /// Participant tints (`Accent` raw values, parallel to `parts`). Kept as strings so an unknown value never fails the board.
    public var colors: [String]?
}

/// A board node. `k` is the discriminator; unknown kinds are kept verbatim (`.unknown`) and skipped by renderers.
public enum BoardNode: Codable, Hashable, Sendable {
    case ink(Ink)
    case frame(Frame)
    case idea(Idea)
    case text(Text)
    case sticky(Sticky)
    case card(Card)
    case html(Html)
    case mind(Mind)
    case flow(Flow)
    case seq(Seq)
    /// Node of a kind this version doesn't know; round-trips unchanged.
    case unknown(JSONValue)

    /// Freehand samples are local to (x, y), in board units. Colors belong to the ink palette.
    public struct Ink: Codable, Hashable, Sendable {
        public var id: String
        public var x: Double
        public var y: Double
        public var brush: String
        public var color: String
        public var width: Double
        public var opacity: Double
        public var points: [[Double]]
    }
    public struct Frame: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double
        public var w: Double; public var h: Double; public var title: String; public var color: Accent
        public var collapsed: Bool?
    }
    public struct Idea: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var t: String; public var sub: String?
    }
    public struct Text: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var t: String
        public var sub: String?; public var w: Double?
        // Keep the original lettering aligned with overlaid annotations after a save.
        public var size: Double?; public var bold: Bool?; public var color: String?
    }
    public struct Sticky: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var t: String; public var color: StickyColor
        /// Resized size (default 190 × 150).
        public var w: Double?; public var h: Double?
    }
    public struct Card: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var ref: FileRef; public var w: Double?
        /// Resized height (default 256).
        public var h: Double?
        public init(id: String, x: Double, y: Double, ref: FileRef, w: Double? = nil, h: Double? = nil) {
            self.id = id; self.x = x; self.y = y; self.ref = ref; self.w = w; self.h = h
        }
    }
    public struct Html: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var ref: FileRef
        public var w: Double?; public var h: Double?
    }
    public struct Mind: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var title: String
        public var dir: MindDir; public var color: Accent?; public var tree: MindTopic
        /// Resized box; content scales to fit (absent = auto-layout size).
        public var w: Double?; public var h: Double?
    }
    public struct Flow: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var title: String
        public var color: Accent?; public var flow: FlowGraph
        public var w: Double?; public var h: Double?
    }
    public struct Seq: Codable, Hashable, Sendable {
        public var id: String; public var x: Double; public var y: Double; public var title: String
        public var color: Accent?; public var seq: SeqDiagram
        public var w: Double?; public var h: Double?
    }

    private enum KindKey: String, CodingKey { case k }

    public init(from decoder: Decoder) throws {
        let raw = try JSONValue(from: decoder)
        let kind = raw["k"]?.stringValue ?? ""
        do {
            switch kind {
            case "ink":
                let ink = try raw.decode(Ink.self)
                guard !ink.points.isEmpty, ink.points.allSatisfy({ $0.count == 2 }) else {
                    self = .unknown(raw)
                    return
                }
                self = .ink(ink)
            case "frame": self = .frame(try raw.decode(Frame.self))
            case "idea": self = .idea(try raw.decode(Idea.self))
            case "text": self = .text(try raw.decode(Text.self))
            case "sticky": self = .sticky(try raw.decode(Sticky.self))
            case "card": self = .card(try raw.decode(Card.self))
            case "html": self = .html(try raw.decode(Html.self))
            case "mind": self = .mind(try raw.decode(Mind.self))
            case "flow": self = .flow(try raw.decode(Flow.self))
            case "seq": self = .seq(try raw.decode(Seq.self))
            default: self = .unknown(raw)
            }
        } catch {
            // Malformed known node: keep it verbatim instead of failing the whole board.
            self = .unknown(raw)
        }
    }

    public func encode(to encoder: Encoder) throws {
        func put<T: Encodable>(_ v: T, _ k: String) throws {
            guard case .object(var o) = try JSONValue.from(v) else { return }
            o["k"] = .string(k)
            try JSONValue.object(o).encode(to: encoder)
        }
        switch self {
        case .ink(let v): try put(v, "ink")
        case .frame(let v): try put(v, "frame")
        case .idea(let v): try put(v, "idea")
        case .text(let v): try put(v, "text")
        case .sticky(let v): try put(v, "sticky")
        case .card(let v): try put(v, "card")
        case .html(let v): try put(v, "html")
        case .mind(let v): try put(v, "mind")
        case .flow(let v): try put(v, "flow")
        case .seq(let v): try put(v, "seq")
        case .unknown(let raw): try raw.encode(to: encoder)
        }
    }

    /// Node id (unknown nodes: their `id` field or "").
    public var id: String {
        switch self {
        case .ink(let v): return v.id
        case .frame(let v): return v.id
        case .idea(let v): return v.id
        case .text(let v): return v.id
        case .sticky(let v): return v.id
        case .card(let v): return v.id
        case .html(let v): return v.id
        case .mind(let v): return v.id
        case .flow(let v): return v.id
        case .seq(let v): return v.id
        case .unknown(let raw): return raw["id"]?.stringValue ?? ""
        }
    }

    /// The `k` discriminator.
    public var kind: String {
        switch self {
        case .ink: return "ink"
        case .frame: return "frame"
        case .idea: return "idea"
        case .text: return "text"
        case .sticky: return "sticky"
        case .card: return "card"
        case .html: return "html"
        case .mind: return "mind"
        case .flow: return "flow"
        case .seq: return "seq"
        case .unknown(let raw): return raw["k"]?.stringValue ?? ""
        }
    }

    /// File reference of card / html nodes.
    public var ref: FileRef? {
        switch self {
        case .card(let v): return v.ref
        case .html(let v): return v.ref
        default: return nil
        }
    }
}

public struct BoardEdge: Codable, Hashable, Sendable {
    public var id: String
    public var a: String
    public var b: String
    public var l: String?
    public var dash: Bool?
    public init(id: String, a: String, b: String, l: String? = nil, dash: Bool? = nil) {
        self.id = id; self.a = a; self.b = b; self.l = l; self.dash = dash
    }
}

public enum BoardKind: String, Codable, Sendable { case canvas, flow }

/// Content of a `.kcanvas` / `.kflow` file.
public struct BoardDocument: Codable, Hashable, Sendable {
    public static let formatName = "king.board"
    public static let currentVersion = 1

    public var format: String
    public var version: Int
    public var kind: BoardKind
    public var camera: Camera?
    public var nodes: [BoardNode]
    public var edges: [BoardEdge]

    /// Empty valid board.
    public init(kind: BoardKind, camera: Camera? = nil, nodes: [BoardNode] = [], edges: [BoardEdge] = []) {
        self.format = Self.formatName
        self.version = Self.currentVersion
        self.kind = kind
        self.camera = camera
        self.nodes = nodes
        self.edges = edges
    }

    /// All file references (card and html nodes) with their node ids.
    public var references: [(nodeID: String, ref: FileRef)] {
        nodes.compactMap { n in n.ref.map { (n.id, $0) } }
    }
}

public enum BoardCodecError: Error, Equatable {
    case notABoard
    case unsupportedVersion(Int)
}

/// Reads/writes board files, running version migrations on read.
public enum BoardCodec {
    /// A migration upgrades the raw JSON of version `from` to `from + 1`.
    public typealias Migration = @Sendable (JSONValue) throws -> JSONValue

    /// Registered migrations keyed by source version. Empty while the format is at version 1.
    public static let migrations: [Int: Migration] = [:]

    public static func decode(_ data: Data, migrations: [Int: Migration] = BoardCodec.migrations) throws -> BoardDocument {
        var raw = try JSONDecoder().decode(JSONValue.self, from: data)
        guard raw["format"]?.stringValue == BoardDocument.formatName || raw["format"] == nil,
              case .object = raw else { throw BoardCodecError.notABoard }
        var version = Int(raw["version"]?.doubleValue ?? 1)
        if version > BoardDocument.currentVersion { throw BoardCodecError.unsupportedVersion(version) }
        while version < BoardDocument.currentVersion {
            guard let step = migrations[version] else { throw BoardCodecError.unsupportedVersion(version) }
            raw = try step(raw)
            version += 1
            if case .object(var o) = raw { o["version"] = .number(Double(version)); raw = .object(o) }
        }
        if case .object(var o) = raw, o["format"] == nil { o["format"] = .string(BoardDocument.formatName); raw = .object(o) }
        return try raw.decode(BoardDocument.self)
    }

    public static func encode(_ doc: BoardDocument, pretty: Bool = true) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = pretty ? [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes] : [.sortedKeys, .withoutEscapingSlashes]
        return try enc.encode(doc)
    }

    public static func read(_ url: URL) throws -> BoardDocument { try decode(Data(contentsOf: url)) }

    public static func write(_ doc: BoardDocument, to url: URL) throws {
        try FileIO.atomicWrite(encode(doc), to: url)
    }
}
