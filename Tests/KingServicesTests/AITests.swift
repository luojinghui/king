import Testing
import Foundation
@testable import KingServices

@Suite struct AITests {
    static func json(_ s: String) -> JSONValue { try! JSONDecoder().decode(JSONValue.self, from: Data(s.utf8)) }

    // MARK: Discovery

    @Test func parsesLoginShellPathAfterBanner() {
        let out = "Welcome!\nsome noise\n__KING_PATH__/a/bin:/b/bin:relative\n"
        #expect(AIDiscoveryService.parseShellPath(out) == ["/a/bin", "/b/bin", "relative"])
        #expect(AIDiscoveryService.merge(["/a", "rel", "/b"], ["/b", "/c"]) == ["/a", "/b", "/c"])
        #expect(AIDiscoveryService.parseShellPath("no marker").isEmpty)
    }

    @Test func parsesVersions() {
        #expect(AIDiscoveryService.parseVersion("codex-cli 0.177.4") == "0.177.4")
        #expect(AIDiscoveryService.parseVersion("grok 2.0.21 (8773) [unified]") == "2.0.21")
        #expect(AIDiscoveryService.parseVersion("1.5.31\n") == "1.5.31")
        #expect(AIDiscoveryService.parseVersion("none") == nil)
    }

    @Test func detectsFromPathAndOverrides() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("king-ai-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        func tool(_ name: String) throws {
            let url = dir.appendingPathComponent(name)
            try "#!/bin/sh\necho \"\(name) 9.8.7\"\n".write(to: url, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        }
        try tool("codex")
        try tool("agy")
        let codex = AIDiscoveryService.detect(.codex, path: [dir.path])
        #expect(codex.isReady && codex.version == "9.8.7" && codex.arguments == ["app-server"] && codex.protocol == .codexAppServer)
        let google = AIDiscoveryService.detect(.google, path: [dir.path])
        #expect(google.state == .ready && google.arguments == ["acp"] && google.executable?.lastPathComponent == "agy")
        #expect(AIDiscoveryService.detect(.grok, path: [dir.path]).state == .missing)
        #expect(AIDiscoveryService.detect(.grok, path: [dir.path]).protocol == .acp)
        let custom = AIDiscoveryService.detect(.grok, path: [], override: AIAgentOverride(path: dir.appendingPathComponent("agy").path,
                                                                                         arguments: "agent \"std io\""))
        #expect(custom.isReady && custom.arguments == ["agent", "std io"])
    }

    // MARK: ACP parsing

    @Test func parsesConfigOptionsAndLegacyModels() {
        let r = Self.json("""
        {"sessionId":"s","models":{"currentModelId":"m1","availableModels":[{"modelId":"m1","name":"M1"}]},
         "configOptions":[{"id":"thought_level","name":"Thinking","category":"thought_level","type":"select","currentValue":"high",
           "options":[{"value":"low","name":"Low"},{"group":"g","name":"G","options":[{"value":"high","name":"High"}]}]},
          {"id":"fast","type":"boolean","currentValue":false}]}
        """)
        let opts = ACPConfigOption.fromSession(r)
        #expect(opts.map(\.id) == [ACPConfigOption.legacyModelID, "thought_level"])
        #expect(opts[0].isLegacyModel && opts[0].currentChoice?.name == "M1")
        #expect(opts[1].choices.map(\.value) == ["low", "high"] && opts[1].currentChoice?.name == "High")
    }

    @Test func parsesUpdates() {
        #expect(ACPUpdate(Self.json(#"{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"Hi"}}"#)) == .message("Hi"))
        let tc = ACPUpdate(Self.json("""
        {"sessionUpdate":"tool_call","toolCallId":"t1","title":"search_replace","rawInput":{},
         "_meta":{"x.ai/tool":{"kind":"edit"}},"locations":[{"path":"/a.md"}],
         "content":[{"type":"diff","path":"/b.md","oldText":"x","newText":"y"}]}
        """))
        guard case .toolCall(let call) = tc else { Issue.record("not a tool call"); return }
        #expect(call.kind == "edit" && call.paths == ["/a.md", "/b.md"] && call.diffPaths == ["/b.md"] && call.mayWrite)
        let merged = call.merging(ACPToolCall(id: "t1", status: "completed"))
        #expect(merged.isFinished && merged.title == "search_replace")
        guard case .commands(let cmds) = ACPUpdate(Self.json("""
        {"sessionUpdate":"available_commands_update","availableCommands":[{"name":"compact","description":"C","input":{"hint":"h"}}]}
        """)) else { Issue.record("no commands"); return }
        #expect(cmds == [ACPCommand(name: "compact", description: "C", hint: "h")])
    }

