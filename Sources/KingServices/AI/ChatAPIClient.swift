import Foundation
import FileOneCore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

/// Stateless Chat Completions. The conversation supplies the context for each turn.
public final class ChatAPIClient: AIAgentClient {
    public let agent: AIAgentID = .api
    public let supportsImages = true
    private let configuration: ChatAPIConfiguration
    private let handlers: AIAgentHandlers
    private let transport: URLSessionConfiguration
    /// A nil registry means shutdown. Each conversation can stop its own request.
    private let requests = Locked<[String: URLSessionDataTask]?>([:])

    public convenience init(configuration: ChatAPIConfiguration, handlers: AIAgentHandlers) {
        self.init(configuration: configuration, handlers: handlers, transport: .ephemeral)
    }

    init(configuration: ChatAPIConfiguration, handlers: AIAgentHandlers, transport: URLSessionConfiguration) {
        self.configuration = configuration
        self.handlers = handlers
        self.transport = transport
    }

    public var isRunning: Bool { requests.withLock { $0 != nil } }

    public func newSession(cwd: URL) async throws -> AIAgentSession {
        let model = configuration.model
        let option = ACPConfigOption(id: "model", name: L("Model", zh: "模型"), category: "model", currentValue: model,
                                     choices: [.init(value: model, name: model, description: nil)])
        return AIAgentSession(id: UUID().uuidString, options: [option], commands: [])
    }

    public func resumeSession(id: String, cwd: URL) async throws -> AIAgentSession? { nil }
    public func setOption(session: String, option: ACPConfigOption, value: String) async throws -> [ACPConfigOption]? { nil }

    public func cancel(session: String) { requests.withLock { $0?[session] }?.cancel() }

    public func shutdown() {
        let pending = requests.withLock { registry in
            defer { registry = nil }
            return registry
        }
        pending?.values.forEach { $0.cancel() }
    }

    func request(_ blocks: [JSONValue]) throws -> URLRequest {
        var parts: [JSONValue] = []
        var texts: [String] = []
        for block in blocks {
            switch block["type"]?.stringValue {
            case "text":
                guard let text = block["text"]?.stringValue else { continue }
                texts.append(text)
                parts.append(.object(["type": .string("text"), "text": .string(text)]))
            case "image":
                guard let mime = block["mimeType"]?.stringValue, let data = block["data"]?.stringValue else { continue }
                parts.append(.object(["type": .string("image_url"),
                                      "image_url": .object(["url": .string("data:\(mime);base64,\(data)")])]))
            default: continue
            }
        }
        // Text-only models may only accept string content.
        let content: JSONValue = parts.count == texts.count ? .string(texts.joined(separator: "\n\n")) : .array(parts)
        let message: JSONValue = .object(["role": .string("user"), "content": content])
        var request = URLRequest(url: configuration.endpoint, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if !configuration.apiKey.isEmpty {
            request.setValue("Bearer \(configuration.apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(JSONValue.object([
            "model": .string(configuration.model), "messages": .array([message]), "stream": .bool(true)
        ]))
        return request
    }

