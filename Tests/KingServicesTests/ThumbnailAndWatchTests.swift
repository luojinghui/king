import Testing
import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import KingServices

@Suite struct ThumbnailTests {
    @Test func boardSketchUsesDefaultSizesFramesFirstAndEdges() throws {
        let json = #"""
        {"format":"king.board","version":1,"kind":"canvas","nodes":[
          {"id":"c","k":"card","x":10,"y":20,"ref":{"scope":"library","id":"x","path":"a.md"}},
          {"id":"s","k":"sticky","x":300,"y":0,"t":"hi","color":"pink"},
          {"id":"f","k":"frame","x":0,"y":0,"w":600,"h":400,"title":"F","color":"amber"},
          {"id":"z","k":"weird"}],
         "edges":[{"id":"e","a":"c","b":"s","dash":true},{"id":"e2","a":"c","b":"missing"}]}
        """#
        let raw = try JSONDecoder().decode(JSONValue.self, from: Data(json.utf8))
        let sketch = BoardSketch(raw)
        #expect(sketch.shapes.map(\.kind) == ["frame", "card", "sticky"])
        #expect(sketch.shapes[1].w == 220 && sketch.shapes[1].h == 256)
        #expect(sketch.shapes[2].color == "pink")
        #expect(sketch.links.count == 1)
        #expect(sketch.links[0].x1 == 120 && sketch.links[0].y2 == 75 && sketch.links[0].dash == true)
    }

    @Test func markdownSummaryTakesH1AndExcerpt() {
        let md = """
        # v7 改造方案
        从「文件查看器」转向「文档管理与创作」。**目录**是空间，[文档](a.md)是卡片。

        ![封面](images/cover.png)
        ```
        # not a title
        ```
        ## 一、定位
        - 核心对象从「打开的文件」变为一个「文库」
        """
        let s = ThumbnailService.markdownSummary(text: md, fileName: "plan.md")
        #expect(s.title == "v7 改造方案")
        #expect(s.excerpt?.hasPrefix("从「文件查看器」转向「文档管理与创作」。目录是空间，文档是卡片。 核心对象") == true)
        #expect(s.firstImage == "images/cover.png")
        let long = ThumbnailService.markdownSummary(text: String(repeating: "长", count: 400), fileName: "无标题.md")
        #expect(long.title == "无标题" && long.excerpt?.count == ThumbnailService.excerptLength + 1)
    }

    @Test func codeSnippetIsTwelveLines() {
        let text = (1...30).map { "line \($0)" }.joined(separator: "\n")
        #expect(ThumbnailService.codeSnippet(text: text).components(separatedBy: "\n").count == 12)
    }

    @Test func summariesForFilesFoldersAndImagesAreCached() async throws {
        let tmp = TempDir()
        tmp.write("lib/a.md", "# 标题\n正文")
        tmp.write("lib/c.json", "{\n  \"a\": 1\n}")
        tmp.write("lib/folder/1.md", "# one"); tmp.write("lib/folder/2.txt", "two")
        let png = tmp.path("lib/folder/p.png")
        try Self.writePNG(png)
        let service = ThumbnailService(directories: tmp.directories, thumbnailSize: CGSize(width: 64, height: 64))

        let md = try #require(await service.summary(for: tmp.path("lib/a.md"), id: "A"))
        #expect(md.title == "标题" && md.excerpt == "正文")
        let json = try #require(await service.summary(for: tmp.path("lib/c.json"), id: "C"))
        #expect(json.codeSnippet?.contains("\"a\": 1") == true)
        let image = try #require(await service.summary(for: png, id: "P"))
        let thumb = try #require(image.thumbnailURL)
        #expect(FileManager.default.fileExists(atPath: thumb.path))
        let folder = try #require(await service.summary(for: tmp.path("lib/folder"), id: "F"))
        #expect(folder.childCount == 3 && folder.children?.count == 3)

        let cached = try FileManager.default.contentsOfDirectory(atPath: tmp.path("Caches/King/thumbs").path)
        #expect(cached.contains { $0.hasPrefix("A-") && $0.hasSuffix(".json") })
        await service.invalidate(id: "A")
        let after = try FileManager.default.contentsOfDirectory(atPath: tmp.path("Caches/King/thumbs").path)
        #expect(!after.contains { $0.hasPrefix("A-") })
        #expect(await service.summary(for: tmp.path("lib/missing.md"), id: "M") == nil)
    }

    static func writePNG(_ url: URL) throws {
        let ctx = CGContext(data: nil, width: 32, height: 32, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.9, alpha: 1))
        ctx.fill(CGRect(x: 0, y: 0, width: 32, height: 32))
        let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil)!
        CGImageDestinationAddImage(dest, ctx.makeImage()!, nil)
        #expect(CGImageDestinationFinalize(dest))
    }
}

@Suite struct WatchServiceTests {
    @Test func publishesDebouncedDirectoryChangesAndStops() async throws {
        let tmp = TempDir()
        let root = tmp.mkdir("watched")
        let watch = WatchService(roots: [root], debounce: 0.2)
        let stream = watch.changes()
        try await Task.sleep(for: .milliseconds(300))
        for i in 0..<5 { tmp.write("watched/sub/f\(i).md", "\(i)") }

        let expected = FileIO.comparablePath(root.appendingPathComponent("sub"))
        let received = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask {
                // Earlier batches may report the setup itself; wait for the one with our folder.
                for await batch in stream where batch.contains(where: { FileIO.comparablePath($0) == expected }) {
                    return true
                }
                return false
            }
            group.addTask { try? await Task.sleep(for: .seconds(5)); return false }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        #expect(received)
        watch.stop()
        #expect(!watch.isRunning)
        watch.stop()   // idempotent
    }
}
