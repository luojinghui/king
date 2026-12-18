import Testing
import Foundation
@testable import KingServices

@Suite struct ContentSearchTests {
    @Test func findsFirstLineCaseInsensitiveAndSkipsBinary() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.swift"), b = dir.appendingPathComponent("b.bin")
        let c = dir.appendingPathComponent("c.md"), d = dir.appendingPathComponent("d.txt")
        try Data("let x = 1\n  func HelloWorld() {}\n".utf8).write(to: a)
        try Data([0x68, 0x65, 0x6C, 0x6C, 0x6F, 0x00, 0x77]).write(to: b)
        try Data("# 标题\n\n这里写着项目搜索的说明\n".utf8).write(to: c)
        try Data("nothing here\n".utf8).write(to: d)
        func file(_ u: URL) -> ContentSearch.File {
            ContentSearch.File(key: u.lastPathComponent, url: u, size: Int64((try? Data(contentsOf: u).count) ?? 0))
        }
        let files = [a, b, c, d].map(file)

        let hits = ContentSearch.search(files, query: "helloworld")
        #expect(hits.keys.sorted() == ["a.swift"])
        #expect(hits["a.swift"] == ContentSearchHit(line: 2, snippet: "func HelloWorld() {}"))

        let zh = ContentSearch.search(files, query: "项目搜索")
        #expect(zh["c.md"]?.line == 3)
        #expect(ContentSearch.search(files, query: "hello").keys.sorted() == ["a.swift"])
        #expect(ContentSearch.search(files, query: "missing").isEmpty)
        #expect(ContentSearch.search(files, query: "e", limit: 1).count == 1)
    }

    /// Index sizes can be stale (file was empty, or edited, when indexed); the bytes on disk decide.
    @Test func ignoresStaleIndexedSizeAndFindsManyFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        var files: [ContentSearch.File] = []
        for i in 0..<800 {
            let u = dir.appendingPathComponent("f\(i).ts")
            try Data("// 会议 \(i)\n".utf8).write(to: u)
            files.append(ContentSearch.File(key: u.lastPathComponent, url: u, size: 0))
        }
        #expect(ContentSearch.search(files, query: "会议").count == 800)
    }
}