    // MARK: Policy

    @Test func protectsFilesWithUnsavedEdits() {
        let protected: Set = ["/private/tmp/doc.md"]
        let edit = ACPToolCall(id: "1", kind: "edit", paths: ["/tmp/doc.md"])
        #expect(AIWritePolicy.decide(edit, protected: protected) == .rejectProtected(["/private/tmp/doc.md"]))
        #expect(AIWritePolicy.decide(ACPToolCall(id: "2", kind: "edit", paths: ["/tmp/other.md"]), protected: protected) == .allow)
        #expect(AIWritePolicy.decide(ACPToolCall(id: "3", kind: "read", paths: ["/tmp/doc.md"]), protected: protected) == .allow)
        #expect(AIWritePolicy.decide(ACPToolCall(id: "4", kind: "execute"), protected: protected) == .allow)
        #expect(AIWritePolicy.decideWrite(path: "/tmp/doc.md", protected: protected) != .allow)

        let options = [ACPPermissionOption(id: "a", name: "Allow", kind: "allow_once"),
                       ACPPermissionOption(id: "aa", name: "Always", kind: "allow_always"),
                       ACPPermissionOption(id: "r", name: "Reject", kind: "reject_once")]
        #expect(AIWritePolicy.option(for: .allow, in: options) == "a")
        #expect(AIWritePolicy.option(for: .rejectProtected([]), in: options) == "r")
        #expect(AIWritePolicy.option(for: .rejectProtected([]), in: Array(options.prefix(2))) == nil)
    }

    @Test func promptPutsUserTextFirst() {
        let ctx = ActiveDocumentContext(file: URL(fileURLWithPath: "/lib/a.md"), root: URL(fileURLWithPath: "/lib"), scope: .project(name: "P"))
        let blocks = ctx.promptBlocks(userText: "/compact", protectedNote: true)
        #expect(blocks.count == 3 && blocks[0]["text"]?.stringValue == "/compact")
        #expect(blocks[1]["uri"]?.stringValue == "file:///lib/a.md")
        #expect(blocks[2]["text"]?.stringValue?.contains("项目「P」") == true)
        #expect(blocks[2]["text"]?.stringValue?.contains("不要修改它") == true)
    }

    // MARK: Client over an in-memory transport

    /// A scripted agent: answers requests from `client` and records what it was sent.
    final class FakeAgent: @unchecked Sendable {
        var client: ACPClient!
        let sent = Locked<[JSONValue]>([])
        let permissionAnswer = Locked<JSONValue?>(nil)

