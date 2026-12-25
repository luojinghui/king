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

    @Test func findsNodeVersionFoldersNewestFirst() {
        let home = TempDir("king-home")
        for v in ["v9.1.0", "v24.13.1", "v18.0.0"] { home.write(".nvm/versions/node/\(v)/bin/node") }
        home.write(".fnm/node-versions/v20.0.0/installation/bin/node")
        let root = home.url.path
        #expect(AIDiscoveryService.nodeVersionFolders(home: root) == [
            "\(root)/.nvm/versions/node/v24.13.1/bin", "\(root)/.nvm/versions/node/v18.0.0/bin",
            "\(root)/.nvm/versions/node/v9.1.0/bin", "\(root)/.fnm/node-versions/v20.0.0/installation/bin",
        ])
    }

    @Test func agentEnvironmentPutsTheExecutableFolderFirst() {
        let env = AIDiscoveryService.environment(path: ["/usr/bin", "/n/bin"], executable: URL(fileURLWithPath: "/n/bin/codex"))
        #expect(env["PATH"] == "/n/bin:/usr/bin")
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

    @Test func allowsEveryRequest() {
        let options = [ACPPermissionOption(id: "r", name: "Reject", kind: "reject_once"),
                       ACPPermissionOption(id: "aa", name: "Always", kind: "allow_always"),
                       ACPPermissionOption(id: "a", name: "Allow", kind: "allow_once")]
        #expect(AIWritePolicy.allowOption(in: options) == "a")
        #expect(AIWritePolicy.allowOption(in: Array(options.prefix(2))) == "aa")
        #expect(AIWritePolicy.allowOption(in: []) == nil)
        #expect(AIWritePolicy.canonical("/tmp/x/y.md") == "/private/tmp/x/y.md")
    }

    @Test func promptPutsUserTextFirst() {
        let doc = AgentPlace(kind: .document, url: URL(fileURLWithPath: "/lib/a.md"), name: "a.md", container: "项目「P」（/lib）")
        let blocks = AgentContext(anchor: doc).promptBlocks(userText: "/compact")
        #expect(blocks.count == 3 && blocks[0]["text"]?.stringValue == "/compact")
        #expect(blocks[1]["uri"]?.stringValue == "file:///lib/a.md")
        #expect(blocks[2]["text"]?.stringValue?.contains("项目「P」") == true || blocks[2]["text"]?.stringValue?.contains("Project") == true)
        #expect(blocks[2]["text"]?.stringValue?.contains("直接编辑该文件") == true || blocks[2]["text"]?.stringValue?.contains("edit this file directly") == true)
    }

    @Test func promptDescribesPlacesReferencesAndAttachments() throws {
        let dir = TempDir("king-ctx")
        let img = dir.write("shot.png", "PNG")
        let pasted = dir.write("t.txt", "long text")
        let folder = AgentPlace(kind: .folder, url: URL(fileURLWithPath: "/lib/周报"), name: "周报", container: "空间（/lib）")
        let project = AgentPlace(kind: .project(root: URL(fileURLWithPath: "/w"), branch: "main", selection: nil),
                                 url: URL(fileURLWithPath: "/w"), name: "W")
        let ctx = AgentContext(anchor: folder, references: [project],
                               attachments: [AgentAttachment(kind: .image, path: img.path, name: "shot.png", size: 3),
                                             AgentAttachment(kind: .text, path: pasted.path, name: "粘贴的文本", size: 9, lines: 1),
                                             AgentAttachment(kind: .file, path: "/d/r.pdf", name: "r.pdf", size: 1)],
                               supportsImages: true)
        let blocks = ctx.promptBlocks(userText: "整理", earlierConversation: "用户：之前")
        #expect(blocks.first?["text"]?.stringValue == "整理")
        let image = try #require(blocks.first { $0["type"]?.stringValue == "image" })
        #expect(image["data"]?.stringValue == Data("PNG".utf8).base64EncodedString())
        #expect(image["uri"]?.stringValue == img.absoluteString)
        #expect(blocks.filter { $0["type"]?.stringValue == "resource_link" }.compactMap { $0["uri"]?.stringValue }
                == ["file:///lib/%E5%91%A8%E6%8A%A5", "file:///w"])
        let texts = blocks.compactMap { $0["type"]?.stringValue == "text" ? $0["text"]?.stringValue : nil }
        #expect(texts.contains { ($0.contains("新建文件时默认放在这里") || $0.contains("put new files here by default")) && ($0.contains("项目「W」：/w（分支 main）") || $0.contains("Project “W”: /w (branch main)")) && ($0.contains("r.pdf：/d/r.pdf") || $0.contains("r.pdf: /d/r.pdf")) })
        #expect(texts.contains { $0.contains("long text") })
        #expect(texts.last?.contains("用户：之前") == true)
        // Without image support the image goes by path.
        let plain = AgentContext(anchor: nil, attachments: ctx.attachments.prefix(1).map { $0 }).promptBlocks(userText: "看图")
        #expect(!plain.contains { $0["type"]?.stringValue == "image" })
        #expect(plain.last?["text"]?.stringValue?.contains(img.path) == true)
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
            case "thread/resume": reply(#"{"thread":{"id":"OLD"},"model":"m2","reasoningEffort":"medium"}"#)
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
            permission: { _, _, options in AIWritePolicy.allowOption(in: options) },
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

        var blocks = AgentContext(anchor: AgentPlace(kind: .document, url: URL(fileURLWithPath: "/w/a.md"), name: "a.md"))
            .promptBlocks(userText: "/pdf go")
        blocks.append(.object(["type": .string("image"), "mimeType": .string("image/png"), "data": .string(""),
                               "uri": .string("file:///w/shot.png")]))
        let stop = try await client.prompt(session: "T", blocks: blocks)
        #expect(stop == "end_turn")
        let turn = try #require(server.sent.current.first { $0["method"]?.stringValue == "turn/start" })
        #expect(turn["params"]?["model"]?.stringValue == "m2")
        #expect(turn["params"]?["input"]?.arrayValue?.first?["type"]?.stringValue == "skill")
        #expect(turn["params"]?["input"]?.arrayValue?.last?["path"]?.stringValue == "/w/shot.png")
        let u = updates.current
        #expect(u.prefix(2) == [.message("Hi"), .message("\n\nAgain")])
        guard case .toolCall(let call) = u[2] else { Issue.record("no tool call"); return }
        #expect(call.kind == "edit" && call.paths == ["/w/a.md"])
        for _ in 0..<100 where server.approval.current == nil { try await Task.sleep(nanoseconds: 10_000_000) }
        // AI 优先: every change is accepted.
        #expect(server.approval.current?["decision"]?.stringValue == "accept")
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
            permission: { _, _, options in AIWritePolicy.allowOption(in: options) },
            readFile: { p, _, _ in try String(contentsOfFile: p, encoding: .utf8) },
            writeFile: { p, c in try c.write(toFile: p, atomically: true, encoding: .utf8) },
            exited: { _, _ in }))
        defer { client.shutdown() }
        let session = try await client.newSession(cwd: dir.url)
        #expect(session.options.contains { $0.category == "model" })
        let ctx = AgentContext(anchor: AgentPlace(kind: .document, url: file, name: file.lastPathComponent))
        let stop = try await client.prompt(session: session.id,
                                           blocks: ctx.promptBlocks(userText: "把 line b 改成 line B，不要做其他修改。"))
        #expect(stop == "end_turn")
        #expect(try String(contentsOf: file, encoding: .utf8).contains("line B"))
        #expect(updates.current.contains { if case .message = $0 { return true }; return false })
    }
}

