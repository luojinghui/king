import SwiftUI
import AppKit
import KingServices
import FileOneCore

extension Notification.Name {
    /// Posted after the library root changed (moved or switched); `object` is the new root URL.
    static let kingLibraryRootDidChange = Notification.Name("KingLibraryRootDidChange")
}

struct LibraryPane: View {
    @Bindable var settings: AppSettings
    @State private var showRelocate = false
    @State private var notice: String?
    @State private var cacheSize: Int64 = 0

    private var cacheURL: URL { KingDirectories.standard.caches }

    var body: some View {
        PaneHeader(title: L("Space", zh: "空间"), subtitle: L("A Space is a real folder on disk.", zh: "空间是磁盘上真实的文件夹"))
        if let notice {
            Label(notice, systemImage: "checkmark.circle.fill")
                .font(.ui(size: 12))
                .foregroundStyle(.secondary)
                .padding(.top, 8)
        }
        SettingsGroup(title: L("Location", zh: "位置")) {
            SettingRow(title: L("Space Location", zh: "空间位置"), detail: AppSettings.displayPath(settings.libraryURL), monoDetail: true) {
                HStack(spacing: 6) {
                    Button("Finder") { NSWorkspace.shared.activateFileViewerSelecting([settings.libraryURL]) }
                    Button(L("Change…", zh: "更改…")) { showRelocate = true }.buttonStyle(.borderedProminent)
                }
            }
            SettingRow(title: L("Metadata", zh: "元数据"), detail: L("Pins, colors, manual order, and Board references · move and sync with the Space.", zh: "置顶、颜色、手动顺序、画板引用 · 随空间一起移动和同步")) {
                Text(".king/meta.json").font(.ui(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
            }
            SettingRow(title: L("Show Hidden Files", zh: "显示隐藏文件")) { SettingSwitch(isOn: $settings.showHiddenFiles) }
        }
        SettingsGroup(title: L("Trash", zh: "回收站")) {
            SettingRow(title: L("Deleted Files", zh: "删除的文件"), detail: settings.deleteMode == .king ? L("Goes to King Trash first and can be restored to the original location.", zh: "先进入 King 回收站，可恢复到原位置") : L("Moves directly to the system Trash.", zh: "直接移到系统废纸篓")) {
                OptionPopup(value: $settings.deleteMode)
            }
            SettingRow(title: L("Auto-Empty", zh: "自动清除"), detail: L("Currently \(Workspace.shared.libraryRoot.trashCount) items", zh: "当前 \(Workspace.shared.libraryRoot.trashCount) 项")) {
                OptionSegments(value: $settings.trashPurge)
            }
        }
        SettingsGroup(title: L("Cache & Index", zh: "缓存与索引")) {
            SettingRow(title: L("Thumbnail & Index Cache", zh: "缩略图与索引缓存"),
                       detail: "\(AppSettings.displayPath(cacheURL)) · \(ByteCountFormatter.string(fromByteCount: cacheSize, countStyle: .file))") {
                Button(L("Clear", zh: "清除")) { clearCache() }
            }
            SettingRow(title: L("Rebuild Index", zh: "重建索引"), detail: L("Rescans file identity, Quick Open index, and thumbnails.", zh: "重新扫描文件身份、快速打开索引和缩略图")) {
                Button(L("Rebuild", zh: "重建")) { rebuildIndex() }
            }
        }
        .task { cacheSize = await Self.directorySize(cacheURL) }
        .sheet(isPresented: $showRelocate) {
            RelocateLibrarySheet(settings: settings) { message in
                notice = message
            }
        }
    }

    private func clearCache() {
        let fm = FileManager.default
        for url in (try? fm.contentsOfDirectory(at: cacheURL, includingPropertiesForKeys: nil)) ?? [] {
            try? fm.removeItem(at: url)
        }
        cacheSize = 0
        QuickOpenService.shared.clear()
        notice = L("Cleared thumbnail cache and Quick Open index.", zh: "已清除缩略图缓存和快速打开索引")
    }

    private func rebuildIndex() {
        let store = LibraryStore(root: settings.libraryURL)
        _ = store.externalChange()
        Workspace.shared.libraryRoot.refresh()
        QuickOpenService.shared.refresh(Workspace.shared, force: true)
        notice = L("Index rebuilt.", zh: "已重建索引")
    }

    nonisolated static func directorySize(_ url: URL) async -> Int64 {
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        guard let e = FileManager.default.enumerator(at: url, includingPropertiesForKeys: Array(keys)) else { return 0 }
        var total: Int64 = 0
        while let item = e.nextObject() as? URL {
            if let v = try? item.resourceValues(forKeys: keys), v.isRegularFile == true {
                total += Int64(v.totalFileAllocatedSize ?? 0)
            }
        }
        return total
    }
}

/// 「更改文库位置」 (spec 08 §4): choose a target, move or only switch, with progress and rollback.
struct RelocateLibrarySheet: View {
    enum Destination: String, CaseIterable, Identifiable {
        case documents, iCloud, dropbox, custom
        var id: String { rawValue }
        var title: String {
            switch self {
            case .documents: return L("Documents", zh: "文稿")
            case .iCloud: return L("iCloud Drive · Sync across devices", zh: "iCloud 云盘 · 多设备同步")
            case .dropbox: return "Dropbox"
            case .custom: return L("Custom Location…", zh: "自定义位置…")
            }
        }
        var url: URL? {
            let home = FileManager.default.homeDirectoryForCurrentUser
            switch self {
            case .documents: return KingDirectories.defaultLibraryRoot
            case .iCloud: return home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs/King", isDirectory: true)
            case .dropbox: return home.appendingPathComponent("Dropbox/King", isDirectory: true)
            case .custom: return nil
            }
        }
    }

    @Bindable var settings: AppSettings
    let onDone: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var destination: Destination = .documents
    @State private var customURL: URL?
    @State private var moveFiles = true
    @State private var updateReferences = true
    @State private var running = false
    @State private var progress: RelocationProgress?
    @State private var error: String?

    private var current: URL { settings.libraryURL }
    private var target: URL? { destination == .custom ? customURL : destination.url }
    private var isSame: Bool {
        guard let target else { return true }
        return target.standardizedFileURL.resolvingSymlinksInPath().path == current.standardizedFileURL.resolvingSymlinksInPath().path
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if running { progressView } else { form }
        }
        .padding(22)
        .frame(width: 480)
        .interactiveDismissDisabled(running)
        .onAppear {
            destination = Destination.allCases.first { d in d.url.map { $0.standardizedFileURL.path == current.standardizedFileURL.path } ?? false } ?? .custom
            if destination == .custom { customURL = current }
        }
    }

    @ViewBuilder private var form: some View {
        Text(L("Change Space Location", zh: "更改空间位置")).font(.ui(size: 15, weight: .semibold))
        VStack(alignment: .leading, spacing: 2) {
            Text(L("Current Location", zh: "当前位置")).font(.ui(size: 11.5)).foregroundStyle(.secondary)
            Text(AppSettings.displayPath(current)).font(.ui(size: 12, design: .monospaced)).textSelection(.enabled)
        }
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Destination.allCases) { d in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: destination == d ? "largecircle.fill.circle" : "circle")
                        .foregroundStyle(destination == d ? Color.accentColor : .secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(d.title)
                        if let p = d == .custom ? customURL : d.url {
                            Text(AppSettings.displayPath(p)).font(.ui(size: 11, design: .monospaced)).foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { select(d) }
            }
        }
        VStack(alignment: .leading, spacing: 6) {
            Toggle(L("Move the existing Space to the new location (recommended; if unchecked, only the pointer changes and files stay in the original location).", zh: "移动现有空间到新位置（推荐；不勾选则只切换指向，原位置的文件保留）"), isOn: $moveFiles)
            Toggle(L("Also update Board references and Recents", zh: "同步更新画板引用与最近记录"), isOn: $updateReferences)
        }
        .font(.ui(size: 12.5))
        if let error {
            Label(error, systemImage: "exclamationmark.triangle.fill").font(.ui(size: 12)).foregroundStyle(.orange)
        }
        HStack {
            Spacer()
            Button(L("Cancel", zh: "取消")) { dismiss() }.keyboardShortcut(.cancelAction)
            Button(moveFiles ? L("Move", zh: "移动") : L("Switch", zh: "切换")) { start() }
                .keyboardShortcut(.defaultAction)
                .disabled(isSame)
        }
    }

