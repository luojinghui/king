import Foundation
import Testing
@testable import KingServices

@Suite struct ChatAPIConfigurationTests {
    @Test func apiIsIndependentOfExecutableDiscovery() async throws {
        let status = AIAgentStatus(id: .api, state: .ready, protocol: .chatCompletions)
        #expect(!AIAgentID.localCLIs.contains(.api))
        #expect(!AIDiscoveryService.detect(.api, path: [], override: .init(path: "/bin/sh")).isReady)
        let config = try ChatAPIConfiguration(baseURL: "https://example.org/v1", model: "demo", apiKey: "test")
        let handlers = AIAgentHandlers(update: { _, _ in }, permission: { _, _, _ in nil }, readFile: { _, _, _ in "" },
                                       writeFile: { _, _ in }, exited: { _, _ in })
        let client = try await AIAgentClients.start(status, cwd: FileManager.default.temporaryDirectory,
                                                    path: [], handlers: handlers, configuration: config)
        defer { client.shutdown() }
        #expect(client.agent == .api)
        #expect(client.isRunning)
    }

    @Test func acceptsBaseOrFullEndpoint() throws {
        let saved = try ChatAPIConfiguration(baseURL: " https://example.com/custom/v1/ ", model: " model ", apiKey: " key ")
        #expect(saved.model == "model")
        #expect(saved.apiKey == "key")
        #expect(saved.endpoint.absoluteString == "https://example.com/custom/v1/chat/completions")
        let edited = try ChatAPIConfiguration(baseURL: saved.endpoint.absoluteString, model: "next", apiKey: "", previous: saved)
        #expect(edited.endpoint == saved.endpoint)
        #expect(edited.apiKey == "key")
        #expect(throws: (any Error).self) {
            try ChatAPIConfiguration(baseURL: "https://other.com/v1", model: "next", apiKey: "", previous: saved)
        }
    }

    @Test(arguments: ["http://localhost:11434/v1", "http://127.0.0.1:1234/v1", "http://[::1]:11434/v1"])
    func acceptsLocalServicesWithoutKey(_ address: String) throws {
        let config = try ChatAPIConfiguration(baseURL: address, model: "model", apiKey: "")
        #expect(config.endpoint.absoluteString == address + "/chat/completions")
    }

    @Test(arguments: ["http://example.com", "file:///tmp", "https://", "invalid", "https://u:p@example.org",
                      "https://example.org/?key=secret", "https://example.org/#frag", "http://localhost.example.org"])
    func rejectsUnsafeDestinations(_ address: String) {
        #expect(throws: (any Error).self) {
            try ChatAPIConfiguration(baseURL: address, model: "model", apiKey: "key")
        }
    }

    @Test func rejectsInvalidFields() {
        for (model, key) in [(" ", "key"), ("model", " "), ("model", "abc\r\nX: secret")] {
            #expect(throws: (any Error).self) {
                try ChatAPIConfiguration(baseURL: "https://example.org/v1", model: model, apiKey: key)
            }
        }
    }
}
