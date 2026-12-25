import SwiftUI
import Quartz
import KingServices
import FileOneCore

/// Space-bar preview (spec 02 §4): min(760, 80%) × 76%, title bar with type icon, name, pin,
/// 打开 and close. Documents use Quick Look, folders show their child cards, boards their thumbnail.
struct QuickLookOverlay: View {
    let workspace: Workspace
    let url: URL
    let order: [URL]

    var body: some View {
        let lib = workspace.libraryRoot
        let item = lib.item(at: url)
        let inTrash = workspace.isTrashURL(url)
        GeometryReader { geo in
            ZStack {
                Color.black.opacity(0.28)
                    .contentShape(Rectangle())
                    .onTapGesture { lib.quickLookURL = nil }
                VStack(spacing: 0) {
                    titleBar(item: item, inTrash: inTrash)
                    Rectangle().fill(LibraryStyle.line).frame(height: 1)
                    content(item: item)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .frame(width: min(760, geo.size.width * 0.8), height: geo.size.height * 0.76)
                .background(LibraryStyle.card, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(LibraryStyle.line))
                .shadow(color: .black.opacity(0.25), radius: 30, y: 18)
            }
        }
        .transition(.opacity)
        .accessibilityAddTraits(.isModal)
    }

    private func titleBar(item: KingItem?, inTrash: Bool) -> some View {
        let lib = workspace.libraryRoot
        let type = item?.type ?? ItemType.forURL(url, isDirectory: lib.isFolder(url))
        return HStack(spacing: 8) {
            Image(systemName: type.symbolName)
                .font(.ui(size: 12))
                .foregroundStyle((item?.accent ?? .slate).color)
            Text(url.lastPathComponent).font(.ui(size: 13, weight: .semibold)).lineLimit(1)
            Spacer()
            if let item, !inTrash, lib.contains(url) {
                ToolbarButton(symbol: item.isPinned ? "pin.fill" : "pin", help: item.isPinned ? L("Unpin", zh: "取消置顶") : L("Pin", zh: "置顶")) {
                    workspace.togglePin(url)
                }
            }
            if inTrash, let entry = workspace.trashEntry(for: url) {
                ToolbarButton(symbol: "arrow.uturn.backward", title: L("Restore", zh: "恢复"), help: L("Restore to Original Location", zh: "恢复到原位置"), kind: .primary) {
                    lib.quickLookURL = nil
                    workspace.restoreFromTrash(entry)
                }
            } else {
                ToolbarButton(symbol: "arrow.up.right", title: L("Open", zh: "打开"), help: L("Open ↩", zh: "打开 ↩"), kind: .primary) {
                    lib.quickLookURL = nil
                    workspace.open(url)
                }
            }
            ToolbarButton(symbol: "xmark", help: L("Close spacebar", zh: "关闭 空格")) { lib.quickLookURL = nil }
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .frame(height: 46)
    }

    @ViewBuilder
    private func content(item: KingItem?) -> some View {
        let lib = workspace.libraryRoot
        if lib.isFolder(url) {
            let children = lib.items(in: url)
            ScrollView {
                if children.isEmpty {
                    GalleryEmptyText(text: L("This folder is empty", zh: "这个文件夹是空的"))
                } else {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 16)], spacing: 16) {
                        ForEach(children) { child in
                            LibraryCard(workspace: workspace, item: child, height: 200, context: .preview)
                                .onTapGesture(count: 2) { lib.quickLookURL = nil; workspace.open(child.url) }
                        }
                    }
                    .padding(20)
                }
            }
        } else if let item, item.type.isBoard {
            LibraryCard(workspace: workspace, item: item, height: 420, context: .preview)
                .padding(24)
        } else {
            QLPreview(url: url)
        }
    }
}

struct QLPreview: NSViewRepresentable {
    let url: URL

    func makeNSView(context: Context) -> QLPreviewView {
        let v = QLPreviewView(frame: .zero, style: .normal)!
        v.autostarts = true
        v.shouldCloseWithWindow = false
        v.previewItem = url as NSURL
        return v
    }

    func updateNSView(_ v: QLPreviewView, context: Context) {
        if (v.previewItem as? NSURL) as URL? != url { v.previewItem = url as NSURL }
    }

    static func dismantleNSView(_ v: QLPreviewView, coordinator: ()) { v.close() }
}

/// Bottom toast for undo / import results.
struct LibraryToastOverlay: View {
    let library: KingLibrary

    var body: some View {
        ZStack(alignment: .bottom) {
            if let toast = library.toast {
                HStack(spacing: 14) {
                    Text(toast.message).lineLimit(2)
                    if let p = toast.progress {
                        ProgressView(value: p).progressViewStyle(.linear).frame(width: 120).tint(.white)
                    }
                    if let title = toast.actionTitle, let action = toast.action {
                        Button(title) {
                            library.toast = nil
                            action()
                        }
                        .buttonStyle(.plain)
                        .fontWeight(.semibold)
                        .foregroundStyle(LibraryStyle.hex(0x8fb0ff))
                    }
                }
                .font(.ui(size: 12.5))
                .foregroundStyle(.white)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(LibraryStyle.hex(0x2a2a2c), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 14, y: 8)
                .padding(.bottom, 44)
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .id(toast.id)
            }
        }
        .animation(.easeOut(duration: 0.2), value: library.toast?.id)
    }
}
