import SwiftUI
import AppKit
import FileOneCore

/// Builds directory menus lazily: sub-folders become submenus filled when opened.
final class DirectoryMenu: NSMenu {
    var directory: URL?
}

@MainActor
final class DirectoryMenuBuilder: NSObject, NSMenuDelegate {
    static let shared = DirectoryMenuBuilder()

    func menu(for directory: URL) -> NSMenu {
        let menu = DirectoryMenu(title: directory.lastPathComponent)
        menu.directory = directory
        menu.delegate = self
        menu.autoenablesItems = false
        menu.addItem(withTitle: "Loading…", action: nil, keyEquivalent: "").isEnabled = false
        return menu
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        guard let dir = (menu as? DirectoryMenu)?.directory else { return }
        menu.removeAllItems()
        let entries = FileService.list(dir)
        if entries.isEmpty {
            menu.addItem(withTitle: "Empty Folder", action: nil, keyEquivalent: "").isEnabled = false
        }
        for entry in entries {
            let item = NSMenuItem(title: entry.name, action: entry.isDirectory ? nil : #selector(openFile(_:)), keyEquivalent: "")
            item.target = self
            item.representedObject = entry.url
            let symbol = entry.isDirectory ? "folder" : FileKind.forURL(entry.url).symbolName
            item.image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil)
            if entry.isDirectory { item.submenu = self.menu(for: entry.url) }
            menu.addItem(item)
        }
        menu.addItem(.separator())
        let browse = NSMenuItem(title: "Browse in Files", action: #selector(browse(_:)), keyEquivalent: "")
        browse.target = self
        browse.representedObject = dir
        menu.addItem(browse)
        let finder = NSMenuItem(title: "Open in Finder", action: #selector(finder(_:)), keyEquivalent: "")
        finder.target = self
        finder.representedObject = dir
        menu.addItem(finder)
    }

    @objc func openFile(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        Workspace.shared.open(url)
    }

    @objc func browse(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        Workspace.shared.fileTree.setRoot(url)
        Workspace.shared.filesVisible = true
    }

    @objc func finder(_ sender: NSMenuItem) {
        guard let url = sender.representedObject as? URL else { return }
        NSWorkspace.shared.open(url)
    }

    func popUp(_ menu: NSMenu) {
        guard let event = NSApp.currentEvent, let view = event.window?.contentView else {
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            return
        }
        let p = view.convert(event.locationInWindow, from: nil)
        menu.popUp(positioning: nil, at: NSPoint(x: p.x - 12, y: p.y - 14), in: view)
    }

    func popUpDirectory(_ url: URL) {
        popUp(menu(for: url))
    }

    /// Menu for collapsed middle path segments.
    func popUpAncestors(_ urls: [URL]) {
        let menu = NSMenu()
        for url in urls {
            let item = NSMenuItem(title: url.lastPathComponent, action: nil, keyEquivalent: "")
            item.image = NSImage(systemSymbolName: "folder", accessibilityDescription: nil)
            item.submenu = self.menu(for: url)
            menu.addItem(item)
        }
        popUp(menu)
    }
}

/// Breadcrumb capsule plus copy-path and Finder buttons.
struct PathBarView: View {
    let session: DocumentSession

    private struct Segment: Identifiable {
        enum Kind { case directory(URL), collapsed([URL]), file }
        let id: Int
        let title: String
        let kind: Kind
    }

    private func segments(maxDirectories: Int) -> [Segment] {
        let url = session.url
        var dirs: [URL] = []
        var d = url.deletingLastPathComponent()
        while d.path != "/" && !d.path.isEmpty {
            dirs.insert(d, at: 0)
            d = d.deletingLastPathComponent()
        }
        var result: [Segment] = []
        var id = 0
        if dirs.count > maxDirectories, maxDirectories >= 2 {
            result.append(Segment(id: id, title: dirs[0].lastPathComponent, kind: .directory(dirs[0]))); id += 1
            let keep = maxDirectories - 1
            let hidden = Array(dirs[1..<(dirs.count - keep)])
            result.append(Segment(id: id, title: "…", kind: .collapsed(hidden))); id += 1
            for dir in dirs.suffix(keep) {
                result.append(Segment(id: id, title: dir.lastPathComponent, kind: .directory(dir))); id += 1
            }
        } else if dirs.count > maxDirectories {
            result.append(Segment(id: id, title: "…", kind: .collapsed(Array(dirs.dropLast()))))
            id += 1
            if let last = dirs.last { result.append(Segment(id: id, title: last.lastPathComponent, kind: .directory(last))); id += 1 }
        } else {
            for dir in dirs { result.append(Segment(id: id, title: dir.lastPathComponent, kind: .directory(dir))); id += 1 }
        }
        result.append(Segment(id: id, title: url.lastPathComponent, kind: .file))
        return result
    }

    var body: some View {
        HStack(spacing: 6) {
            ViewThatFits(in: .horizontal) {
                capsule(maxDirectories: 5)
                capsule(maxDirectories: 3)
                capsule(maxDirectories: 2)
                capsule(maxDirectories: 1)
                capsule(maxDirectories: 0)
            }
            .layoutPriority(1)
            IconButton(symbol: "square.on.square", label: "Copy Path", size: 28) {
                FileService.copyPath(session.url)
            }
            IconButton(symbol: "folder", label: "Show in Finder", size: 28) {
                FileService.revealInFinder(session.url)
            }
        }
    }

    private func capsule(maxDirectories: Int) -> some View {
        HStack(spacing: 0) {
            ForEach(segments(maxDirectories: maxDirectories)) { seg in
                if seg.id > 0 {
                    Text("/").foregroundStyle(.tertiary).padding(.horizontal, 6).accessibilityHidden(true)
                }
                switch seg.kind {
                case .directory(let url):
                    SegmentButton(title: seg.title, help: url.path) { DirectoryMenuBuilder.shared.popUpDirectory(url) }
                case .collapsed(let urls):
                    SegmentButton(title: "…", help: urls.map(\.lastPathComponent).joined(separator: " / ")) {
                        DirectoryMenuBuilder.shared.popUpAncestors(urls)
                    }
                case .file:
                    Text(seg.title)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .hoverTip(session.url.path)
                        .accessibilityLabel("Current file \(seg.title)")
                }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12)
        .frame(height: 26)
        .background(Color.primary.opacity(0.035), in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
        .fixedSize(horizontal: maxDirectories > 0, vertical: false)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Path")
    }
}

private struct SegmentButton: View {
    let title: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .lineLimit(1)
                .foregroundStyle(hovering ? .primary : .secondary)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(help)
        .accessibilityLabel("Folder \(title)")
        .accessibilityHint("Shows files and folders in \(title)")
    }
}