        func handle(_ data: Data) {
            let msg = try! JSONDecoder().decode(JSONValue.self, from: data)
            sent.withLock { $0.append(msg) }
            if msg["method"] == nil, msg["id"] != nil { permissionAnswer.withLock { $0 = msg["result"] }; return }
            guard let method = msg["method"]?.stringValue, let id = msg["id"] else { return }
            func reply(_ result: String) {
                let idText = String(data: try! JSONEncoder().encode(id), encoding: .utf8)!
                client.receive(Data("{\"jsonrpc\":\"2.0\",\"id\":\(idText),\"result\":\(result)}".utf8))
            }
            switch method {
            case "initialize":
                reply(#"{"protocolVersion":1,"agentInfo":{"name":"Fake"},"_meta":{"availableCommands":[{"name":"plan","description":"P"}]}}"#)
            case "session/new":
                reply(#"{"sessionId":"S1","configOptions":[{"id":"model","category":"model","type":"select","currentValue":"x","options":[{"value":"x","name":"X"}]}]}"#)
            case "session/prompt":
                client.receive(Data(#"{"jsonrpc":"2.0","method":"session/update","params":{"sessionId":"S1","update":{"sessionUpdate":"agent_message_chunk","content":{"type":"text","text":"ok"}}}}"#.utf8))
                client.receive(Data(#"{"jsonrpc":"2.0","id":"p1","method":"session/request_permission","params":{"sessionId":"S1","toolCall":{"toolCallId":"t","kind":"edit","locations":[{"path":"/x"}]},"options":[{"optionId":"yes","name":"Y","kind":"allow_once"}]}}"#.utf8))
                reply(#"{"stopReason":"end_turn"}"#)
            default:
                reply("null")
            }
        }
    }

    @Test func clientRunsASessionTurn() async throws {
        let agent = FakeAgent()
        let updates = Locked<[ACPUpdate]>([])
        let handlers = ACPClient.Handlers(
            update: { _, u in updates.withLock { $0.append(u) } },
            permission: { _, call, options in call.paths == ["/x"] ? options.first?.id : nil },
            readFile: { _, _, _ in "" }, writeFile: { _, _ in }, exited: { _, _ in })
        let client = ACPClient(agent: .grok, send: { agent.handle($0) }, handlers: handlers)
        agent.client = client
        try await client.initialize()
        #expect(client.agentName == "Fake" && client.initialCommands.map(\.name) == ["plan"])
        let s = try await client.newSession(cwd: URL(fileURLWithPath: "/tmp"))
        #expect(s.id == "S1" && s.options.first?.currentChoice?.name == "X" && s.commands.map(\.name) == ["plan"])
        let stop = try await client.prompt(session: "S1", blocks: [.object(["type": .string("text"), "text": .string("hi")])])
        #expect(stop == "end_turn")
        #expect(updates.current == [.message("ok")])
        // The permission answer is sent asynchronously.
        for _ in 0..<100 where agent.permissionAnswer.current == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(agent.permissionAnswer.current?["outcome"]?["optionId"]?.stringValue == "yes")
        client.shutdown()
        await #expect(throws: AIError.self) { _ = try await client.prompt(session: "S1", blocks: []) }
    }
}

@Suite struct CodexAppServerTests {
    /// Scripted `codex app-server`: model list, a thread, one turn that edits a file after approval.
    final class FakeServer: @unchecked Sendable {
        var client: CodexAppServerClient!
        let sent = Locked<[JSONValue]>([])
        let approval = Locked<JSONValue?>(nil)

        func push(_ json: String) { client.receive(Data(json.utf8)) }

        func handle(_ data: Data) {
            let msg = try! JSONDecoder().decode(JSONValue.self, from: data)
            sent.withLock { $0.append(msg) }
            if msg["method"] == nil, msg["id"]?.stringValue == "ap1" { approval.withLock { $0 = msg["result"] }; return }
            guard let method = msg["method"]?.stringValue, let id = msg["id"]?.doubleValue.map(Int.init) else { return }
            func reply(_ r: String) { push("{\"id\":\(id),\"result\":\(r)}") }
            switch method {
            case "initialize": reply(#"{"userAgent":"codex"}"#)
            case "model/list":
                reply(#"{"data":[{"id":"m1","displayName":"M One","hidden":false,"supportedReasoningEfforts":[{"reasoningEffort":"low"},{"reasoningEffort":"high"}],"defaultReasoningEffort":"low"},{"id":"m2","displayName":"M Two","hidden":false,"supportedReasoningEfforts":[{"reasoningEffort":"medium"}],"defaultReasoningEffort":"medium"},{"id":"secret","hidden":true}]}"#)
            case "skills/list": reply(#"{"data":[{"cwd":"/w","skills":[{"name":"pdf","description":"PDF","path":"/s/pdf","enabled":true}]}]}"#)
            case "thread/start": reply(#"{"thread":{"id":"T"},"model":"m1","reasoningEffort":"high"}"#)
            case "turn/start":
                reply(#"{"turn":{"id":"U","status":"inProgress"}}"#)
                push(#"{"method":"item/agentMessage/delta","params":{"threadId":"T","turnId":"U","itemId":"a","delta":"Hi"}}"#)
                push(#"{"method":"item/agentMessage/delta","params":{"threadId":"T","turnId":"U","itemId":"b","delta":"Again"}}"#)
                push(#"{"method":"item/started","params":{"threadId":"T","turnId":"U","item":{"type":"fileChange","id":"f","status":"inProgress","changes":[{"path":"/w/a.md","kind":{"type":"update","move_path":null},"diff":""}]}}}"#)
                push(#"{"id":"ap1","method":"item/fileChange/requestApproval","params":{"threadId":"T","turnId":"U","itemId":"f"}}"#)
                push(#"{"method":"item/completed","params":{"threadId":"T","turnId":"U","item":{"type":"fileChange","id":"f","status":"completed","changes":[{"path":"/w/a.md","kind":{"type":"update","move_path":null},"diff":""}]}}}"#)
                push(#"{"method":"turn/completed","params":{"threadId":"T","turn":{"id":"U","status":"completed"}}}"#)
            default: reply("{}")
            }
        }
    }

    @Test func runsATurnAndMapsEvents() async throws {
        let server = FakeServer()
        let updates = Locked<[ACPUpdate]>([])
        let handlers = AIAgentHandlers(
            update: { _, u in updates.withLock { $0.append(u) } },
            permission: { _, call, options in
                AIWritePolicy.option(for: AIWritePolicy.decide(call, protected: ["/w/a.md"]), in: options) },
            readFile: { _, _, _ in "" }, writeFile: { _, _ in }, exited: { _, _ in })
        let client = CodexAppServerClient(send: { server.handle($0) }, handlers: handlers)
        server.client = client
        try await client.initialize()
        let session = try await client.newSession(cwd: URL(fileURLWithPath: "/w"))
        #expect(session.id == "T")
        #expect(session.commands.map(\.name) == ["compact", "pdf"])
        let model = try #require(session.options.first { $0.category == "model" })
        #expect(model.currentValue == "m1" && model.choices.map(\.value) == ["m1", "m2"])
        #expect(session.options.first { $0.category == "thought_level" }?.currentValue == "high")

        // Switching to a model without "high" falls back to its default effort.
        let updated = try await client.setOption(session: "T", option: model, value: "m2")
        #expect(updated?.first { $0.category == "thought_level" }?.currentValue == "medium")

        let stop = try await client.prompt(session: "T", blocks: ActiveDocumentContext(
            file: URL(fileURLWithPath: "/w/a.md"), root: URL(fileURLWithPath: "/w"), scope: .library).promptBlocks(userText: "/pdf go", protectedNote: false))
        #expect(stop == "end_turn")
        let turn = try #require(server.sent.current.first { $0["method"]?.stringValue == "turn/start" })
        #expect(turn["params"]?["model"]?.stringValue == "m2")
        #expect(turn["params"]?["input"]?.arrayValue?.first?["type"]?.stringValue == "skill")
        let u = updates.current
        #expect(u.prefix(2) == [.message("Hi"), .message("\n\nAgain")])
        guard case .toolCall(let call) = u[2] else { Issue.record("no tool call"); return }
        #expect(call.kind == "edit" && call.paths == ["/w/a.md"])
        for _ in 0..<100 where server.approval.current == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        // /w/a.md is "being edited by hand": the change is declined.
        #expect(server.approval.current?["decision"]?.stringValue == "decline")
    }
}

/// Real agents, opt-in: `KING_AI_E2E=1 scripts/test.sh --filter AIEndToEnd`. Uses the user's CLIs and accounts.
@Suite(.enabled(if: ProcessInfo.processInfo.environment["KING_AI_E2E"] != nil))
struct AIEndToEndTests {
    @Test(arguments: [AIAgentID.codex, .google, .grok])
    func agentEditsAFile(_ id: AIAgentID) async throws {
        let (path, agents) = AIDiscoveryService.detectAll()
        let status = try #require(agents.first { $0.id == id && $0.isReady })
        let dir = TempDir("king-e2e")
        let file = dir.write("note.md", "# Title\n\nline a\nline b\n")
        let updates = Locked<[ACPUpdate]>([])
        let client = try await AIAgentClients.start(status, cwd: dir.url, path: path, handlers: .init(
            update: { _, u in updates.withLock { $0.append(u) } },
            permission: { _, call, options in AIWritePolicy.option(for: AIWritePolicy.decide(call, protected: []), in: options) },
            readFile: { p, _, _ in try String(contentsOfFile: p, encoding: .utf8) },
            writeFile: { p, c in try c.write(toFile: p, atomically: true, encoding: .utf8) },
            exited: { _, _ in }))
        defer { client.shutdown() }
        let session = try await client.newSession(cwd: dir.url)
        #expect(session.options.contains { $0.category == "model" })
        let ctx = ActiveDocumentContext(file: file, root: dir.url, scope: .library)
        let stop = try await client.prompt(session: session.id,
                                           blocks: ctx.promptBlocks(userText: "把 line b 改成 line B，不要做其他修改。", protectedNote: false))
        #expect(stop == "end_turn")
        #expect(try String(contentsOf: file, encoding: .utf8).contains("line B"))
        #expect(updates.current.contains { if case .message = $0 { return true }; return false })
    }
}
