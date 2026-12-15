import Testing
import Foundation
@testable import KingServices

@Suite struct QuickOpenIndexTests {
    @Test func fuzzyPrefersPrefixAndSubstring() {
        let q = FuzzyMatcher.prepare("方案")
        let a = FuzzyMatcher.score(q, FuzzyMatcher.prepare("方案评审.md"))!
        let b = FuzzyMatcher.score(q, FuzzyMatcher.prepare("v7 改造方案.md"))!
        let c = FuzzyMatcher.score(q, FuzzyMatcher.prepare("方向与答案.md"))!
        #expect(a > b && b > c)
        #expect(FuzzyMatcher.score(FuzzyMatcher.prepare("xyz"), FuzzyMatcher.prepare("abc.md")) == nil)
        #expect(FuzzyMatcher.score(FuzzyMatcher.prepare("ihtml"), FuzzyMatcher.prepare("index.html")) != nil)
    }

    @Test func parsesHeadingsOutsideFences() {
        let text = "# 标题\n\n## 第一节\n```\n# 不是标题\n```\n### 细节\n#### 太深\n#无空格\n"
        let (title, hs) = QuickOpenIndex.parseHeadings(text)
        #expect(title == "标题")
        #expect(hs == ["标题", "第一节", "细节"])
    }

    @Test func scansLibraryAndSearchesNamesHeadingsAndPaths() throws {
        let dir = TempDir()
        _ = dir.write("Lib/产品设计/2026/v7 改造方案.md", "# v7 改造方案\n## 卡片画廊\n")
        _ = dir.write("Lib/收件箱/notes.txt", "x")
        _ = dir.write("Lib/.king/meta.json", "{}")
        let index = QuickOpenIndex(cacheURL: dir.path("cache.json"))
        index.rebuild(scope: .library, root: dir.path("Lib"))
        #expect(!index.entries(in: .library).contains { $0.name == "meta.json" })

        let byName = index.search("改造")
        #expect(byName.first?.entry.name == "v7 改造方案.md")
        #expect(byName.first?.entry.folder == "产品设计/2026")

        let byHeading = index.search("卡片画廊")
        #expect(byHeading.first?.heading == "卡片画廊")

        let byPath = index.search("2026/方案")
        #expect(byPath.first?.entry.name == "v7 改造方案.md")

        #expect(index.search("2026").contains { $0.entry.isFolder && $0.entry.name == "2026" })

        // The cache reloads into a fresh index.
        let reloaded = QuickOpenIndex(cacheURL: dir.path("cache.json"))
        #expect(reloaded.count == index.count)
    }

    @Test func searchOverTenThousandEntriesIsFast() {
        let index = QuickOpenIndex(cacheURL: nil)
        var entries: [QuickOpenEntry] = []
        for i in 0..<10_000 {
            entries.append(QuickOpenEntry(path: "/lib/dir\(i % 100)/文档 \(i) report-\(i).md", name: "文档 \(i) report-\(i).md",
                                          isFolder: false, scope: .library, folder: "dir\(i % 100)", modified: 0,
                                          title: "报告 \(i)", headings: ["概述", "第 \(i) 节"]))
        }
        index.replace(scope: .library, with: entries)
        _ = index.search("rep")
        let start = Date()
        for q in ["r", "re", "rep", "repo", "report-99", "报告 12"] { _ = index.search(q) }
        let perQuery = Date().timeIntervalSince(start) / 6
        // Spec FND-05: < 50 ms on 10k files (release build). Debug builds are ~10× slower.
        #if DEBUG
        let budget = 0.5
        #else
        let budget = 0.05
        #endif
        #expect(perQuery < budget, "query took \(perQuery * 1000) ms")
    }
}
