import Testing
import Foundation
import FileOneCore
@testable import KingServices

@Suite struct ContentSearchTests {
    private func tempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func file(_ u: URL) -> ContentSearch.File {
        ContentSearch.File(key: u.lastPathComponent, url: u, size: Int64((try? Data(contentsOf: u).count) ?? 0))
    }

    private func run(_ files: [ContentSearch.File], _ q: String, _ o: ContentSearchOptions = .init(),
                     limit: Int = ContentSearch.defaultLimit) throws -> ContentSearchResult {
        ContentSearch.search(files, matcher: try ContentMatcher(query: q, options: o), limit: limit)
    }

    @Test func findsAllMatchesWithPositionsAndSkipsBinary() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.swift"), b = dir.appendingPathComponent("b.bin")
        let c = dir.appendingPathComponent("c.md"), d = dir.appendingPathComponent("d.txt")
        try Data("let x = 1\n  func HelloWorld() { helloworld() }\n".utf8).write(to: a)
        try Data([0x68, 0x65, 0x6C, 0x6C, 0x6F, 0x00, 0x77]).write(to: b)
        try Data("# 标题\n\n这里写着项目搜索的说明，项目搜索\n".utf8).write(to: c)
        try Data("nothing here\n".utf8).write(to: d)
        let files = [a, b, c, d].map(file)

        let r = try run(files, "helloworld")
        #expect(r.files.map(\.key) == ["a.swift"])
        #expect(r.totalMatches == 2)
        let m = r.files[0].matches
        #expect(m[0].line == 2 && m[0].column == 7 && m[0].length == 10)
        #expect(m[0].before == "func " && m[0].match == "HelloWorld" && m[0].after == "() { helloworld() }")
        #expect(m[1].column == 22 && m[1].text == "helloworld")

        let zh = try run(files, "项目搜索")
        #expect(zh.files.first?.matches.map(\.line) == [3, 3])
        #expect(zh.files.first?.matches.map(\.column) == [4, 12])
        #expect(try run(files, "hello").files.map(\.key) == ["a.swift"])
        #expect(try run(files, "missing").files.isEmpty)
        let limited = try run(files, "e", limit: 1)
        #expect(limited.totalMatches == 1 && limited.limitHit)
    }

    @Test func caseWholeWordAndRegex() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        let a = dir.appendingPathComponent("a.ts")
        try Data("peerConnection = 1\nRTCPeerConnection\npeer.peerConnection\r\nfoo(bar)\n".utf8).write(to: a)
        let files = [file(a)]

        #expect(try run(files, "peerConnection").totalMatches == 3)
        #expect(try run(files, "PeerConnection", .init(caseSensitive: true)).totalMatches == 1)
        #expect(try run(files, "peerConnection", .init(wholeWord: true)).totalMatches == 2)
        #expect(try run(files, "foo(", .init(wholeWord: true)).totalMatches == 1)
        let re = try run(files, "^peer\\.\\w+$", .init(regex: true))
        #expect(re.totalMatches == 1)
        #expect(re.files[0].matches[0].line == 3 && re.files[0].matches[0].after.isEmpty)
        #expect(throws: ContentMatcher.Failure.invalidRegex(L("Invalid regular expression", zh: "无效的正则表达式"))) {
            _ = try ContentMatcher(query: "(", options: .init(regex: true))
        }
    }

    /// Index sizes can be stale (file was empty, or edited, when indexed); the bytes on disk decide.
    @Test func ignoresStaleIndexedSizeAndFindsManyFiles() throws {
        let dir = try tempDir()
        defer { try? FileManager.default.removeItem(at: dir) }
        var files: [ContentSearch.File] = []
        for i in 0..<800 {
            let u = dir.appendingPathComponent("f\(i).ts")
            try Data("// 会议 \(i)\n".utf8).write(to: u)
            files.append(ContentSearch.File(key: u.lastPathComponent, url: u, size: 0))
        }
        let r = try run(files, "会议")
        #expect(r.files.count == 800 && !r.limitHit)
        #expect(r.files.first?.key == "f0.ts" && r.files.last?.key == "f799.ts")
    }

    @Test func longLinesAreClippedAroundTheMatch() throws {
        let line = String(repeating: "a", count: 300) + "NEEDLE" + String(repeating: "b", count: 400)
        let ms = ContentSearch.matches(in: line as NSString, matcher: try ContentMatcher(query: "needle", options: .init()), max: 10)
        #expect(ms.count == 1)
        #expect(ms[0].before.hasPrefix("…") && ms[0].before.count == 37)
        #expect(ms[0].after.hasSuffix("…") && ms[0].after.count < 220)
    }

    @Test func occurrenceCountsEarlierMatches() {
        let src = "Foo bar\nfoo baz foo\n"
        #expect(ContentSearch.occurrence(of: "foo", line: 1, column: 0, in: src) == 0)
        #expect(ContentSearch.occurrence(of: "foo", line: 2, column: 0, in: src) == 1)
        #expect(ContentSearch.occurrence(of: "foo", line: 2, column: 8, in: src) == 2)
    }

    @Test func globFilter() {
        let f = PathGlobFilter(include: "*.ts, packages/sdk", exclude: "**/*.spec.ts,node_modules")
        #expect(f.allows("src/a.ts"))
        #expect(!f.allows("src/a.js"))
        #expect(f.allows("packages/sdk/readme.md"))
        #expect(!f.allows("packages/sdkx/readme.md"))
        #expect(!f.allows("src/a.spec.ts"))
        #expect(!f.allows("node_modules/x/a.ts"))
        let g = PathGlobFilter(include: "src/**/*.{ts,tsx}", exclude: "")
        #expect(g.allows("src/a.tsx") && g.allows("src/x/y/a.ts") && !g.allows("lib/a.ts"))
        #expect(PathGlobFilter(include: "", exclude: "").isEmpty)
    }
}
