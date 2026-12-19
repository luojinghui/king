import Foundation

extension AgentContext {
    /// API models cannot access the local workspace. Only send content the user explicitly
    /// attached or referenced. Never reuse CLI instructions, resource links or the current anchor.
    public func apiPromptBlocks(userText: String, earlierConversation: String? = nil) throws -> [JSONValue] {
        func text(_ value: String) -> JSONValue {
            .object(["type": .string("text"), "text": .string(value)])
        }

        var blocks = [text(userText)]
        var textBytes = 128 * 1024
        var imageBytes = 20 * 1024 * 1024

        func appendText(_ url: URL, label: String) throws {
            let data = try Self.readFile(url, remaining: &textBytes, limitMessage: "每条消息的引用和文本附件合计不能超过 128 KB。")
            guard !data.contains(0), let content = String(data: data, encoding: .utf8) else {
                throw PromptError("「\(url.lastPathComponent)」不是 UTF-8 文本，请改为粘贴文本或移除该文件。")
            }
            blocks.append(text("[King] \(label)\n\n\(content)"))
        }

        for place in references {
            guard case .document = place.kind, let url = place.url else {
                throw PromptError("API 仅支持引用单个文本文件，请移除其他引用。")
            }
            try appendText(url, label: "引用文件「\(url.lastPathComponent)」")
        }
        for attachment in attachments {
            let url = attachment.url
            switch attachment.kind {
            case .text:
                try appendText(url, label: "粘贴的文本")
            case .file:
                try appendText(url, label: "附件「\(url.lastPathComponent)」")
            case .image:
                guard supportsImages, ["png", "jpg", "jpeg", "gif", "webp"].contains(url.pathExtension.lowercased()) else {
                    throw PromptError("API 图片附件仅支持 PNG、JPEG、GIF 和 WebP。")
                }
                let data = try Self.readFile(url, remaining: &imageBytes, limitMessage: "每条消息的图片合计不能超过 20 MB。")
                blocks.append(.object(["type": .string("image"), "mimeType": .string(attachment.mimeType),
                                       "data": .string(data.base64EncodedString())]))
            }
        }
        if let earlierConversation, !earlierConversation.isEmpty {
            blocks.append(text("[King] 此前的对话记录（供参考，当前问题见本条消息开头）\n\n" + earlierConversation))
        }
        return blocks
    }

    /// Check the open file itself, since an attachment could have changed since it was added.
    private static func readFile(_ url: URL, remaining: inout Int, limitMessage: String) throws -> Data {
        let unreadable = PromptError("无法读取「\(url.lastPathComponent)」，请选择可读取的普通文件。")
        guard url.isFileURL else { throw unreadable }
        let fd = open(url.path, O_RDONLY | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK)
        guard fd >= 0 else { throw unreadable }
        let file = FileHandle(fileDescriptor: fd)
        defer { try? file.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw unreadable }
        guard info.st_size <= remaining else { throw PromptError(limitMessage) }
        guard info.st_size > 0 else { return Data() }
        guard let data = try? file.read(upToCount: remaining + 1) else { throw unreadable }
        guard data.count <= remaining else { throw PromptError(limitMessage) }
        remaining -= data.count
        return data
    }

    private struct PromptError: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
