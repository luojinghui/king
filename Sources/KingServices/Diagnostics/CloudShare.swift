import Foundation
import FileOneCore

/// Uploads a file to luojh.com 云传 (`POST /api/cloud`, multipart). The service returns a short
/// query code; anyone with it can download the file at `https://luojh.com/cloud?pwd=<code>` for 7 days.
public struct CloudShare: Sendable {
    public struct Result: Sendable, Equatable {
        public var password: String
        public var messageId: String
        public var link: URL { URL(string: "https://luojh.com/cloud?pwd=\(password)")! }
    }

    public var endpoint = URL(string: "https://luojh.com/api/cloud")!
    /// Query code length (the service accepts 2–4).
    public var passwordLength = 4
    public var session: URLSession = .shared

    public init() {}

    public func upload(file: URL, text: String) async throws -> Result {
        let data = try Data(contentsOf: file)
        let boundary = "King-\(UUID().uuidString)"
        var request = URLRequest(url: endpoint, timeoutInterval: 600)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        let body = Self.multipart(boundary: boundary,
                                  fields: [("text", text), ("passwordLength", String(passwordLength)),
                                           ("relativePaths", file.lastPathComponent)],
                                  file: (field: "files", name: file.lastPathComponent, mime: "application/zip", data: data))
        let (reply, response) = try await session.upload(for: request, from: body)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        return try Self.parse(reply, status: status)
    }

    static func multipart(boundary: String, fields: [(String, String)],
                          file: (field: String, name: String, mime: String, data: Data)) -> Data {
        var body = Data()
        func add(_ s: String) { body.append(Data(s.utf8)) }
        for (name, value) in fields {
            add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n")
        }
        let filename = file.name.replacingOccurrences(of: "\"", with: "_")
        add("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(file.field)\"; filename=\"\(filename)\"\r\n")
        add("Content-Type: \(file.mime)\r\n\r\n")
        body.append(file.data)
        add("\r\n--\(boundary)--\r\n")
        return body
    }

    /// Response: `{ "state": 200, "message": "ok", "data": { "messageId": "...", "password": "abcd" } }`.
    static func parse(_ data: Data, status: Int) throws -> Result {
        struct Reply: Decodable {
            struct Payload: Decodable { var messageId: String; var password: String }
            var state: Int?
            var message: String?
            var data: Payload?
        }
        guard let reply = try? JSONDecoder().decode(Reply.self, from: data) else {
            throw error(L("Service returned unrecognized content (HTTP \(status))", zh: "服务返回无法识别的内容（HTTP \(status)）"))
        }
        guard (200..<300).contains(status), let payload = reply.data, !payload.password.isEmpty else {
            throw error(L("Upload failed: \(reply.message ?? "HTTP \(status)")", zh: "上传失败：\(reply.message ?? "HTTP \(status)")"))
        }
        return Result(password: payload.password, messageId: payload.messageId)
    }

    static func error(_ message: String) -> NSError {
        NSError(domain: "King.CloudShare", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
