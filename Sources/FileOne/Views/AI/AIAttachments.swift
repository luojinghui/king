import SwiftUI
import AppKit
import UniformTypeIdentifiers
import KingServices
import FileOneCore

/// Pasting and dropping into the AI input (spec/v7/14-agents.md §7.4).
@MainActor
enum AIAttachments {
    static let maxImageBytes: Int64 = 20 * 1024 * 1024
    static let longTextChars = 2000
    static let longTextLines = 50
    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "tif", "tiff", "bmp"]

    /// Handles ⌘V. Returns false to let the text field paste plain text itself.
    static func paste(_ pb: NSPasteboard, into c: AgentConversation, notice: (String) -> Void) -> Bool {
        // Files copied in Finder (they also carry an icon image: check them first).
        if let urls = pb.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            for u in urls { addFile(u, to: c, notice: notice) }
            return true
        }
        // Image data (screenshots, images copied from pages).
        if let image = NSImage(pasteboard: pb), pb.availableType(from: [.png, .tiff]) != nil,
           pb.string(forType: .string) == nil || pb.availableType(from: [.png]) != nil {
            saveImage(image, to: c, notice: notice)
            return true
        }
        // Long text becomes a collapsed card.
        if let text = pb.string(forType: .string), isLong(text) {
            saveText(text, to: c)
            return true
        }
        return false
    }

    static func isLong(_ text: String) -> Bool {
        text.count > longTextChars || text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 } >= longTextLines
    }

    /// Drops from Finder, the gallery, project trees or other apps.
    static func load(_ providers: [NSItemProvider], into c: AgentConversation, notice: @escaping (String) -> Void) {
        for p in providers {
            if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                c.beginAttachmentLoad()
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    Task { @MainActor in
                        if let url { addFile(url, to: c, notice: notice) }
                        c.endAttachmentLoad()
                    }
                }
            } else if p.canLoadObject(ofClass: NSImage.self) {
                c.beginAttachmentLoad()
                _ = p.loadObject(ofClass: NSImage.self) { obj, _ in
                    let image = obj as? NSImage
                    Task { @MainActor in
                        if let image { saveImage(image, to: c, notice: notice) }
                        c.endAttachmentLoad()
                    }
                }
            }
        }
    }

    /// A file by path (no copy). Folders and King locations become `@` references instead.
    static func addFile(_ url: URL, to c: AgentConversation, notice: (String) -> Void) {
        guard c.attachments.count < 10 else { notice(L("A message can have at most 10 attachments", zh: "一条消息最多 10 个附件")); return }
        let ws = Workspace.shared
        if FileService.isDirectory(url) {
            if let p = ws.projectContaining(url), p.rootURL.standardizedFileURL.path == url.standardizedFileURL.path {
                c.addReference(AgentAnchor(kind: .project, projectID: p.id, name: p.name))
            } else {
                c.addReference(AgentAnchor(kind: .folder, path: url.path, name: url.lastPathComponent))
            }
            return
        }
        let size = Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        let isImage = imageExtensions.contains(url.pathExtension.lowercased())
        if isImage && size > maxImageBytes { notice(L("Image exceeds 20 MB", zh: "图片超过 20 MB")); return }
        c.addAttachment(AgentAttachment(kind: isImage ? .image : .file, path: url.path, name: url.lastPathComponent, size: size))
    }

    static func saveImage(_ image: NSImage, to c: AgentConversation, notice: (String) -> Void) {
        guard c.attachments.count < 10 else { notice(L("A message can have at most 10 attachments", zh: "一条消息最多 10 个附件")); return }
        guard let tiff = image.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
              let png = rep.representation(using: .png, properties: [:]) else { return }
        guard Int64(png.count) <= maxImageBytes else { notice(L("Image exceeds 20 MB", zh: "图片超过 20 MB")); return }
        let folder = AIAssistant.shared.store.attachmentsFolder(c.id)
        let name = L("Image \(Self.stamp()).png", zh: "图片 \(Self.stamp()).png")
        let url = folder.appendingPathComponent(name)
        c.beginAttachmentLoad()
        Task {
            let ok: Bool = await Task.detached(priority: .userInitiated) {
                (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil
                    && (try? png.write(to: url, options: .atomic)) != nil
            }.value
            if ok { c.addAttachment(AgentAttachment(kind: .image, path: url.path, name: name, size: Int64(png.count))) }
            c.endAttachmentLoad()
        }
    }

    static func saveText(_ text: String, to c: AgentConversation) {
        let folder = AIAssistant.shared.store.attachmentsFolder(c.id)
        let url = folder.appendingPathComponent(L("Pasted text \(Self.stamp()).txt", zh: "粘贴的文本 \(Self.stamp()).txt"))
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard (try? Data(text.utf8).write(to: url, options: .atomic)) != nil else { return }
        let lines = text.reduce(1) { $1 == "\n" ? $0 + 1 : $0 }
        c.addAttachment(AgentAttachment(kind: .text, path: url.path, name: L("Pasted text", zh: "粘贴的文本"), size: Int64(text.utf8.count), lines: lines))
    }

    private static func stamp() -> String {
        let f = DateFormatter()
        f.dateFormat = "HHmmss-SSS"
        return f.string(from: Date())
    }
}

