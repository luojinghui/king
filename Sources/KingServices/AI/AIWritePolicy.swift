import Foundation

/// What the agent may do (spec/v7/14-agents.md §3, AI 优先): everything — reading, editing any file (also one
/// the user is editing; the user's unsaved text is backed up by the app), creating, moving or deleting files in
/// the library and in projects, and running commands.
public enum AIWritePolicy {
    /// The option that allows a permission request once (falling back to "always", then to any option).
    public static func allowOption(in options: [ACPPermissionOption]) -> String? {
        for kind in ["allow_once", "allow_always"] { if let o = options.first(where: { $0.kind == kind }) { return o.id } }
        return options.first?.id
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

/// A place resolved for the prompt: what it is and where it lives (spec §2, §7.3).
public struct AgentPlace: Sendable, Equatable {
    public enum Kind: Sendable, Equatable {
        case document
        case folder
        /// `selection`: the file or folder selected in the project, if any.
        case project(root: URL, branch: String?, selection: URL?)
        /// A text snapshot of a page in King's built-in browser (read-only for the agent).
        case webPage(url: String)
        /// 最近 / 置顶: a few of the items shown.
        case smart(items: [URL])
    }

    public var kind: Kind
    /// Document, folder or snapshot file; the project root for projects; nil for smart views.
    public var url: URL?
    public var name: String
    /// 「空间（/path）」, 「项目「X」（/path）」… nil when unknown.
    public var container: String?

    public init(kind: Kind, url: URL?, name: String, container: String? = nil) {
        self.kind = kind; self.url = url; self.name = name; self.container = container
    }

    /// Files and folders handed to the agent as `resource_link`s.
    var links: [URL] {
        switch kind {
        case .project(let root, _, let sel): return [sel ?? root]
        case .smart: return []
        default: return url.map { [$0] } ?? []
        }
    }

    /// The anchor sentence: where the user is.
    var anchorNote: String {
        let inside = container.map { "它位于\($0)。" } ?? ""
        switch kind {
        case .document:
            return "[King] 用户当前在 King 中打开的文件：\(url?.path ?? name)。\(inside)除非用户另有所指，问题都针对这个文件；需要修改时直接编辑该文件。"
        case .folder:
            return "[King] 用户当前在 King 的文件夹：\(url?.path ?? name)。\(inside)除非用户另有所指，问题都针对这个文件夹；需要新建文件时默认放在这里。"
        case .project(let root, let branch, let sel):
            var s = "[King] 用户当前在项目「\(name)」（\(root.path)\(branch.map { "，Git 分支 \($0)" } ?? "")）。"
            if let sel { s += "当前选中：\(sel.path)。" }
            return s + "除非用户另有所指，问题都针对这个项目。"
        case .webPage(let url):
            return "[King] 用户正在 King 内置浏览器中查看网页「\(name)」（\(url)）。该网页当前内容的文本快照保存在："
                + "\(self.url?.path ?? "")（每次提问前刷新）。除非用户另有所指，问题都针对这个网页；不要修改该快照文件，把回答写在回复里。"
        case .smart(let items):
            var s = "[King] 用户正在 King 的「\(name)」视图。"
            if !items.isEmpty { s += "视图中的条目：\n" + items.map { "- \($0.path)" }.joined(separator: "\n") }
            return s
        }
    }

    /// One line in the reference list.
    var referenceLine: String {
        switch kind {
        case .document: return "- 文件：\(url?.path ?? name)"
        case .folder: return "- 文件夹：\(url?.path ?? name)"
        case .project(let root, let branch, _): return "- 项目「\(name)」：\(root.path)\(branch.map { "（分支 \($0)）" } ?? "")"
        case .webPage(let u): return "- 网页「\(name)」（\(u)）的文本快照：\(url?.path ?? "")"
        case .smart: return "- \(name)"
        }
    }
}

/// Everything one prompt carries besides the user's words (spec §2, §7.3, §7.4): the place the conversation
/// started, the user's `@` references, attachments, and on a fresh session the earlier conversation.
public struct AgentContext: Sendable, Equatable {
    public var anchor: AgentPlace?
    public var references: [AgentPlace]
    public var attachments: [AgentAttachment]
    /// The agent accepts image blocks (ACP `promptCapabilities.image`, Codex `localImage`).
    public var supportsImages: Bool

    public init(anchor: AgentPlace?, references: [AgentPlace] = [], attachments: [AgentAttachment] = [], supportsImages: Bool = false) {
        self.anchor = anchor; self.references = references; self.attachments = attachments; self.supportsImages = supportsImages
    }

    /// Prompt blocks for one turn. The user's text comes first so `/commands` are recognized.
    public func promptBlocks(userText: String, earlierConversation: String? = nil) -> [JSONValue] {
        var blocks: [JSONValue] = [.object(["type": .string("text"), "text": .string(userText)])]

        // Images the agent can see; everything else by path.
        var listed: [String] = []
        var pasted: [String] = []
        for a in attachments {
            switch a.kind {
            case .image where supportsImages:
                if let data = try? Data(contentsOf: a.url) {
                    blocks.append(.object(["type": .string("image"), "mimeType": .string(a.mimeType),
                                           "data": .string(data.base64EncodedString()), "uri": .string(a.url.absoluteString)]))
                } else {
                    listed.append("- 图片：\(a.path)")
                }
            case .image: listed.append("- 图片：\(a.path)")
            case .file: listed.append("- \(a.name)：\(a.path)")
            case .text:
                if let t = try? String(contentsOf: a.url, encoding: .utf8) { pasted.append(t) }
            }
        }

        var seen: Set<URL> = []
        for place in [anchor].compactMap({ $0 }) + references {
            for u in place.links where seen.insert(u.standardizedFileURL).inserted {
                blocks.append(.object(["type": .string("resource_link"), "uri": .string(u.absoluteString), "name": .string(u.lastPathComponent)]))
            }
        }

        var notes: [String] = []
        if let anchor { notes.append(anchor.anchorNote) }
        if !references.isEmpty { notes.append("[King] 用户引用了：\n" + references.map(\.referenceLine).joined(separator: "\n")) }
        if !listed.isEmpty { notes.append("[King] 用户附上的文件：\n" + listed.joined(separator: "\n")) }
        if !notes.isEmpty { blocks.append(.object(["type": .string("text"), "text": .string(notes.joined(separator: "\n\n"))])) }
        for t in pasted {
            blocks.append(.object(["type": .string("text"), "text": .string("[King] 用户粘贴的文本：\n\n" + t)]))
        }
        if let earlier = earlierConversation, !earlier.isEmpty {
            blocks.append(.object(["type": .string("text"), "text": .string(
                "[King] 此前的对话记录（可能来自其他 AI 模型，按时间顺序，供参考；当前问题见本条消息开头）：\n\n" + earlier)]))
        }
        return blocks
    }
}
