import Testing
import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
@testable import KingServices

@Suite struct ChatAPIClientTests {
    private let text: JSONValue = .object(["type": .string("text"), "text": .string("hello")])

    private func client(_ path: String, updates: Locked<[ACPUpdate]> = Locked([]), key: String = "private-key") throws -> ChatAPIClient {
        let config = try ChatAPIConfiguration(baseURL: "http://localhost/\(path)", model: "demo", apiKey: key)
        let handlers = AIAgentHandlers(update: { _, update in updates.withLock { $0.append(update) } },
                                       permission: { _, _, _ in nil }, readFile: { _, _, _ in "" },
                                       writeFile: { _, _ in }, exited: { _, _ in })
        let transport = URLSessionConfiguration.ephemeral
        transport.protocolClasses = [Stub.self]
        return ChatAPIClient(configuration: config, handlers: handlers, transport: transport)
    }

    @Test func requestIncludesModelAndBearerButNoLocalUris() throws {
        let image: JSONValue = .object(["type": .string("image"), "mimeType": .string("image/png"),
                                        "data": .string("YWJj"), "uri": .string("file:///secret.png")])
        let request = try client("v1").request([text, image])
        #expect(request.url?.absoluteString == "http://localhost/v1/chat/completions")
        #expect(request.httpMethod == "POST")
        #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer private-key")
        let data = try #require(request.httpBody)
        let body = try JSONDecoder().decode(JSONValue.self, from: data)
        #expect(body["model"] == .string("demo"))
        #expect(body["stream"] == .bool(true))
        let parts = try #require(body["messages"]?.arrayValue?.first?["content"]?.arrayValue)
        #expect(parts.first == text)
        #expect(parts.last?["image_url"]?["url"] == .string("data:image/png;base64,YWJj"))
        #expect(!String(decoding: data, as: UTF8.self).contains("secret.png"))
        let plain = try client("v1", key: "").request([text, text])
        #expect(plain.value(forHTTPHeaderField: "Authorization") == nil)
        let plainBody = try JSONDecoder().decode(JSONValue.self, from: #require(plain.httpBody))
        #expect(plainBody["messages"]?.arrayValue?.first?["content"] == .string("hello\n\nhello"))
    }

    @Test func streamsAcrossChunksAndReportsLengthLimit() async throws {
        let updates = Locked<[ACPUpdate]>([])
        let api = try client("stream", updates: updates)
        let session = try await api.newSession(cwd: URL(fileURLWithPath: "/"))
        #expect(session.options.first?.currentChoice?.name == "demo")
        let result = try await api.prompt(session: session.id, blocks: [text])
        #expect(result == "max_tokens")
        #expect(updates.current == [.thought("想"), .message("你"), .message("好")])
    }

    @Test func acceptsNonStreamingJSON() async throws {
        let updates = Locked<[ACPUpdate]>([])
        let result = try await client("json", updates: updates).prompt(session: "one", blocks: [text])
        #expect(result == "end_turn")
        #expect(updates.current == [.message("hello")])
    }

    @Test(arguments: ["unauthorized", "error", "empty"])
    func errorsNeverIncludeRawBodies(_ path: String) async throws {
        do {
            _ = try await client(path).prompt(session: "one", blocks: [text])
            Issue.record("Expected API error")
        } catch {
            #expect(!error.localizedDescription.contains("private-key"))
            if path == "unauthorized" { #expect(error.localizedDescription.contains("401")) }
        }
    }

    @Test func cancelsOnlyTheRequestedSession() async throws {
        let updates = Locked<[ACPUpdate]>([])
        let api = try client("hold", updates: updates)
        let first = Task { try await api.prompt(session: "one", blocks: [text]) }
        let second = Task { try await api.prompt(session: "two", blocks: [text]) }
        defer { api.shutdown() }
        for _ in 0..<200 where updates.current.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
        try #require(updates.current.count == 2)
        api.cancel(session: "one")
        #expect(try await first.value == "cancelled")
        #expect(api.isRunning)
        api.shutdown()
        #expect(try await second.value == "cancelled")
        #expect(!api.isRunning)
    }

    private final class Stub: URLProtocol {
        override class func canInit(with request: URLRequest) -> Bool { true }
        override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
        override func stopLoading() {}
        override func startLoading() {
            let url = request.url!
            let path = url.pathComponents[1]
            let kind = ["stream", "hold", "error"].contains(path) ? "text/event-stream" : "application/json"
            let response = HTTPURLResponse(url: url, statusCode: path == "unauthorized" ? 401 : 200, httpVersion: nil,
                                           headerFields: ["Content-Type": kind])!
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            let body: String = switch path {
            case "stream", "hold":
                """
                : keep-alive

                data: {"choices":[{"delta":{"reasoning_content":"想"}}]}

                """ + (path == "hold" ? "" : """
                data: {"choices":[{"delta":{"content":"你"}}]}

                data: {"choices":[{"delta":{"content":"好"},"finish_reason":"length"}]}

                data: [DONE]

                """)
            case "json": #"{"choices":[{"message":{"content":"hello"}}]}"#
            case "empty": #"{"choices":[]}"#
            case "error": "data: {\"error\":{\"message\":\"private-key\"}}\n\n"
            default: "private-key"
            }
            for byte in body.utf8 { client?.urlProtocol(self, didLoad: Data([byte])) }
            if path != "hold" { client?.urlProtocolDidFinishLoading(self) }
        }
    }
}
