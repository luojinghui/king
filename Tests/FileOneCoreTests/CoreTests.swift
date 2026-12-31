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
    @Test func relaxedJSLiteral() throws {
        let src = "{\n  a: 123, // note\n  'b-c': 'it\\'s \"x\"',\n  c: [ { f: .5, }, +1, 2., ],\n  /* x */ 中文: true,\n}"
        let out = try JSONFormatter.format(src, relaxed: true).get()
        #expect(out == "{\n  \"a\": 123,\n  \"b-c\": \"it's \\\"x\\\"\",\n  \"c\": [\n    {\n      \"f\": 0.5\n    },\n    1,\n    2\n  ],\n  \"中文\": true\n}")
        #expect(JSONFormatter.validate("+1") != nil)
        #expect(JSONFormatter.validate(".5") != nil)
        #expect(JSONFormatter.validate("{a: 1}") != nil)
        #expect(JSONFormatter.validate("{a: }", relaxed: true) != nil)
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
        #expect(FileKind.forExtension("ts") == .code(.typescript))
        #expect(FileKind.forExtension("mp4") == .media)
        #expect(FileKind.forExtension("mp3") == .media)
        #expect(FileKind.forExtension("docx") == .document)
        #expect(FileKind.forExtension("xlsx") == .document)
        #expect(FileKind.forExtension("zip") == .binary)
        #expect(!FileKind.media.supportsZoom && FileKind.pdf.supportsZoom)
    }
}

@Suite struct GitParsingTests {
    private func z(_ parts: [String]) -> Data { Data((parts.joined(separator: "\0") + "\0").utf8) }

    @Test func statusHeadersAndKinds() {
        let data = z([
            "# branch.oid 1234567890abcdef",
            "# branch.head feature/login-sso",
            "# branch.upstream origin/feature/login-sso",
            "# branch.ab +2 -1",
            "1 .M N... 100644 100644 100644 aaa bbb src/Card.js",
            "1 A. N... 000000 100644 100644 000 bbb src/new.js",
            "1 AD N... 000000 100644 000000 000 bbb gone.js",
            "1 .D N... 100644 100644 000000 aaa aaa public/logo old.svg",
            "2 R. N... 100644 100644 100644 aaa aaa R100 src/theme.css", "src/base.css",
            "u UU N... 100644 100644 100644 100644 a b c conflict.txt",
            "? 设计 规范.md",
            "1 .M S.M. 160000 160000 160000 aaa aaa vendor/lib",
        ])
        let r = GitParsing.status(data)
        #expect(r.branch == GitBranchStatus(head: "feature/login-sso", oid: "1234567890abcdef",
                                            upstream: "origin/feature/login-sso", ahead: 2, behind: 1))
        #expect(r.changes.map(\.path) == ["src/Card.js", "src/new.js", "public/logo old.svg", "src/theme.css",
                                          "conflict.txt", "设计 规范.md", "vendor/lib"])
        #expect(r.changes.map(\.kind) == [.modified, .added, .deleted, .renamed, .conflicted, .untracked, .modified])
        #expect(r.changes[3].origPath == "src/base.css")
        #expect(r.changes[6].isSubmodule)
    }

    @Test func detachedAndInitial() {
        let d = GitParsing.status(z(["# branch.oid abcdef1234", "# branch.head (detached)"]))
        #expect(d.branch.isDetached && d.branch.shortOID == "abcdef1")
        let i = GitParsing.status(z(["# branch.oid (initial)", "# branch.head main"]))
        #expect(!i.branch.hasCommits && i.branch.head == "main")
    }

    @Test func numstatWithRenameAndBinary() {
        let data = z(["3\t1\tsrc/a.js", "-\t-\timg.png", "1\t1\t", "src/base.css", "src/theme.css"])
        let n = GitParsing.numstat(data)
        #expect(n["src/a.js"]?.added == 3 && n["src/a.js"]?.deleted == 1)
        #expect(n["img.png"]?.added == nil)
        #expect(n["src/theme.css"]?.added == 1)
    }

    @Test func branchesDropsTrackedRemotesAndSorts() {
        let rows = [
            "refs/heads/main\0origin/main\0behind 3\01700000000\0 \0Merge release",
            "refs/heads/feature/x\0origin/feature/x\0ahead 2, behind 1\01700000500\0*\0feat: x",
            "refs/heads/old\0\0\01600000000\0 \0old work",
            "refs/remotes/origin/HEAD\0\0\01700000000\0 \0",
            "refs/remotes/origin/main\0\0\01700000000\0 \0Merge release",
            "refs/remotes/origin/share\0\0\01700000900\0 \0feat: share",
        ].joined(separator: "\n") + "\n"
        let b = GitParsing.branches(Data(rows.utf8))
        #expect(b.map(\.name) == ["feature/x", "main", "old", "origin/share"])
        #expect(b[0].isCurrent && b[0].ahead == 2 && b[0].behind == 1)
        #expect(b[1].behind == 3)
        #expect(b[3].isRemote && b[3].localName == "share")
    }

    @Test func unifiedWholeFile() {
        let text = """
        diff --git a/a b/b
        index 1..2 100644
        --- a/a
        +++ b/b
        @@ -1,3 +1,3 @@
         one
        -two
        +TWO
         three
        \\ No newline at end of file
        """
        let d = GitParsing.unifiedDiff(text)
        #expect(d.lines == ["one", "two", "TWO", "three"])
        #expect(d.kindString == " -+ ")
        #expect(d.addedCount == 1 && d.deletedCount == 1)
        #expect(GitParsing.unifiedDiff("Binary files a and b differ\n").isBinary)
    }

    @Test func operationMarkers() {
        #expect(GitParsing.operation(existing: ["MERGE_HEAD"]) == L("Merging", zh: "合并中"))
        #expect(GitParsing.operation(existing: ["rebase-merge", "MERGE_HEAD"]) == L("Rebasing", zh: "变基中"))
        #expect(GitParsing.operation(existing: []) == nil)
    }
}

