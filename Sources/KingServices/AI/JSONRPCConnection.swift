import Foundation
import FileOneCore

/// JSON-RPC 2.0 over newline-delimited JSON, both directions (ACP agents also send requests to the client).
/// Transport-agnostic: feed incoming lines with `receive(_:)`, outgoing lines go to `send`.
public final class JSONRPCConnection: @unchecked Sendable {
    public struct RPCError: Error, Sendable {
        public var code: Int
        public var message: String
        public init(code: Int, message: String) { self.code = code; self.message = message }
        public static func methodNotFound(_ m: String) -> RPCError { .init(code: -32601, message: "Method not found: \(m)") }
    }

    public typealias RequestHandler = @Sendable (_ method: String, _ params: JSONValue) async -> Result<JSONValue, RPCError>
    public typealias NotificationHandler = @Sendable (_ method: String, _ params: JSONValue) -> Void

    private let send: @Sendable (Data) -> Void
    private let lock = NSLock()
    private var nextID = 1
    private var pending: [Int: CheckedContinuation<JSONValue, Error>] = [:]
    private var closedReason: String?
    public var onRequest: RequestHandler?
    public var onNotification: NotificationHandler?

    public init(send: @escaping @Sendable (Data) -> Void) { self.send = send }

    /// Sends a request and waits for its result.
    public func request(_ method: String, _ params: JSONValue) async throws -> JSONValue {
        try await withCheckedThrowingContinuation { (c: CheckedContinuation<JSONValue, Error>) in
            lock.lock()
            if let reason = closedReason { lock.unlock(); c.resume(throwing: AIError.disconnected(reason)); return }
            let id = nextID
            nextID += 1
            pending[id] = c
            lock.unlock()
            write(["jsonrpc": .string("2.0"), "id": .number(Double(id)), "method": .string(method), "params": params])
        }
    }

    public func notify(_ method: String, _ params: JSONValue? = nil) {
        var msg: [String: JSONValue] = ["jsonrpc": .string("2.0"), "method": .string(method)]
        if let params { msg["params"] = params }
        write(msg)
    }

    /// Handles one incoming line.
    public func receive(_ line: Data) {
        guard let msg = try? JSONDecoder().decode(JSONValue.self, from: line), let obj = msg.objectValue else { return }
        let method = obj["method"]?.stringValue
        let id = obj["id"]
        if let method {
            let params = obj["params"] ?? .null
            if let id, id != .null {
                let handler = onRequest
                Task {
                    let result = await handler?(method, params) ?? .failure(.methodNotFound(method))
                    switch result {
                    case .success(let v):
                        self.write(["jsonrpc": .string("2.0"), "id": id, "result": v])
                    case .failure(let e):
                        self.write(["jsonrpc": .string("2.0"), "id": id,
                                    "error": .object(["code": .number(Double(e.code)), "message": .string(e.message)])])
                    }
                }
            } else {
                onNotification?(method, params)
            }
            return
        }
        guard let n = id?.doubleValue else { return }
        lock.lock()
        let c = pending.removeValue(forKey: Int(n))
        lock.unlock()
        guard let c else { return }
        if let err = obj["error"], err != .null {
            c.resume(throwing: AIError.rpc(code: Int(err["code"]?.doubleValue ?? 0),
                                           message: err["message"]?.stringValue ?? L("Unknown error", zh: "未知错误")))
        } else {
            c.resume(returning: obj["result"] ?? .null)
        }
    }

    /// Fails every pending request; later requests fail immediately.
    public func close(reason: String) {
        lock.lock()
        closedReason = reason
        let waiting = pending
        pending = [:]
        lock.unlock()
        waiting.values.forEach { $0.resume(throwing: AIError.disconnected(reason)) }
    }

    private func write(_ obj: [String: JSONValue]) {
        guard let data = try? JSONEncoder().encode(JSONValue.object(obj)) else { return }
        send(data)
    }
}

// MARK: - JSONValue conveniences

extension JSONValue {
    public var arrayValue: [JSONValue]? { if case .array(let a) = self { return a }; return nil }
    public var boolValue: Bool? { if case .bool(let b) = self { return b }; return nil }
}
