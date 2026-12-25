import SwiftUI
import AppKit
import FileOneCore
import KingServices

/// Drives diff-view.js (spec/v7/12-git.md §3). One shared page: only one diff is on screen at a time.
@MainActor @Observable
final class GitDiffController: WebSurfaceOwner, WebBridgeClient {
    static let shared = GitDiffController()

    @ObservationIgnored let webView: KingWebView
    /// 1-based current change and total, as reported by the page.
    private(set) var index = 0
    private(set) var total = 0
    @ObservationIgnored private var loadedKey: String?
    @ObservationIgnored private var loadedID: String?

    private init() {
        webView = WebSurfacePool.shared.take(.diff)
        webView.bridge.client = self
        webView.setAccessibilityLabel(L("Diff", zh: "差异"))
    }

    func detach() {}

    /// Loads a diff; the same content for the same file is skipped (refreshes keep the scroll position).
    func show(id: String, diff: GitFileDiff, fileName: String, mode: String, zoom: Double) {
        let text = diff.lines.joined(separator: "\n")
        let kinds = diff.kindString
        let key = "\(id)|\(mode)|\(kinds.count)|\(text.hashValue)|\(kinds.hashValue)"
        guard key != loadedKey else { return }
        let keep = loadedID == id
        loadedKey = key
        loadedID = id
        let theme = KingWebView.currentTheme
        let msg = DiffLoadMessage(id: id, text: text, kinds: kinds, language: nil, fileName: fileName, mode: mode,
                                  theme: theme.theme, dark: theme.dark, zoom: zoom, keepScroll: keep)
        Task { await webView.send(msg) }
    }

    func setMode(_ mode: String) {
        if let k = loadedKey, let id = loadedID {   // keep the cache key in step so a refresh doesn't reload
            let parts = k.split(separator: "|", omittingEmptySubsequences: false)
            if parts.count == 5 { loadedKey = [id, mode, String(parts[2]), String(parts[3]), String(parts[4])].joined(separator: "|") }
        }
        Task { await webView.send(DiffSetModeMessage(mode: mode)) }
    }

    func setZoom(_ zoom: Double) { Task { await webView.send(ZoomSetMessage(zoom: zoom)) } }

    /// Moves to the previous / next change; false when already past the last (or before the first).
    func step(_ dir: Int) async -> Bool {
        let reply = await webView.send(DiffStepMessage(dir: dir))
        guard let r = BridgeJSON.decode(DiffStateReply.self, from: reply) else { return true }
        index = r.index; total = r.total
        return !(r.atEnd ?? false) && !(r.atStart ?? false)
    }

    func reset() { loadedKey = nil; loadedID = nil; index = 0; total = 0 }

    func bridge(received type: String, body: [String: Any]) async -> Any? {
        if type == "diff.state", let r = BridgeJSON.decode(DiffStateReply.self, from: body) {
            if r.index != index { index = r.index }
            if r.total != total { total = r.total }
        } else if type == "log", let m = BridgeJSON.decode(LogMessage.self, from: body) {
            KingLog.info("web.diff", "[\(m.level)] \(m.message)")
        }
        return nil
    }
}

struct DiffWebHost: NSViewRepresentable {
    func makeNSView(context: Context) -> WebSurfaceHostView {
        let v = WebSurfaceHostView()
        v.owner = GitDiffController.shared
        return v
    }
    func updateNSView(_ v: WebSurfaceHostView, context: Context) { v.claim() }
}

/// Diff view for one change: diff bar, banners and the page (or an image / binary comparison).
struct GitDiffPanel: View {
    let workspace: Workspace
    let model: ProjectModel
    let change: ProjectChange
    @AppStorage("king.git.diffMode") private var mode = "full"
    @State private var content: Content = .loading
    @State private var forcedChanges = false

    enum Content {
        case loading
        case text(GitFileDiff, note: String?)
        case images(old: NSImage?, new: NSImage?, oldSize: Int, newSize: Int)
        case binary(oldSize: Int, newSize: Int)
        case submodule
        case failed(String)
    }

    private var controller: GitDiffController { GitDiffController.shared }
    private var effectiveMode: String { forcedChanges ? "changes" : mode }

