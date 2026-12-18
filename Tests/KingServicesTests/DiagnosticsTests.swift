import Foundation
import Testing
@testable import KingServices

@Suite struct DiagnosticsTests {
    @Test func logRotatesAndKeepsNewestFiles() throws {
        let dir = TempDir("king-log")
        let log = KingLog(directory: dir.url, maxBytes: 200, keepFiles: 2)
        for i in 0..<40 { log.log(.info, "test", "line \(i) ......................") }
        log.flush()
        let files = log.logFiles().map(\.lastPathComponent)
        #expect(files == ["king.log", "king.1.log", "king.2.log"])
        let current = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(current.contains("line 39"))
        #expect(current.contains("[INFO] [test]"))
    }

    @Test func dropsLinesBelowMinimumLevel() throws {
        let dir = TempDir("king-log")
        let log = KingLog(directory: dir.url)
        log.log(.debug, "test", "hidden")
        log.log(.error, "test", "shown")
        log.flush()
        let text = try String(contentsOf: log.fileURL, encoding: .utf8)
        #expect(!text.contains("hidden"))
        #expect(text.contains("shown"))
    }

    @Test func systemInfoDescribesTheMachine() {
        let lines = DiagnosticsExporter().systemInfo()
        #expect(lines.contains { $0.hasPrefix("macOS:") })
        #expect(!DiagnosticsExporter.machine().isEmpty)
    }
}

@Suite struct CloudShareTests {
    @Test func parsesQueryCode() throws {
        let ok = Data(#"{"message":"ok","state":200,"data":{"messageId":"m1","password":"ab12"}}"#.utf8)
        let r = try CloudShare.parse(ok, status: 200)
        #expect(r.password == "ab12")
        #expect(r.link.absoluteString == "https://luojh.com/cloud?pwd=ab12")
    }

    @Test func surfacesServerError() {
        let bad = Data(#"{"message":"内容不能为空","state":400}"#.utf8)
        #expect(throws: (any Error).self) { try CloudShare.parse(bad, status: 400) }
        #expect(throws: (any Error).self) { try CloudShare.parse(Data("<html>".utf8), status: 502) }
    }

    @Test func buildsMultipartBody() {
        let body = CloudShare.multipart(boundary: "B", fields: [("text", "hi")],
                                        file: (field: "files", name: "a.zip", mime: "application/zip", data: Data("Z".utf8)))
        let s = String(decoding: body, as: UTF8.self)
        #expect(s.contains("name=\"text\"\r\n\r\nhi\r\n"))
        #expect(s.contains("name=\"files\"; filename=\"a.zip\""))
        #expect(s.hasSuffix("Z\r\n--B--\r\n"))
    }
}