    public func prompt(session: String, blocks: [JSONValue]) async throws -> String {
        let request = try request(blocks)
        let (stream, sink) = AsyncThrowingStream<Data, Error>.makeStream()
        let http = URLSession(configuration: transport, delegate: ChatResponse(sink), delegateQueue: nil)
        defer { http.invalidateAndCancel() }
        let task = http.dataTask(with: request)
        let registered = requests.withLock { registry in
            guard registry != nil, registry?[session] == nil else { return false }
            registry?[session] = task
            return true
        }
        guard registered else { return "cancelled" }
        defer { _ = requests.withLock { $0?.removeValue(forKey: session) } }
        guard !Task.isCancelled else { return "cancelled" }
        task.resume()

        var receivedText = false
        var reason: String?
        do {
            for try await payload in stream {
                if Task.isCancelled { return "cancelled" }
                guard let reply = try? JSONDecoder().decode(JSONValue.self, from: payload),
                      reply["error"] == nil || reply["error"] == .null,
                      let choices = reply["choices"]?.arrayValue else { throw ChatResponse.invalid }
                guard let choice = choices.first else { continue } // usage only
                let message = choice["delta"] ?? choice["message"]
                if let thought = message?["reasoning_content"]?.stringValue, !thought.isEmpty {
                    handlers.update(session, .thought(thought))
                }
                if let text = message?["content"]?.stringValue, !text.isEmpty {
                    handlers.update(session, .message(text))
                    receivedText = true
                }
                if message?["refusal"]?.stringValue != nil { return "refusal" }
                if let finish = choice["finish_reason"]?.stringValue { reason = finish }
            }
        } catch {
            if Task.isCancelled || (error as? URLError)?.code == .cancelled { return "cancelled" }
            if let error = error as? AIError { throw error }
            if (error as? URLError)?.code == .timedOut { throw AIError.timeout(L("API request", zh: "API 请求")) }
            throw AIError.rpc(code: -1, message: L("Couldn’t connect to the API. Check the network and service URL.", zh: "无法连接 API，请检查网络与服务地址。"))
        }
        if Task.isCancelled { return "cancelled" }
        if reason == "length" { return "max_tokens" }
        if reason == "content_filter" { return "refusal" }
        guard receivedText else { throw ChatResponse.invalid }
        return "end_turn"
    }
}

/// Decodes one payload per SSE data line, or a single JSON reply for providers that ignore stream=true.
/// URLSession serializes these callbacks on its delegate queue.
private final class ChatResponse: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    static let invalid = AIError.rpc(code: -1, message: L("The API did not return valid conversation content. Check the service URL, model, and Chat Completions compatibility.", zh: "API 未返回有效的对话内容，请检查服务地址、模型与 Chat Completions 兼容性。"))
    private let sink: AsyncThrowingStream<Data, Error>.Continuation
    private let lines = LineBuffer()
    private var json: Data?
    private var bytesReceived = 0

    init(_ sink: AsyncThrowingStream<Data, Error>.Continuation) { self.sink = sink }

    // Never forward a credential or prompt to a redirect target.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
                    completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void) {
        let code = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else {
            // A provider's error body may echo the token or private request content.
            let hint: String = switch code {
            case 401, 403: L("Check the API Key and model access", zh: "请检查 API Key 和模型访问权限")
            case 429: L("Too many requests or insufficient quota. Try again later or check quota", zh: "请求过于频繁或额度不足，请稍后重试或检查额度")
            default: L("Check the service URL and model", zh: "请检查服务地址和模型")
            }
            sink.finish(throwing: AIError.rpc(code: code, message: L("API request failed (HTTP \(code)), \(hint).", zh: "API 请求失败（HTTP \(code)），\(hint)。")))
            completionHandler(.cancel)
            return
        }
        if response.mimeType != "text/event-stream" { json = Data() }
        completionHandler(.allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        // Bound malformed responses, including an endless SSE line without a newline.
        bytesReceived += data.count
        guard bytesReceived <= 32 * 1024 * 1024 else {
            sink.finish(throwing: AIError.rpc(code: -1, message: L("API response exceeded 32 MB; stopped receiving.", zh: "API 响应超过 32 MB，已停止接收。")))
            dataTask.cancel()
            return
        }
        if json != nil {
            json?.append(data)
        } else {
            for line in lines.append(data) { emit(line) }
        }
    }

    private func emit(_ line: Data) {
        guard line.starts(with: "data:".utf8) else { return }
        let payload = String(decoding: line.dropFirst(5), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        if payload == "[DONE]" { sink.finish() }
        else if !payload.isEmpty { sink.yield(Data(payload.utf8)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        if let error { sink.finish(throwing: error); return }
        if let json { sink.yield(json) }
        else if let line = lines.flush() { emit(line) }
        sink.finish()
    }
}