    var body: some View {
        VStack(spacing: 0) {
            bar
            banners
            Group {
                switch content {
                case .loading:
                    Color.clear.overlay { ProgressView().controlSize(.small) }
                case .text:
                    DiffWebHost()
                case .images(let o, let n, let os, let ns):
                    imageCompare(old: o, new: n, oldSize: os, newSize: ns)
                case .binary(let os, let ns):
                    MessageView(symbol: "doc.zipper", title: L("Binary file changed", zh: "二进制文件已变更"),
                                message: "\(sizeText(os)) → \(sizeText(ns))") {
                        if let url = model.url(for: change.rel), change.kind != .deleted {
                            Button(L("Open with Default App", zh: "用默认应用打开")) { FileService.openWithDefaultApp(url) }
                        }
                    }
                case .submodule:
                    MessageView(symbol: "shippingbox", title: L("Submodule changed", zh: "子模块有变化"),
                                message: L("The submodule commit or contents differ from HEAD. King does not expand changes inside submodules.", zh: "子模块的提交或内容与 HEAD 记录的不同。King 不展开子模块内部的变更。")) { EmptyView() }
                case .failed(let msg):
                    MessageView(symbol: "exclamationmark.triangle", title: L("Can’t Show Diff", zh: "无法显示差异"), message: msg) {
                        Button(L("Retry", zh: "重试")) { content = .loading; Task { await load() } }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.contentBackground)
        .task(id: "\(change.rel)|\(model.git.revision)") { await load() }
        .onChange(of: mode) { if !forcedChanges { controller.setMode(mode) } }
        .background { shortcuts }
    }

    // MARK: Loading

    private func load() async {
        let git = model.git
        let c = change
        do {
            switch try await git.diffInput(for: c) {
            case .submodule:
                content = .submodule
            case .binary(let old, let new):
                let oi = old.flatMap(NSImage.init(data:)), ni = new.flatMap(NSImage.init(data:))
                content = (oi != nil || ni != nil)
                    ? .images(old: oi, new: ni, oldSize: old?.count ?? 0, newSize: new?.count ?? 0)
                    : .binary(oldSize: old?.count ?? 0, newSize: new?.count ?? 0)
            case .text(let old, let new):
                let diff = try await git.diff(old: old, new: new)
                guard !Task.isCancelled, c.rel == change.rel else { return }
                let large = diff.lines.count > 20_000 || new.utf8.count > 2 * 1024 * 1024
                forcedChanges = large
                var note: String?
                if large { note = L("Large file; unchanged regions are collapsed", zh: "文件较大，已折叠未变更区域") }
                if !diff.hasChanges, c.kind == .modified || c.kind == .renamed {
                    note = old == new ? L("Contents unchanged; only attributes such as permissions changed", zh: "内容未变化，仅文件权限等属性有变化") : L("Only line endings or whitespace changed", zh: "仅换行符或空白有变化")
                }
                content = .text(diff, note: note)
                controller.show(id: c.rel, diff: diff, fileName: c.name, mode: large ? "changes" : mode,
                                zoom: workspace.active?.zoom ?? 1)
            }
        } catch {
            content = .failed(error.localizedDescription)
        }
    }

    // MARK: Bar

    private var bar: some View {
        HStack(spacing: 8) {
            HStack(spacing: 0) {
                if !change.dir.isEmpty { Text(change.dir + " / ").foregroundStyle(.secondary) }
                Text(change.name).fontWeight(.semibold)
            }
            .font(.ui(size: 12.5))
            .lineLimit(1)
            .truncationMode(.head)
            .layoutPriority(1)
            Text(GitStyle.title(change.kind))
                .font(.ui(size: 10.5, weight: .medium))
                .foregroundStyle(GitStyle.color(change.kind))
                .padding(.horizontal, 7)
                .frame(height: 18)
                .background(GitStyle.color(change.kind).opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
            if case .text(let d, _) = content {
                HStack(spacing: 6) {
                    if d.addedCount > 0 { Text("+\(d.addedCount)").foregroundStyle(GitStyle.added) }
                    if d.deletedCount > 0 { Text("−\(d.deletedCount)").foregroundStyle(GitStyle.deleted) }
                }
                .font(.system(size: 11, design: .monospaced))
                .fixedSize()
            }
            if let oid = model.git.branch?.shortOID {
                Text(L("Compare with HEAD · \(oid)", zh: "对比 HEAD · \(oid)")).font(.ui(size: 11)).foregroundStyle(.tertiary).lineLimit(1)
            }
            Spacer(minLength: 8)
            if case .text(let d, _) = content, d.hasChanges {
                if change.kind != .deleted, change.kind != .added, change.kind != .untracked {
                    modePicker
                }
                stepper
            }
            if change.kind != .deleted {
                ToolbarButton(symbol: "arrow.up.forward.square", title: L("Open File", zh: "打开文件"), help: L("Open in Files", zh: "在「文件」中打开"), kind: .soft) {
                    model.openChangeInFiles(change.rel)
                }
                .controlSize(.small)
            }
        }
        .padding(.leading, 20)
        .padding(.trailing, 12)
        .frame(height: 44)
        .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
    }

    private var modePicker: some View {
        Picker("", selection: $mode) {
            Text(L("Full File", zh: "完整文件")).tag("full")
            Text(L("Changes Only", zh: "仅看变更")).tag("changes")
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .disabled(forcedChanges)
        .hoverTip(forcedChanges ? L("Large file; showing changes only", zh: "文件较大，只显示变更") : L("Full File / Changes Only", zh: "完整文件 / 仅看变更"))
    }

    private var stepper: some View {
        HStack(spacing: 0) {
            ToolbarButton(symbol: "chevron.up", help: L("Previous Change ⌥↑", zh: "上一处变更 ⌥↑")) { step(-1) }
            Text(controller.total > 0 ? "\(controller.index)/\(controller.total)" : "–")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(.tertiary)
                .frame(minWidth: 38)
            ToolbarButton(symbol: "chevron.down", help: L("Next Change ⌥↓", zh: "下一处变更 ⌥↓")) { step(1) }
        }
    }

    private func step(_ dir: Int) {
        Task {
            if await controller.step(dir) { return }
            // Past the last / before the first change: the neighbouring changed file.
            model.selectAdjacentChange(dir, in: model.orderedChanges)
        }
    }

    private var shortcuts: some View {
        Group {
            Button(L("Next Change", zh: "下一处变更")) { step(1) }.keyboardShortcut(.downArrow, modifiers: .option)
            Button(L("Previous Change", zh: "上一处变更")) { step(-1) }.keyboardShortcut(.upArrow, modifiers: .option)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Banners

    @ViewBuilder
    private var banners: some View {
        if change.kind == .deleted {
            banner("trash", L("This file was deleted in the working tree. Contents below are from HEAD.", zh: "此文件已在工作区删除，以下为 HEAD 中的内容"), GitStyle.deleted)
        } else if change.kind == .renamed, let from = change.change.origPath {
            banner("arrow.right", L("Renamed from \(model.git.repo?.projectRel(from) ?? from)", zh: "由 \(model.git.repo?.projectRel(from) ?? from) 重命名"), GitStyle.renamed)
        } else if change.kind == .conflicted {
            banner("exclamationmark.triangle", L("This file has merge conflicts. Resolve them in the editor or Terminal.", zh: "此文件有合并冲突，请在编辑器或终端中解决"), GitStyle.deleted)
        }
        if case .text(_, let note?) = content {
            banner("info.circle", note, .secondary)
        }
    }

    private func banner(_ symbol: String, _ text: String, _ tint: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
            Text(text).lineLimit(1)
            Spacer()
        }
        .font(.ui(size: 12))
        .foregroundStyle(tint)
        .padding(.horizontal, 20)
        .frame(height: 32)
        .background(tint.opacity(0.08))
        .overlay(alignment: .bottom) { Rectangle().fill(Color.chromeLine).frame(height: 1) }
    }

    // MARK: Images

    private func imageCompare(old: NSImage?, new: NSImage?, oldSize: Int, newSize: Int) -> some View {
        HStack(spacing: 32) {
            figure(old, title: "HEAD", bytes: oldSize)
            Image(systemName: "arrow.right").foregroundStyle(.tertiary)
            figure(new, title: L("Working Tree", zh: "工作区"), bytes: newSize)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func figure(_ img: NSImage?, title: String, bytes: Int) -> some View {
        VStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(0.04))
                if let img {
                    Image(nsImage: img).resizable().scaledToFit().padding(10)
                } else {
                    Text(title == "HEAD" ? L("(New File)", zh: "（新文件）") : L("(Deleted)", zh: "（已删除）")).font(.ui(size: 12)).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: 420, maxHeight: 360)
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.primary.opacity(0.12)))
            Text(img.map { "\(title) · \(Int($0.size.width))×\(Int($0.size.height)) · \(sizeText(bytes))" } ?? title)
                .font(.ui(size: 11.5))
                .foregroundStyle(.tertiary)
        }
    }

    private func sizeText(_ bytes: Int) -> String { bytes == 0 ? L("None", zh: "无") : ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file) }
}