@Suite struct AgentResumeTests {
    @Test func codexResumesAThread() async throws {
        let server = CodexAppServerTests.FakeServer()
        let client = CodexAppServerClient(send: { server.handle($0) }, handlers: AIAgentHandlers(
            update: { _, _ in }, permission: { _, _, o in o.first?.id }, readFile: { _, _, _ in "" },
            writeFile: { _, _ in }, exited: { _, _ in }))
        server.client = client
        try await client.initialize()
        let s = try #require(try await client.resumeSession(id: "OLD", cwd: URL(fileURLWithPath: "/w")))
        #expect(s.id == "OLD" && s.options.first { $0.category == "model" }?.currentValue == "m2")
        let req = try #require(server.sent.current.first { $0["method"]?.stringValue == "thread/resume" })
        #expect(req["params"]?["threadId"]?.stringValue == "OLD" && req["params"]?["excludeTurns"]?.boolValue == true)
        #expect(client.supportsImages)
    }

    @Test func acpWithoutLoadSessionCannotResume() async throws {
        let agent = AITests.FakeAgent()
        let client = ACPClient(agent: .grok, send: { agent.handle($0) }, handlers: .init(
            update: { _, _ in }, permission: { _, _, _ in nil }, readFile: { _, _, _ in "" }, writeFile: { _, _ in }, exited: { _, _ in }))
        agent.client = client
        try await client.initialize()
        #expect(try await client.resumeSession(id: "S1", cwd: URL(fileURLWithPath: "/tmp")) == nil)
        #expect(!client.supportsImages)
    }
}
