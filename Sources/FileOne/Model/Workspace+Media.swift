import AVFoundation
import AppKit
import KingServices
import FileOneCore

/// Editing images and videos (spec 04 §7).
extension Workspace {
    enum MediaExport {
        case image(EditableImage, MediaEdits, ImageExportOptions)
        case video(url: URL, VideoInfo, MediaEdits, VideoExportOptions)

        var fileExtension: String {
            switch self {
            case .image(_, _, let o): return o.format.fileExtension
            case .video(_, _, _, let o): return o.format.rawValue
            }
        }
    }

    func beginMediaEditing(_ s: DocumentSession) {
        guard s.canEditMedia, s.mediaEditor == nil else { return }
        exitFocusMode()   // the editor brings its own tool row
        s.mediaEditor = MediaEditor()
    }

    func cancelMediaEditing(_ s: DocumentSession) {
        guard let editor = s.mediaEditor else { return }
        editor.commitText?()
        if editor.hasChanges, !confirmDiscardMedia(s) { return }
        endMediaEditing(s)
    }

    func confirmDiscardMedia(_ s: DocumentSession) -> Bool {
        Dialogs.confirm(L("Discard changes to \"\(s.displayName)\"?", zh: "放弃对“\(s.displayName)”的修改？"), info: L("Unsaved edits will be lost.", zh: "还没有保存的编辑将会丢失。"), ok: L("Discard", zh: "放弃"))
    }

    func endMediaEditing(_ s: DocumentSession) {
        s.mediaEditor?.close()
        s.mediaEditor = nil
    }

    /// Opens the save panel: size, format, compression, and where to save.
    func requestMediaSave(_ s: DocumentSession) {
        guard let editor = s.mediaEditor, editor.content != nil else { return }
        editor.finishPending()
        editor.pause()
        editor.showsExport = true
    }

    /// Asks before replacing the original, mentioning changes made to it elsewhere.
    func confirmOverwrite(_ s: DocumentSession) -> Bool {
        var info = L("The original file will be replaced with the edited content. This cannot be undone.", zh: "原文件会被编辑后的内容替换，无法撤销。")
        if let date = FileService.attributes(s.url)?.date, let known = s.diskModificationDate,
           abs(date.timeIntervalSince(known)) > 0.0005 {
            info = L("This file was modified by another app. Those changes will also be replaced.", zh: "这个文件已被其他应用修改，那些修改也会被替换。") + info
        }
        return Dialogs.confirm(L("Overwrite \"\(s.displayName)\"?", zh: "覆盖“\(s.displayName)”？"), info: info, ok: L("Overwrite", zh: "覆盖"))
    }

    /// Location for a new file, suggested next to the original.
    func askMediaDestination(_ s: DocumentSession, _ export: MediaExport) -> URL? {
        let folder = s.url.deletingLastPathComponent()
        let panel = NSSavePanel()
        panel.nameFieldStringValue = FileService.uniqueName(s.url.deletingPathExtension().lastPathComponent,
                                                            ext: export.fileExtension, in: folder)
        panel.directoryURL = folder
        switch export {
        case .image(_, _, let o): panel.allowedContentTypes = [o.format.type]
        case .video(_, _, _, let o): panel.allowedContentTypes = [o.format.type]
        }
        return panel.runModal() == .OK ? panel.url?.standardizedFileURL : nil
    }

    /// Writes to a temporary file first; the destination changes only when the export succeeded.
    func exportMedia(_ export: MediaExport, to destination: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        let temporary = try MediaFile.temporaryURL(for: destination, ext: export.fileExtension)
        defer { try? FileManager.default.removeItem(at: temporary.deletingLastPathComponent()) }
        let work = Task.detached(priority: .userInitiated) {
            switch export {
            case .image(let image, let edits, let options):
                try image.encode(edits, options: options).write(to: temporary)
            case .video(let url, let info, let edits, let options):
                try await VideoEditing.export(AVURLAsset(url: url), info: info, edits: edits, options: options,
                                              to: temporary, progress: progress)
            }
            try Task.checkCancellation()
            try MediaFile.install(temporary, at: destination)
        }
        try await withTaskCancellationHandler { try await work.value } onCancel: { work.cancel() }
    }

    /// Leaves the editor and refreshes everything showing the written file.
    func mediaDidSave(_ s: DocumentSession, to destination: URL) {
        endMediaEditing(s)
        mediaDidWrite(destination)
        if destination.path == s.url.path {
            s.load()
            library.noteOpened(s.url)
            libraryRoot.showToast(L("Saved \"\(s.displayName)\"", zh: "已保存“\(s.displayName)”"))
        } else {
            offerToOpen(destination)
        }
    }

    func offerToOpen(_ url: URL) {
        libraryRoot.showToast(L("Saved as \"\(url.lastPathComponent)\"", zh: "已另存为“\(url.lastPathComponent)”"), action: L("Open", zh: "打开")) { [weak self] in self?.open(url) }
    }

    func mediaDidWrite(_ url: URL) {
        CardImageCache.shared.forget(url)
        libraryRoot.refresh()
        if case .project(let id, _) = location { ProjectModels.shared.model(id, workspace: self).refresh() }
        BoardController.filesDidChange([url])
    }
}