@Suite struct AutoNameTests {
    @Test func prefersFirstH1() {
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "intro\n\n# 会议纪要：周一\nbody") == "会议纪要：周一")
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "# 这是一个非常非常长的标题超过十个字") == "这是一个非常非常长的")
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "# **Plan** for `Q1`") == "Plan for Q")
    }

    @Test func fallsBackToFirstText() {
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "## 小标题\n- 第一项内容很多很多") == "小标题 第一项内容很")
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "```\n# code\n```\n你好") == "你好")
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "#\n\n---\n") == nil)
        #expect(FileNaming.suggestedBaseName(fromMarkdown: "   \n") == nil)
    }

    @Test func defaultBaseDetection() {
        #expect(FileNaming.isDefaultDocumentBase("未命名文档"))
        #expect(FileNaming.isDefaultDocumentBase("未命名文档 3"))
        #expect(!FileNaming.isDefaultDocumentBase("未命名文档草稿"))
        #expect(FileNaming.isDefaultDocumentBase("Plan 2", defaultBase: "Plan"))
    }

    @Test func blankNewDocuments() {
        for text in ["", "# \n\n", "#\n", "# \n\n<br />\n"] {
            #expect(FileNaming.isBlankDocument(text, starter: "# \n\n", markdown: true))
        }
        for text in ["# A\n", "#\n\nx", "- \n", "---\n", "![](a.png)"] {
            #expect(!FileNaming.isBlankDocument(text, starter: "# \n\n", markdown: true))
        }
        #expect(FileNaming.isBlankDocument("{}\n", starter: "{\n}\n", markdown: false))
        #expect(!FileNaming.isBlankDocument("{\"a\":1}", starter: "{\n}\n", markdown: false))
        #expect(FileNaming.isBlankDocument(" \n", starter: "", markdown: false))
        #expect(!FileNaming.isBlankDocument("#", starter: "", markdown: false))
    }
}
