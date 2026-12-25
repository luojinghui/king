import SwiftUI
import KingServices
import FileOneCore

/// Where a card is shown; trash cards have their own actions and look.
enum CardContext: Equatable {
    case gallery
    case trash(TrashEntry)
    /// Inspector / Quick Look previews: no actions, no hover.
    case preview
}

/// One gallery card (spec 02 §3): thumbnail by type, name + badge + relative time, pin mark,
/// hover actions, selection ring, fresh glow, inline rename.
struct LibraryCard: View {
    let workspace: Workspace
    let item: KingItem
    var wide = false
    /// Fixed height for previews; gallery cards follow the 「卡片尺寸」 setting.
    var height: CGFloat?
    var context: CardContext = .gallery
    /// Second line override (smart views: 「来自 …」).
    var subtitle: String?
    @State private var hovering = false
    @State private var summary: CardSummary?
    @State private var dropTargeted = false
    @State private var glow = false

    private var lib: KingLibrary { workspace.libraryRoot }
    private var accent: Color { item.accent.color }
    private var interactive: Bool { context != .preview }

    var body: some View {
        let selected = interactive && workspace.selection?.standardizedFileURL.path == item.url.standardizedFileURL.path
        let minimal = context != .preview && AppSettings.shared.cardStyle == .minimal
        // Folders draw their own 3D shape; 「简洁」 folders use the plain card chrome instead.
        let isFolder = item.isFolder && !minimal
        let lift = interactive && hovering
        let targeted = dropTargeted || lib.dropTargetPath == item.url.standardizedFileURL.path
        VStack(spacing: 0) {
            if minimal {
                minimalIcon(targeted: targeted)
            } else {
                CardThumbnail(item: item, summary: summary, wide: wide, hovering: lift, selected: selected,
                              dropTargeted: targeted)
                    .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
            }
            meta(folderInset: isFolder)
        }
        .frame(height: height ?? LibraryStyle.cardHeight)
        .background {
            if !isFolder { LibraryStyle.card }
        }
        .clipShape(RoundedRectangle(cornerRadius: isFolder ? 0 : LibraryStyle.radius, style: .continuous))
        .overlay {
            if !isFolder {
                RoundedRectangle(cornerRadius: LibraryStyle.radius, style: .continuous)
                    .strokeBorder(selected ? LibraryStyle.selectionRing : LibraryStyle.line, lineWidth: selected ? 2 : 1)
            }
        }
        .background {
            if !isFolder {
                RoundedRectangle(cornerRadius: LibraryStyle.radius, style: .continuous)
                    .fill(LibraryStyle.card)
                    .shadow(color: .black.opacity(lift ? 0.13 : 0.06), radius: lift ? 17 : 7, y: lift ? 16 : 4)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: LibraryStyle.radius, style: .continuous)
                .stroke(LibraryStyle.selectionRing, lineWidth: 4)
                .padding(-2)
                .opacity(glow ? 1 : 0)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .topLeading) {
            if item.isPinned, !isFolder, context == .gallery || context == .preview { pinMark }
        }
        .overlay(alignment: .topTrailing) {
            if interactive {
                actions.opacity(hovering || selected ? 1 : 0).offset(y: hovering || selected ? 0 : -3)
            }
        }
        .opacity(isTrash ? 0.82 : 1)
        .offset(y: lift ? -3 : 0)
        .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.2), value: lift)
        .animation(.easeOut(duration: 0.15), value: selected)
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .task(id: "\(item.id)-\(item.modified.timeIntervalSince1970)-\(item.childCount ?? -1)") { await loadSummary() }
        .onAppear { if lib.isFresh(item.url) { playFresh() } }
        .onChange(of: lib.isFresh(item.url)) { _, now in if now { playFresh() } }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(displayName)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var isTrash: Bool { if case .trash = context { return true }; return false }

    private func playFresh() {
        glow = true
        withAnimation(.easeOut(duration: 1.1).delay(0.7)) { glow = false }
    }

    private func loadSummary() async {
        let key = "\(item.id)-\(item.modified.timeIntervalSince1970)-\(item.childCount ?? -1)"
        if let hit = lib.summaries[key] { summary = hit; return }
        let s = await lib.thumbnails.summary(for: item.url, id: item.id.uuidString, type: item.type)
        guard !Task.isCancelled, let s else { return }
        lib.summaries[key] = s
        summary = s
    }

    var displayName: String {
        if item.type == .md, let t = summary?.title, !t.isEmpty { return t }
        return item.name
    }

    // MARK: Meta row

    /// 「简洁」 card head: a tinted type icon instead of the thumbnail.
    private func minimalIcon(targeted: Bool) -> some View {
        Image(systemName: item.type.symbolName)
            .font(.ui(size: 17, weight: .regular))
            .foregroundStyle(accent.mix(with: .primary, by: 0.15))
            .frame(width: 36, height: 36)
            .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                if targeted {
                    RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomLeading)
            .padding(.leading, 13)
            .padding(.top, 12)
    }

    @ViewBuilder
    private func meta(folderInset: Bool) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            if lib.renamingURL?.standardizedFileURL.path == item.url.standardizedFileURL.path {
                InlineRenameField(workspace: workspace, url: item.url)
            } else {
                Text(displayName)
                    .font(.ui(size: 13, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            HStack(spacing: 6) {
                if !item.isFolder {
                    Text(item.badge)
                        .font(.ui(size: 9.5, weight: .semibold, design: .monospaced))
                        .tracking(0.4)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .foregroundStyle(accent.mix(with: .primary, by: 0.2))
                        .background(accent.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }
                Text(subtitle ?? ((item.isFolder ? L("\(item.childCount ?? 0) items · ", zh: "\(item.childCount ?? 0) 项 · ") : "")
                                  + relativeTime(item.modified)))
                    .lineLimit(1)
                    .layoutPriority(1)
                if subtitle == nil, !item.meta.tags.isEmpty {
                    Text(item.meta.tags.prefix(2).map { "#" + $0 }.joined(separator: " "))
                        .lineLimit(1)
                        .foregroundStyle(accent.mix(with: .primary, by: 0.25))
                }
            }
            .font(.ui(size: 11.5))
            .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, folderInset ? 4 : 13)
        .padding(.trailing, 13)
        .padding(.top, 10)
        .padding(.bottom, 11)
    }

    private var pinMark: some View {
        Image(systemName: "pin.fill")
            .font(.ui(size: 10))
            .foregroundStyle(LibraryStyle.pinRed)
            .frame(width: 22, height: 22)
            .background(.regularMaterial, in: Circle())
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
            .padding(10)
            .accessibilityHidden(true)
    }

    // MARK: Hover actions

    @ViewBuilder
    private var actions: some View {
        HStack(spacing: 4) {
            switch context {
            case .trash(let entry):
                CardActionButton(symbol: "arrow.uturn.backward", help: L("Restore", zh: "恢复")) { workspace.restoreFromTrash(entry) }
                Menu { CardMenu(workspace: workspace, url: item.url, isPinned: false, trash: entry) } label: {
                    CardActionLabel(symbol: "ellipsis")
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            case .gallery:
                if lib.contains(item.url) {
                    CardActionButton(symbol: item.isPinned ? "pin.fill" : "pin", help: item.isPinned ? L("Unpin", zh: "取消置顶") : L("Pin", zh: "置顶"),
                                     tint: item.isPinned ? LibraryStyle.pinRed : nil) {
                        workspace.togglePin(item.url)
                    }
                }
                Menu { CardMenu(workspace: workspace, url: item.url, isPinned: item.isPinned, trash: nil) } label: {
                    CardActionLabel(symbol: "ellipsis")
                }
                .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
                .accessibilityLabel(L("More", zh: "更多"))
            case .preview:
                EmptyView()
            }
        }
        .padding(10)
    }
}

struct CardActionLabel: View {
    let symbol: String
    var tint: Color?
    @State private var hovering = false

    var body: some View {
        Image(systemName: symbol)
            .font(.ui(size: 12, weight: .medium))
            .foregroundStyle(tint ?? (hovering ? Color.accentColor : Color.primary.opacity(0.7)))
            .frame(width: 26, height: 26)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .shadow(color: .black.opacity(0.12), radius: 1.5, y: 1)
            .contentShape(Rectangle())
            .onHover { hovering = $0 }
    }
}

struct CardActionButton: View {
    let symbol: String
    let help: String
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) { CardActionLabel(symbol: symbol, tint: tint) }
            .buttonStyle(.plain)
            .hoverTip(help)
            .accessibilityLabel(help)
    }
}