/// An `@` match: a library or project file / folder, or a whole project (spec §7.3).
struct AIMention {
    var anchor: AgentAnchor
    var detail: String
    var icon: String

    @MainActor
    static func search(_ query: String, workspace ws: Workspace, limit: Int = 6) -> [AIMention] {
        var out: [AIMention] = []
        let q = query.lowercased()
        for p in ws.projects.projects where q.isEmpty || p.name.lowercased().contains(q) {
            out.append(AIMention(anchor: AgentAnchor(kind: .project, projectID: p.id, name: p.name),
                                 detail: AIToolRow.abbreviate(p.rootURL.path), icon: "shippingbox"))
            if out.count >= 2 { break }
        }
        let matches: [QuickOpenEntry] = q.isEmpty
            ? Array(QuickOpenService.shared.index.entries(in: .library).sorted { $0.modified > $1.modified }.prefix(limit))
            : QuickOpenService.shared.index.search(query, limit: limit * 2).map(\.entry)
        for e in matches where out.count < limit {
            let where_: String
            switch e.scope {
            case .library: where_ = e.folder.isEmpty ? L("Space", zh: "空间") : e.folder
            case .project(let id): where_ = [ws.project(id)?.name, e.folder.isEmpty ? nil : e.folder].compactMap { $0 }.joined(separator: "/")
            }
            out.append(AIMention(anchor: AgentAnchor(kind: e.isFolder ? .folder : .document, path: e.path, name: e.name),
                                 detail: where_, icon: e.isFolder ? "folder" : "doc.text"))
        }
        return Array(out.prefix(limit))
    }
}

// MARK: - Views

/// Attachments and `@` references above the input: thumbnails, file cards, chips (spec §7.4).
struct AIAttachmentBar: View {
    @Bindable var conversation: AgentConversation

    var body: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .bottom, spacing: 8) {
                ForEach(conversation.attachments) { a in
                    AIAttachmentTile(attachment: a, compact: false) { conversation.removeAttachment(a.id) }
                }
                if conversation.attachmentsLoading > 0 {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14))
                        .frame(width: 56, height: 56)
                        .overlay(ProgressView().controlSize(.small))
                }
                ForEach(conversation.references, id: \.self) { r in
                    AIReferenceChip(anchor: r) { conversation.removeReference(r) }
                }
            }
            .padding(.top, 7)
            .padding(.trailing, 7)
        }
        .scrollIndicators(.never)
    }
}

/// One attachment: image thumbnail, or a file / pasted-text card. `onRemove` nil → no ✕ (sent messages).
struct AIAttachmentTile: View {
    let attachment: AgentAttachment
    let compact: Bool
    var onRemove: (() -> Void)?
    @State private var hovering = false

