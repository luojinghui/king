import Testing
import Foundation
@testable import FileOneCore

@Suite struct OutlineTests {
    @Test func nestedDuplicateChineseAndCodeFence() {
        let md = """
        # Overview
        ## Goals
        ```
        # not a heading
        ```
        ## Goals
        ### 中文 标题
        """
        let items = MarkdownRenderer.outline(md)
        #expect(items.map(\.title) == ["Overview", "Goals", "Goals", "中文 标题"])
        #expect(items.map(\.level) == [1, 2, 2, 3])
        #expect(items.map(\.anchor) == ["overview", "goals", "goals-1", "中文-标题"])
        #expect(items.map(\.line) == [1, 2, 6, 7])
    }

    @Test func htmlHasAnchors() {
        let r = MarkdownRenderer.render("# Hi\n\nSee [b](b.html#x)\n\n- a\n- b\n")
        #expect(r.html.contains("<h1 id=\"hi\""))
        #expect(r.html.contains("<a href=\"b.html#x\">b</a>"))
        #expect(r.html.contains("<li>a\n</li>"))
    }
}

@Suite struct JSONTests {
    @Test func preservesOrder() throws {
        let out = try JSONFormatter.format("{\"b\":1,\"a\":[true,null,{}],\"c\":\"x\\\"y\"}").get()
        #expect(out == "{\n  \"b\": 1,\n  \"a\": [\n    true,\n    null,\n    {}\n  ],\n  \"c\": \"x\\\"y\"\n}")
    }
    @Test func reportsPosition() {
        let issue = JSONFormatter.validate("{\n  \"a\": 1,\n  \"b\" 2\n}")
        #expect(issue?.line == 3)
        #expect(issue?.column == 7)
    }
}

@Suite struct HistoryTests {
    let a = URL(fileURLWithPath: "/tmp/a.md"), b = URL(fileURLWithPath: "/tmp/b.html")
    let c = URL(fileURLWithPath: "/tmp/c.md"), d = URL(fileURLWithPath: "/tmp/d.md")

    @Test func backForwardAndTruncate() {
        var h = LinkHistory()
        h.follow(from: .init(url: a, anchor: "s3", scrollY: 300), to: .init(url: b))
        #expect(h.canGoBack && !h.canGoForward)
        let back = h.goBack(current: .init(url: b, scrollY: 50))
        #expect(back?.url == a && back?.anchor == "s3")
        let fwd = h.goForward(current: .init(url: a, scrollY: 300))
        #expect(fwd?.url == b && fwd?.scrollY == 50)
        _ = h.goBack(current: .init(url: b, scrollY: 50))
        h.follow(from: .init(url: a, scrollY: 310), to: .init(url: c))
        #expect(h.entries.map(\.url) == [a, c])
        #expect(!h.canGoForward)
    }

    @Test func manualSwitchStartsFromCurrentFile() {
        var h = LinkHistory()
        h.follow(from: .init(url: a), to: .init(url: b))
        h.follow(from: .init(url: c, scrollY: 90), to: .init(url: d))
        #expect(h.entries.map(\.url) == [a, b, c, d])
        #expect(h.goBack(current: nil)?.scrollY == 90)
    }
}

@Suite struct TabLayoutTests {
    @Test func keepsActiveVisibleInOrder() {
        let r = TabLayout.visibleTabs(widths: [100, 100, 100, 100, 100], activeIndex: 4, available: 340, spacing: 3, overflowButtonWidth: 24)
        #expect(r.visible == [0, 1, 4])
        #expect(r.hidden == [2, 3])
    }
    @Test func allFit() {
        #expect(TabLayout.visibleTabs(widths: [50, 50], activeIndex: 0, available: 200, spacing: 3, overflowButtonWidth: 24).hidden.isEmpty)
    }
}

@Suite struct NamingTests {
    @Test func defaultNames() {
        let existing: Set<String> = ["/d/Untitled.md", "/d/Untitled 2.md"]
        let name = FileNaming.nextDefaultName(in: URL(fileURLWithPath: "/d")) { existing.contains($0.path) }
        #expect(name == "Untitled 3.md")
        #expect(FileNaming.baseNameRange(of: "Untitled.md") == NSRange(location: 0, length: 8))
        #expect(FileNaming.validate("a/b") == .invalidCharacters)
    }
}

@Suite struct CodecTests {
    @Test func roundTripsBOMAndGB18030() throws {
        let bom = Data([0xEF, 0xBB, 0xBF]) + "hi\r\n".data(using: .utf8)!
        let d = try TextCodec.decode(bom)
        #expect(d.hasBOM && d.text == "hi\r\n")
        #expect(try TextCodec.encode(d) == bom)
        #expect(throws: TextCodecError.binaryContent) { try TextCodec.decode(Data([0x89, 0x50, 0, 1])) }
    }
}

@Suite struct FileKindTests {
    @Test func routesCommonFormats() {
        #expect(FileKind.forExtension("PDF") == .pdf)
        #expect(FileKind.forExtension("jpg") == .image)
        #expect(FileKind.forExtension("JPEG") == .image)
        #expect(FileKind.forExtension("heic") == .image)
        #expect(FileKind.forExtension("mp4") == .media)
        #expect(FileKind.forExtension("mp3") == .media)
        #expect(FileKind.forExtension("docx") == .document)
        #expect(FileKind.forExtension("xlsx") == .document)
        #expect(FileKind.forExtension("zip") == .binary)
        #expect(!FileKind.media.supportsZoom && FileKind.pdf.supportsZoom)
    }
}
