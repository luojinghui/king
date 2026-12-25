import SwiftUI
import KingServices
import FileOneCore

/// Card context / ⋯ menu (spec 02 §4). Trash cards: 恢复 · 快速预览 ─ 永久删除.
struct CardMenu: View {
    let workspace: Workspace
    let url: URL
    let isPinned: Bool
    let trash: TrashEntry?

    var body: some View {
        let lib = workspace.libraryRoot
        if let trash {
            Button(L("Restore to Original Location", zh: "恢复到原位置")) { workspace.restoreFromTrash(trash) }
            Button(L("Quick Preview", zh: "快速预览")) { lib.quickLookURL = url }
            Divider()
            Button(L("Delete Permanently", zh: "永久删除"), role: .destructive) { workspace.purgeFromTrash(trash) }
        } else {
            let inLibrary = lib.contains(url)
            let isFolder = lib.isFolder(url)
            Button(L("Open", zh: "打开")) { workspace.open(url) }
            Button(L("Quick Preview", zh: "快速预览")) { lib.quickLookURL = url }
            if !isFolder {
                Button(L("Reference on Board…", zh: "引用到画板…")) {}.disabled(true)
            }
            if inLibrary {
                Divider()
                Button(isPinned ? L("Unpin", zh: "取消置顶") : L("Pin", zh: "置顶")) { workspace.togglePin(url) }
                Menu(L("Color", zh: "颜色")) {
                    ForEach(Accent.allCases, id: \.self) { a in
                        Button { workspace.setAccent(a, for: url) } label: {
                            Label { Text(a.title) } icon: { Image(nsImage: Self.swatch(a)) }
                        }
                    }
                    Divider()
                    Button(L("Auto", zh: "自动")) { workspace.setAccent(nil, for: url) }
                }
                Button(L("Rename", zh: "重命名")) {
                    workspace.selection = url
                    workspace.beginInlineRename(url)
                }
            }
            Divider()
            Button(L("Copy Path", zh: "复制路径")) { FileService.copyPath(url) }
            Button(L("Show in Finder", zh: "在 Finder 中显示")) { FileService.revealInFinder(url) }
            ExportPDFMenuItem(workspace: workspace, url: url)
            if workspace.location == .smart(.recent) {
                Divider()
                // Only forgets the record; the file stays where it is.
                Button(L("Remove from Recents", zh: "从最近中移除")) { workspace.library.removeRecent(url) }
            }
            if inLibrary {
                Divider()
                Button(L("Move to Trash", zh: "移到回收站"), role: .destructive) { workspace.trashLibraryItem(url) }
            }
        }
    }

    /// Menus can't draw SwiftUI shapes; use a tiny coloured circle image.
    static func swatch(_ accent: Accent) -> NSImage {
        let img = NSImage(size: NSSize(width: 12, height: 12), flipped: false) { rect in
            NSColor(accent.color).setFill()
            NSBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
            return true
        }
        return img
    }
}

/// Row of the seven accent swatches (inspector).
struct AccentSwatches: View {
    let selected: Accent?
    let automatic: Accent
    let pick: (Accent?) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ForEach(Accent.allCases, id: \.self) { a in
                let on = (selected ?? automatic) == a
                Button { pick(a) } label: {
                    Circle().fill(a.color)
                        .frame(width: 20, height: 20)
                        .overlay(Circle().strokeBorder(.black.opacity(0.1)))
                        .padding(2.5)
                        .overlay(Circle().strokeBorder(on ? a.color : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .hoverTip(a.title + (on && selected == nil ? L("(Auto)", zh: "（自动）") : ""))
                .accessibilityLabel(a.title)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