    @ViewBuilder private var progressView: some View {
        Text(L("Moving \(progress?.total ?? 0) files and .king metadata…", zh: "正在移动 \(progress?.total ?? 0) 个文件与 .king 元数据……")).font(.ui(size: 14, weight: .semibold))
        ProgressView(value: Double(progress?.completed ?? 0), total: Double(max(progress?.total ?? 0, 1)))
        Text("\(AppSettings.displayPath(current)) → \(target.map(AppSettings.displayPath) ?? "")")
            .font(.ui(size: 11.5, design: .monospaced)).foregroundStyle(.secondary)
            .lineLimit(1).truncationMode(.middle)
        if let path = progress?.currentPath, !path.isEmpty {
            Text(path).font(.ui(size: 11)).foregroundStyle(.tertiary).lineLimit(1).truncationMode(.middle)
        }
        Text(L("The Space is read-only while moving.", zh: "移动期间空间为只读状态。")).font(.ui(size: 11.5)).foregroundStyle(.secondary)
    }

    private func select(_ d: Destination) {
        if d == .custom {
            let panel = NSOpenPanel()
            panel.canChooseFiles = false
            panel.canChooseDirectories = true
            panel.canCreateDirectories = true
            panel.prompt = L("Choose", zh: "选择")
            guard panel.runModal() == .OK, let url = panel.url else { return }
            customURL = url
        }
        destination = d
        error = nil
    }

