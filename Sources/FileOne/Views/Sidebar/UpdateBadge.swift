import SwiftUI
import FileOneCore

/// Sidebar footer badge for self-updates (shown by `SidebarFooter` while `phase != .idle`): a progress
/// ring while downloading and a highlighted arrow once the update is ready. Clicking opens
/// `UpdatePopover`; it also opens by itself when a download finishes (`AppUpdater.wantsPrompt`).
struct UpdateBadge: View {
    @Bindable var updater = AppUpdater.shared
    @State private var showPopover = false
    @State private var hovering = false

    var body: some View {
        Button { showPopover.toggle() } label: { label }
            .buttonStyle(.plain)
            .onHover { hovering = $0 }
            .hoverTip(help)
            .accessibilityLabel(help)
            .popover(isPresented: $showPopover, arrowEdge: .top) {
                UpdatePopover(updater: updater) { showPopover = false }
            }
            .onAppear(perform: consumePrompt)
            .onChange(of: updater.wantsPrompt) { consumePrompt() }
    }

    private func consumePrompt() {
        guard updater.wantsPrompt else { return }
        updater.wantsPrompt = false
        // Give a just-inserted badge a moment to land before anchoring the popover on it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { showPopover = true }
    }

    private var label: some View {
        icon
            .frame(width: 18, height: 18)
            .frame(width: 28, height: 28)
            .background(hovering || showPopover ? Color.hoverFill : .clear,
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
    }

    @ViewBuilder private var icon: some View {
        switch updater.phase {
        case .idle, .checking, .installing:
            ProgressView().controlSize(.small).scaleEffect(0.75)
        case .downloading:
            ProgressRing(progress: updater.downloadProgress, symbol: "arrow.down")
        case .extracting(let p):
            ProgressRing(progress: p, symbol: "arrow.down")
        case .ready, .pendingOnQuit:
            Image(systemName: "arrow.down.circle.fill")
                .font(.ui(size: 15, weight: .regular))
                .foregroundStyle(Color.accentColor)
                .overlay(alignment: .topTrailing) {
                    if updater.phase == .ready {
                        Circle().fill(Color.red).frame(width: 6, height: 6).offset(x: 2, y: -1)
                    }
                }
        case .failed:
            Image(systemName: "exclamationmark.arrow.triangle.2.circlepath")
                .font(.ui(size: 13.5, weight: .regular))
                .foregroundStyle(Color.orange)
        }
    }

    private var help: String {
        let v = updater.version.map { "King \($0)" } ?? L("New Version", zh: "新版本")
        switch updater.phase {
        case .idle: return ""
        case .checking: return L("Checking for Updates…", zh: "正在检查更新…")
        case .downloading:
            if let p = updater.downloadProgress { return L("Downloading \(v) (\(Int(p * 100))%)", zh: "正在下载 \(v)（\(Int(p * 100))%）") }
            return L("Downloading \(v)…", zh: "正在下载 \(v)…")
        case .extracting: return L("Preparing \(v)…", zh: "正在准备 \(v)…")
        case .ready: return L("\(v) is ready. Click to install.", zh: "\(v) 已就绪，点击安装")
        case .pendingOnQuit: return L("\(v) will install when you quit", zh: "\(v) 将在退出时安装")
        case .installing: return L("Installing \(v)…", zh: "正在安装 \(v)…")
        case .failed(let message): return L("Update failed: \(message)", zh: "更新失败：\(message)")
        }
    }
}

/// Circular progress around a small glyph; indeterminate (spinning arc) when `progress` is nil.
private struct ProgressRing: View {
    let progress: Double?
    let symbol: String
    @State private var spin = false

    var body: some View {
        ZStack {
            Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1.8)
            Circle()
                .trim(from: 0, to: progress.map { max(0.04, $0) } ?? 0.25)
                .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.8, lineCap: .round))
                .rotationEffect(.degrees(-90 + (progress == nil && spin ? 360 : 0)))
                .animation(progress == nil
                           ? .linear(duration: 1).repeatForever(autoreverses: false)
                           : .easeOut(duration: 0.2), value: progress == nil ? spin : false)
                .animation(.easeOut(duration: 0.2), value: progress)
            Image(systemName: symbol)
                .font(.ui(size: 8, weight: .bold))
                .foregroundStyle(Color.accentColor)
        }
        .frame(width: 15, height: 15)
        .onAppear { spin = true }
    }
}

