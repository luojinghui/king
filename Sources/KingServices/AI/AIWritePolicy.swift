import Foundation

/// What the agent may do (spec/v7/13-ai.md §3, r4): everything — reading, editing any file, creating,
/// moving or deleting files in the library and in projects, and running commands — except changing a file
/// the user is editing by hand. Unsaved manual edits always win.
public enum AIWritePolicy {
    public enum Decision: Equatable, Sendable {
        case allow
        /// Rejected because these files have unsaved manual edits.
        case rejectProtected([String])
    }

    /// `protected`: canonical paths (see `canonical`) of files with unsaved drafts or in manual editing.
    public static func decide(_ call: ACPToolCall, protected: Set<String>) -> Decision {
        guard call.mayWrite, !protected.isEmpty else { return .allow }
        let hits = call.paths.map(canonical).filter(protected.contains)
        return hits.isEmpty ? .allow : .rejectProtected(hits)
    }

    public static func decideWrite(path: String, protected: Set<String>) -> Decision {
        let p = canonical(path)
        return protected.contains(p) ? .rejectProtected([p]) : .allow
    }

    /// The option to answer a permission request with: allow once / reject once, falling back to any
    /// option of the same polarity. nil → answer "cancelled".
    public static func option(for decision: Decision, in options: [ACPPermissionOption]) -> String? {
        let wanted: [String] = decision == .allow ? ["allow_once", "allow_always"] : ["reject_once", "reject_always"]
        for kind in wanted { if let o = options.first(where: { $0.kind == kind }) { return o.id } }
        return decision == .allow ? options.first?.id : nil
    }

    /// Absolute path with symlinks resolved (/tmp → /private/tmp), also for files that don't exist yet:
    /// the deepest existing ancestor goes through realpath(3), the rest is appended.
    public static func canonical(_ path: String) -> String {
        var url = URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL
        var tail: [String] = []
        while url.path != "/" {
            if let real = realpath(url.path, nil) {
                defer { free(real) }
                var out = URL(fileURLWithPath: String(cString: real))
                for c in tail.reversed() { out.appendPathComponent(c) }
                return out.path
            }
            tail.append(url.lastPathComponent)
            url.deleteLastPathComponent()
        }
        return URL(fileURLWithPath: (path as NSString).expandingTildeInPath).standardizedFileURL.path
    }
}

/// The document the conversation is about (spec/v7/13-ai.md §3): its path and where it lives. Every prompt
/// carries it, so the user never has to reference the file.
public struct ActiveDocumentContext: Sendable, Equatable {
    public enum Scope: Sendable, Equatable {
        case library
        case project(name: String)
        case other
    }

    public var file: URL
    /// Working directory for the agent: the library root or project root (the file's folder otherwise).
    public var root: URL
    public var scope: Scope

    public init(file: URL, root: URL?, scope: Scope) {
        self.file = file
        self.root = root ?? file.deletingLastPathComponent()
        self.scope = scope
    }

    /// Prompt blocks for one turn: the user's text first (so `/commands` are recognized), then a link to
    /// the document and a short note about the workspace.
    public func promptBlocks(userText: String, protectedNote: Bool, earlierConversation: String? = nil) -> [JSONValue] {
        var note = "[King] 用户当前在 King 中打开的文件：\(file.path)\n"
        switch scope {
        case .library: note += "它位于 King 文库（\(root.path)）。"
        case .project(let name): note += "它位于项目「\(name)」（\(root.path)）。"
        case .other: break
        }
        note += "除非用户另有所指，问题都针对这个文件；需要修改时直接编辑该文件。"
        if protectedNote {
            note += "注意：用户正在手动编辑该文件且有未保存的修改，不要修改它，把建议写在回复里。"
        }
        var blocks: [JSONValue] = [
            .object(["type": .string("text"), "text": .string(userText)]),
            .object(["type": .string("resource_link"), "uri": .string(file.absoluteString), "name": .string(file.lastPathComponent)]),
            .object(["type": .string("text"), "text": .string(note)]),
        ]
        if let earlier = earlierConversation, !earlier.isEmpty {
            blocks.append(.object(["type": .string("text"), "text": .string(
                "[King] 关于这个文件，此前的对话记录（可能来自其他 AI 模型，按时间顺序，供参考；当前问题见本条消息开头）：\n\n" + earlier)]))
        }
        return blocks
    }
}