/// In-place rename: ↩ commits, esc cancels, focus loss commits; errors keep the field open.
struct InlineRenameField: View {
    let workspace: Workspace
    let url: URL
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        let lib = workspace.libraryRoot
        VStack(alignment: .leading, spacing: 2) {
            TextField(L("Name", zh: "名称"), text: $text)
                .textFieldStyle(.plain)
                .font(.ui(size: 13, weight: .medium))
                .padding(.horizontal, 4)
                .padding(.vertical, 1)
                .background(LibraryStyle.card, in: RoundedRectangle(cornerRadius: 4))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(Color.accentColor, lineWidth: 2))
                .padding(.horizontal, -4)
                .focused($focused)
                .onSubmit { workspace.commitInlineRename(url, to: text) }
                .onExitCommand { lib.renamingURL = nil; lib.renameError = nil }
                .onChange(of: text) { lib.renameError = nil }
                .onChange(of: focused) { _, now in
                    if !now, lib.renamingURL?.path == url.standardizedFileURL.path {
                        if !workspace.commitInlineRename(url, to: text) { lib.renamingURL = nil; lib.renameError = nil }
                    }
                }
            if let err = lib.renameError {
                Text(err).font(.ui(size: 10.5)).foregroundStyle(.red).lineLimit(1)
            }
        }
        .onAppear {
            text = url.lastPathComponent
            DispatchQueue.main.async { focused = true }
        }
    }
}