    private func start() {
        guard let target, !isSame else { return }
        error = nil
        if moveFiles, LibraryRelocation.isNonEmptyDirectory(target) {
            let alert = NSAlert()
            alert.messageText = L("Destination Folder Is Not Empty", zh: "目标文件夹不是空的")
            alert.informativeText = L("\(AppSettings.displayPath(target)) already contains files. Merging appends a number to duplicate names.", zh: "\(AppSettings.displayPath(target)) 中已有文件。合并时同名文件会追加序号。")
            alert.addButton(withTitle: L("Merge", zh: "合并"))
            alert.addButton(withTitle: L("Choose Another Location", zh: "选择其他位置"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        Workspace.shared.saveSession()
        guard moveFiles else {
            switchOnly(to: target)
            return
        }
        running = true
        progress = nil
        let source = current
        Task {
            do {
                let moved = try await LibraryRelocation(from: source, to: target).run { p in
                    Task { @MainActor in progress = p }
                }
                finish(moved, message: L("Space moved to \(AppSettings.displayPath(moved)) · All paths updated.", zh: "空间已移动到 \(AppSettings.displayPath(moved)) · 所有路径已更新"))
            } catch {
                // LibraryRelocation rolled back; the original library is intact.
                running = false
                self.error = L("Move failed; the original Space is unchanged: \(error.localizedDescription)", zh: "移动失败，原空间保持不变：\(error.localizedDescription)")
            }
        }
    }

    private func switchOnly(to target: URL) {
        do {
            // Loads an existing `.king/` or initializes a new library there.
            try LibraryStore(root: target).initializeIfNeeded()
            finish(target, message: L("Switched to \(AppSettings.displayPath(target))", zh: "已切换到 \(AppSettings.displayPath(target))"))
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func finish(_ root: URL, message: String) {
        settings.libraryPath = root.standardizedFileURL.path
        NotificationCenter.default.post(name: .kingLibraryRootDidChange, object: root,
                                        userInfo: ["updateReferences": updateReferences])
        running = false
        onDone(message)
        dismiss()
    }
}
