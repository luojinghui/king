import AppKit
import FileOneCore
import KingServices
import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// 「导出为 PDF」: renders Markdown in an offscreen md-editor page (light theme, `body.king-print` layout)
/// and prints it to A4 pages, so the PDF matches the reading view and keeps selectable text.
@MainActor
enum MarkdownPDFExporter {
    enum ExportError: LocalizedError {
        case unreadable, renderFailed, printFailed

        var errorDescription: String? {
            switch self {
            case .unreadable: return L("Couldn’t read file contents.", zh: "无法读取文件内容。")
            case .renderFailed: return L("Document rendering failed.", zh: "文档渲染失败。")
            case .printFailed: return L("PDF generation failed.", zh: "生成 PDF 失败。")
            }
        }
    }

    private static let paper = NSSize(width: 595.28, height: 841.89)
    private static let margin: CGFloat = 54
    /// 15.5 px body text becomes about 11.6 pt on paper.
    private static let zoom = 0.75
    private static let maxViewHeight: CGFloat = 200_000

    static func canExport(_ url: URL) -> Bool {
        FileKind.forURL(url) == .markdown && !FileService.isDirectory(url)
    }

    /// `source` is the Markdown file `text` came from: relative images resolve against its folder.
    static func pdf(text: String, source: URL) async throws -> Data {
        let width = paper.width - margin * 2
        let webView = WebSurfacePool.shared.take(.markdown)
        let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: width, height: 900),
                              styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = webView
        defer {
            window.contentView = nil
            window.close()
        }

        await webView.waitUntilReady()
        // WebKit pauses requestAnimationFrame in windows that are not visible; the editor waits for it.
        _ = try? await webView.callAsyncJavaScript("""
            window.requestAnimationFrame = (cb) => setTimeout(() => cb(performance.now()), 16);
            window.cancelAnimationFrame = (id) => clearTimeout(id);
            document.body.classList.add('king-print');
            const b = document.querySelector('base') || document.head.appendChild(document.createElement('base'));
            b.href = base;
            """, arguments: ["base": AssetRegistry.shared.fileURL(for: source) + "/"], in: nil, contentWorld: .page)
        let loaded = await webView.send(DocLoadMessage(
            id: UUID().uuidString, kind: "markdown", text: text, readOnly: true, fileName: source.lastPathComponent,
            theme: "paper", dark: false, zoom: zoom, rev: "0", editing: false))
        guard loaded as? Bool == true else { throw ExportError.renderFailed }

        // Images decide the height; unreachable remote ones must not block the export.
        _ = try? await webView.callAsyncJavaScript("""
            const pending = [...document.images].filter((i) => !i.complete)
              .map((i) => new Promise((r) => { i.onload = i.onerror = r; }));
            await Promise.race([Promise.all(pending), new Promise((r) => setTimeout(r, 8000))]);
            """, arguments: [:], in: nil, contentWorld: .page)
        // Code blocks only render and highlight what is in view: make the whole document visible.
        // Exactly its height: a taller view would print as a blank last page.
        let height = try? await webView.callAsyncJavaScript(
            "return document.querySelector('.king-page').scrollHeight", arguments: [:], in: nil, contentWorld: .page)
        if let height = (height as? NSNumber)?.doubleValue {
            window.setContentSize(NSSize(width: width, height: min(max(height, 1), maxViewHeight)))
            try? await Task.sleep(for: .milliseconds(500))
        }
        return try await printToData(webView, in: window)
    }

    private static func printToData(_ webView: KingWebView, in window: NSWindow) async throws -> Data {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("king-export-\(UUID().uuidString).pdf")
        defer { try? FileManager.default.removeItem(at: file) }
        let info = NSPrintInfo(dictionary: [:])
        info.paperSize = paper
        info.leftMargin = margin
        info.rightMargin = margin
        info.topMargin = margin
        info.bottomMargin = margin
        info.horizontalPagination = .fit
        info.verticalPagination = .automatic
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.jobDisposition = .save
        info.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = file
        webView.configuration.preferences.shouldPrintBackgrounds = true

        let op = webView.printOperation(with: info)
        op.showsPrintPanel = false
        op.showsProgressPanel = false
        op.view?.frame = NSRect(origin: .zero, size: paper)
        // WKWebView prints asynchronously: `run()` would produce blank pages.
        let waiter = PrintWaiter()
        let ok = await withCheckedContinuation { c in
            waiter.continuation = c
            op.runModal(for: window, delegate: waiter,
                        didRun: #selector(PrintWaiter.didRun(_:success:contextInfo:)), contextInfo: nil)
        }
        guard ok, let data = try? Data(contentsOf: file), !data.isEmpty else { throw ExportError.printFailed }
        return data
    }
}

@MainActor
private final class PrintWaiter: NSObject {
    var continuation: CheckedContinuation<Bool, Never>?

    @objc func didRun(_ op: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
        continuation?.resume(returning: success)
        continuation = nil
    }
}

extension Workspace {
    /// Asks where to save, then exports `url` in the background. Unsaved edits of an open document are included.
    func exportPDF(_ url: URL) {
        guard MarkdownPDFExporter.canExport(url) else { return }
        let panel = NSSavePanel()
        panel.title = L("Export as PDF", zh: "导出为 PDF")
        panel.prompt = L("Export", zh: "导出")
        panel.nameFieldStringValue = url.deletingPathExtension().lastPathComponent + ".pdf"
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let lib = libraryRoot
        lib.showToast(L("Exporting “\(dest.lastPathComponent)”…", zh: "正在导出「\(dest.lastPathComponent)」…"), duration: 120)
        Task { @MainActor in
            do {
                let text = try await currentText(of: url)
                let data = try await MarkdownPDFExporter.pdf(text: text, source: url)
                try data.write(to: dest, options: .atomic)
                lib.showToast(L("Exported “\(dest.lastPathComponent)”", zh: "已导出「\(dest.lastPathComponent)」"), action: L("Show in Finder", zh: "在 Finder 中显示")) {
                    FileService.revealInFinder(dest)
                }
            } catch {
                KingLog.error("export", "pdf export failed: \(error.localizedDescription)")
                lib.toast = nil
                errorMessage = L("Couldn’t export “\(url.lastPathComponent)”: \(error.localizedDescription)", zh: "无法导出“\(url.lastPathComponent)”：\(error.localizedDescription)")
            }
        }
    }

    /// What the editor shows when the document is being edited, else the open draft or the file on disk.
    private func currentText(of url: URL) async throws -> String {
        if let s = session(for: url), s.isEditing {
            if let editor = MarkdownEditorStore.shared.existing(s.id) {
                let live = await withCheckedContinuation { c in
                    editor.currentMarkdown { text, _ in c.resume(returning: text) }
                }
                if let live { return live }
            }
            if let draft = s.draft { return draft }
        }
        guard let text = try FileService.load(url).decoded?.text else { throw MarkdownPDFExporter.ExportError.unreadable }
        return text
    }
}

/// 「导出为 PDF…」 for every file menu; empty for anything but Markdown files.
struct ExportPDFMenuItem: View {
    let workspace: Workspace
    let url: URL
    var showsIcon = false

    var body: some View {
        if MarkdownPDFExporter.canExport(url) {
            Button { workspace.exportPDF(url) } label: {
                if showsIcon { Label(L("Export as PDF…", zh: "导出为 PDF…"), systemImage: "arrow.down.doc") } else { Text(L("Export as PDF…", zh: "导出为 PDF…")) }
            }
        }
    }
}
