import Foundation
import FileOneCore

/// Validated OpenAI-compatible Chat Completions settings. Keep the key and destination together
/// in Keychain so changing a preference can never redirect an existing credential.
public struct ChatAPIConfiguration: Sendable {
    public let baseURL: String
    public let endpoint: URL
    public let model: String
    public let apiKey: String

    public init(baseURL: String, model: String, apiKey: String, previous: Self? = nil) throws {
        var address = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        while address.hasSuffix("/") { address.removeLast() }
        guard let parts = URLComponents(string: address, encodingInvalidCharacters: false),
              let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.query == nil, parts.fragment == nil,
              let url = parts.url else {
            throw Invalid(L("Enter a valid API URL without credentials, query parameters, or fragments.", zh: "请填写有效的 API 地址，不要包含凭据、查询参数或片段。"))
        }
        let local = ["localhost", "127.0.0.1", "[::1]", "::1"].contains(host)
        guard parts.scheme?.lowercased() == "https" || (local && parts.scheme?.lowercased() == "http") else {
            throw Invalid(L("Use an HTTPS URL. HTTP is allowed only for local services.", zh: "请使用 HTTPS 地址。仅本机服务可使用 HTTP。"))
        }
        self.baseURL = address
        endpoint = address.hasSuffix("/chat/completions") ? url : url.appendingPathComponent("chat/completions")
        self.model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !self.model.isEmpty, !self.model.contains(where: \.isNewline) else {
            throw Invalid(L("Enter a model ID.", zh: "请填写模型 ID。"))
        }
        var key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        if key.isEmpty, let previous, previous.endpoint == endpoint { key = previous.apiKey }
        guard !key.isEmpty || local else { throw Invalid(L("Enter an API Key. After changing the URL, enter the key again.", zh: "请填写 API Key。更改地址后需要重新输入密钥。")) }
        guard key.utf8.allSatisfy({ (33...126).contains($0) }) else { throw Invalid(L("API Key contains invalid characters.", zh: "API Key 含有无效字符。")) }
        self.apiKey = key
    }

    private struct Invalid: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
