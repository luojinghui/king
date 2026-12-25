import Foundation
import FileOneCore

/// New Markdown documents name themselves: after each save, a document still on its auto name
/// (「未命名文档」 or a name it gave itself) is renamed to its first `#` heading, or to its first
/// text when there is none (≤ 10 characters). A manual rename ends this for that file.
extension Workspace {
    private static let autoNameKey = "document.autoNamedPaths"
    private static let autoNameLimit = 300

    private static var autoNamedPaths: [String] {
        get { UserDefaults.standard.stringArray(forKey: autoNameKey) ?? [] }
        set { UserDefaults.standard.set(Array(newValue.suffix(autoNameLimit)), forKey: autoNameKey) }
    }

    /// Called for every newly created file: default-named Markdown documents start auto-naming.
    func noteCreatedForAutoName(_ url: URL) {
        let url = url.standardizedFileURL
        guard FileKind.forURL(url) == .markdown,
              FileNaming.isDefaultDocumentBase(url.deletingPathExtension().lastPathComponent,
                                               defaultBase: NewItemType.markdown.baseName) else { return }
        Self.setAutoNamed(url.path, true)
    }

    func isAutoNamed(_ url: URL) -> Bool {
        Self.autoNamedPaths.contains(url.standardizedFileURL.path)
    }

    /// The user renamed (or the file left): stop following its content.
    func stopAutoNaming(_ url: URL) { Self.setAutoNamed(url.standardizedFileURL.path, false) }

    /// A move keeps the file (or everything in the folder) auto-naming at its new path.
    func autoNamingDidMove(from old: URL, to new: URL) {
        let o = old.standardizedFileURL.path, n = new.standardizedFileURL.path
        let paths = Self.autoNamedPaths
        let moved = paths.map { $0 == o || $0.hasPrefix(o + "/") ? n + $0.dropFirst(o.count) : $0 }
        if moved != paths { Self.autoNamedPaths = moved }
    }

    private static func setAutoNamed(_ path: String, _ on: Bool) {
        var paths = autoNamedPaths.filter { $0 != path }
        if on { paths.append(path) }
        autoNamedPaths = paths
    }

    /// The file changed on disk (e.g. the AI wrote it) and the clean session reloaded: follow the new
    /// content too. Waits while an AI turn runs, so the agent's later writes still hit the same path.
    func autoNameAfterReload(_ s: DocumentSession) {
        guard !AIAssistant.shared.isBusy, !s.isDirty, let text = s.decoded?.text else { return }
        autoNameAfterSave(s, text: text)
    }

    /// An AI turn finished: name the open documents it may have written during the turn.
    func autoNameOpenDocuments() {
        for s in sessions where s.kind == .markdown && isAutoNamed(s.url) { autoNameAfterReload(s) }
        discardUntouchedDocuments()
    }

    /// After a successful save: renames an auto-named document to match its content.
    func autoNameAfterSave(_ s: DocumentSession, text: String) {
        let url = s.url.standardizedFileURL
        guard s.kind == .markdown, isAutoNamed(url),
              let base = FileNaming.suggestedBaseName(fromMarkdown: text) else { return }
        let current = url.deletingPathExtension().lastPathComponent
        let ext = url.pathExtension
        let dir = url.deletingLastPathComponent()
        // Already matching (also 「标题 2」 when 「标题」 was taken).
        if FileNaming.isDefaultDocumentBase(current, defaultBase: base) { return }
        let name = FileNaming.nextDefaultName(in: dir, base: base, ext: ext) { candidate in
            candidate.standardizedFileURL.path != url.path
                && FileManager.default.fileExists(atPath: candidate.path)
        }
        guard name != url.lastPathComponent, FileNaming.validate(name) == nil else { return }
        if let dest = performRename(url, to: name, automatic: true) {
            Self.setAutoNamed(url.path, false)
            Self.setAutoNamed(dest.path, true)
        }
    }
}