private struct UpdatePopover: View {
    let updater: AppUpdater
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.ui(size: 13, weight: .semibold))
                Text(subtitle).font(.ui(size: 11.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .downloading = updater.phase { progressBar(updater.downloadProgress) }
            if case .extracting(let p) = updater.phase { progressBar(p) }
            if let notes = updater.releaseNotes, !notes.isEmpty {
                ScrollView {
                    Text(Self.render(notes))
                        .font(.ui(size: 12))
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
                .frame(maxHeight: 180)
                .fixedSize(horizontal: false, vertical: true)
            }
            buttons
        }
        .padding(14)
        .frame(width: 300)
    }

    private var versionName: String { "King \(updater.version ?? "")" }

    private var title: String {
        switch updater.phase {
        case .ready, .pendingOnQuit: return L("\(versionName) is ready", zh: "\(versionName) 已准备好")
        case .failed: return L("Update Failed", zh: "更新失败")
        case .installing: return L("Installing \(versionName)", zh: "正在安装 \(versionName)")
        case .checking: return L("Checking for Updates", zh: "正在检查更新")
        default: return L("Downloading \(versionName)", zh: "正在下载 \(versionName)")
        }
    }

    private var subtitle: String {
        switch updater.phase {
        case .ready: return L("Restart King to finish the upgrade.", zh: "重启 King 即可完成升级。")
        case .pendingOnQuit: return L("It will install automatically when you quit King, or you can restart now.", zh: "将在退出 King 时自动安装，也可以现在重启安装。")
        case .installing: return L("King will restart automatically. If you have unsaved documents, handle the save prompts first.", zh: "King 将自动重启。若有未保存的文档，请先处理保存提示。")
        case .failed(let message): return message
        case .extracting: return L("Verifying and extracting the update…", zh: "正在校验并解压更新包…")
        case .checking: return L("Connecting to the update server…", zh: "正在连接更新服务器…")
        case .downloading:
            let mb = { (b: UInt64) in String(format: "%.1f MB", Double(b) / 1_048_576) }
            if updater.expectedBytes > 0 { return "\(mb(updater.receivedBytes)) / \(mb(updater.expectedBytes))" }
            return L("Downloaded \(mb(updater.receivedBytes))", zh: "已下载 \(mb(updater.receivedBytes))")
        case .idle: return ""
        }
    }

    private func progressBar(_ value: Double?) -> some View {
        Group {
            if let value { ProgressView(value: value) } else { ProgressView() }
        }
        .progressViewStyle(.linear)
        .controlSize(.small)
    }

    @ViewBuilder private var buttons: some View {
        HStack {
            Spacer()
            switch updater.phase {
            case .ready:
                Button(L("Install on Quit", zh: "退出时安装")) { updater.installOnQuit(); close() }
                Button(L("Restart and Install", zh: "重启并安装")) { updater.installNow() }.keyboardShortcut(.defaultAction)
            case .pendingOnQuit:
                Button(L("Restart and Install Now", zh: "立即重启安装")) { updater.installNow() }.keyboardShortcut(.defaultAction)
            case .installing:
                Button(L("Try Restart Again", zh: "重新尝试重启")) { updater.installNow() }
            case .downloading, .extracting:
                Button(L("Cancel Download", zh: "取消下载")) { updater.cancel(); close() }
            case .failed:
                Button(L("Close", zh: "关闭")) { updater.cancel(); close() }
                Button(L("Retry", zh: "重试")) { updater.checkForUpdates(); close() }.keyboardShortcut(.defaultAction)
            case .checking, .idle:
                EmptyView()
            }
        }
        .controlSize(.regular)
    }

    /// CHANGELOG-style Markdown → inline-styled text: headings become bold lines, "- " becomes "• ".
    static func render(_ markdown: String) -> AttributedString {
        var out = AttributedString()
        let lines = markdown.split(separator: "\n", omittingEmptySubsequences: true)
        for (i, raw) in lines.enumerated() {
            var line = String(raw).trimmingCharacters(in: .whitespaces)
            var heading = false
            if line.hasPrefix("#") {
                line = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                heading = true
            } else if line.hasPrefix("- ") || line.hasPrefix("* ") {
                line = "• " + line.dropFirst(2)
            }
            var piece = (try? AttributedString(markdown: line, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)))
                ?? AttributedString(line)
            if heading { piece.font = .ui(size: 12, weight: .semibold) }
            if i > 0 { out += AttributedString(heading ? "\n\n" : "\n") }
            out += piece
        }
        return out
    }
}