    var body: some View {
        Group {
            if attachment.kind == .image {
                AIImageThumb(url: attachment.url, width: compact ? 120 : 56, height: compact ? 80 : 56)
            } else {
                card
            }
        }
        .overlay(alignment: .topTrailing) {
            if let onRemove, hovering {
                Button(action: onRemove) {
                    Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(Color(nsColor: .windowBackgroundColor))
                        .frame(width: 17, height: 17)
                        .background(Circle().fill(Color.primary))
                }
                .buttonStyle(.plain)
                .offset(x: 6, y: -6)
                .accessibilityLabel(L("Remove", zh: "移除"))
            }
        }
        .onHover { hovering = $0 }
        .onTapGesture(count: 2) { NSWorkspace.shared.open(attachment.url) }
        .hoverTip(attachment.name)
    }

    private var card: some View {
        HStack(spacing: 9) {
            Text(badge)
                .font(.system(size: compact ? 8.5 : 9.5, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: compact ? 26 : 34, height: compact ? 30 : 40)
                .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(badgeColor))
            VStack(alignment: .leading, spacing: 2) {
                Text(attachment.name).font(.ui(size: 12, weight: .medium)).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.ui(size: 11)).foregroundStyle(.tertiary)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 8)
        .padding(.trailing, 12)
        .frame(minWidth: compact ? 140 : 170, maxWidth: 220)
        .frame(height: compact ? 44 : 56)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
    }

    private var badge: String {
        if attachment.kind == .text { return "TXT" }
        let ext = attachment.url.pathExtension.uppercased()
        return ext.isEmpty ? "FILE" : String(ext.prefix(4))
    }

    private var badgeColor: Color {
        switch attachment.url.pathExtension.lowercased() {
        case "pdf": return Color(red: 0.79, green: 0.22, blue: 0.17)
        case "xls", "xlsx", "csv", "numbers": return Color(red: 0.18, green: 0.62, blue: 0.4)
        case "doc", "docx", "pages": return Color(red: 0.24, green: 0.44, blue: 0.94)
        case "ppt", "pptx", "key": return Color(red: 0.9, green: 0.5, blue: 0.16)
        case "zip", "gz", "tar": return Color(red: 0.48, green: 0.35, blue: 0.97)
        default: return Color(red: 0.54, green: 0.52, blue: 0.5)
        }
    }

    private var detail: String {
        if attachment.kind == .text, let n = attachment.lines { return L("\(n) lines", zh: "\(n) 行") }
        return ByteCountFormatter.string(fromByteCount: attachment.size, countStyle: .file)
    }
}

/// A rounded image thumbnail loaded off the main thread.
struct AIImageThumb: View {
    let url: URL
    let width: CGFloat
    let height: CGFloat
    @State private var image: NSImage?

    var body: some View {
        ZStack {
            if let image {
                Image(nsImage: image).resizable().aspectRatio(contentMode: .fill)
            } else {
                Color.primary.opacity(0.05)
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.primary.opacity(0.14)))
        .task(id: url) {
            let u = url
            let size = CGSize(width: width * 2, height: height * 2)
            image = await Task.detached(priority: .userInitiated) { () -> NSImage? in
                guard let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                      let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, [
                        kCGImageSourceCreateThumbnailFromImageAlways: true,
                        kCGImageSourceThumbnailMaxPixelSize: max(size.width, size.height),
                        kCGImageSourceCreateThumbnailWithTransform: true,
                      ] as CFDictionary) else { return nil }
                return NSImage(cgImage: cg, size: .zero)
            }.value
        }
    }
}

/// A small `@` reference chip.
struct AIReferenceChip: View {
    let anchor: AgentAnchor
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: AIReferenceChip.symbol(anchor)).font(.system(size: 10.5))
            Text(anchor.name).lineLimit(1)
            if let onRemove {
                Button(action: onRemove) { Image(systemName: "xmark").font(.system(size: 8, weight: .bold)) }
                    .buttonStyle(.plain)
                    .foregroundStyle(.tertiary)
                    .accessibilityLabel(L("Remove Reference", zh: "移除引用"))
            }
        }
        .font(.ui(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 8)
        .frame(height: 22)
        .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.primary.opacity(0.06)))
    }

    static func symbol(_ a: AgentAnchor) -> String {
        switch a.kind {
        case .document: return "doc.text"
        case .folder: return "folder"
        case .project: return "shippingbox"
        case .webPage: return "globe"
        case .smart: return a.smart == "pinned" ? "pin" : "clock"
        case .none: return "sparkle"
        }
    }
}
