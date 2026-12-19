import Foundation
import Testing
@testable import KingServices

@Suite struct ChatAPIContextTests {
    @Test func sendsOnlyExplicitContentAndOmitsLocalPaths() throws {
        let dir = TempDir()
        let anchor = AgentPlace(kind: .document, url: dir.write("private.md", "secret"), name: "private.md", container: dir.url.path)
        let reference = AgentPlace(kind: .document, url: dir.write("note.md", "笔记内容"), name: "note.md")
        let context = AgentContext(anchor: anchor, references: [reference], attachments: [
            AgentAttachment(kind: .text, path: dir.write("paste.txt", "长文本").path, name: "粘贴的文本", size: 9),
            AgentAttachment(kind: .file, path: dir.write("a.txt", "附件内容").path, name: "a.txt", size: 12),
            AgentAttachment(kind: .image, path: dir.write("shot.png", "PNG").path, name: "shot.png", size: 3)
        ], supportsImages: true)
        let blocks = try context.apiPromptBlocks(userText: "请总结", earlierConversation: "用户：你好")
        let text = blocks.compactMap { $0["text"]?.stringValue }.joined()
        #expect(blocks.first?["text"]?.stringValue == "请总结")
        #expect(text.contains("笔记内容") && text.contains("长文本") && text.contains("附件内容") && text.contains("用户：你好"))
        #expect(!text.contains("private.md") && !text.contains("secret") && !text.contains(dir.url.path))
        #expect(blocks.allSatisfy { $0["uri"] == nil && $0["type"] != .string("resource_link") })
        let image = try #require(blocks.first { $0["type"] == .string("image") })
        #expect(image["data"] == .string(Data("PNG".utf8).base64EncodedString()))
        #expect(image["mimeType"] == .string("image/png"))
    }

    @Test func rejectsIndirectAndUnsupportedInputs() throws {
        let dir = TempDir()
        let link = dir.path("link.md")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: dir.write("private.md"))
        for place in [AgentPlace(kind: .document, url: link, name: "link.md"),
                      AgentPlace(kind: .folder, url: dir.url, name: "folder"),
                      AgentPlace(kind: .document, url: dir.write("binary", "x\0y"), name: "binary")] {
            let context = AgentContext(anchor: nil, references: [place])
            #expect(throws: (any Error).self) { try context.apiPromptBlocks(userText: "读取") }
        }
    }

    @Test func limitsCombinedFileBytesRegardlessOfRecordedSize() {
        let dir = TempDir()
        let file = dir.write("large.txt", String(repeating: "x", count: 128 * 1024))
        let context = AgentContext(anchor: nil, references: [AgentPlace(kind: .document, url: file, name: "large.txt")],
                                   attachments: [AgentAttachment(kind: .text, path: dir.write("more.txt").path, name: "more", size: 0)])
        #expect(throws: (any Error).self) { try context.apiPromptBlocks(userText: "总结") }
    }
}
