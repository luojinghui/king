import SwiftUI
import AppKit
import FileOneCore
import KingServices

struct GeneralPane: View {
    @Bindable var settings: AppSettings
    var body: some View {
        PaneHeader(title: L("General", zh: "通用"), subtitle: L("Startup, New Items & Session", zh: "启动、新建与会话"))
        SettingsGroup(title: L("Startup", zh: "启动")) {
            SettingRow(title: L("Language", zh: "语言"), detail: L("Interface language. Changes apply immediately.", zh: "界面语言，立即生效")) { OptionPopup(value: $settings.language) }
            SettingRow(title: L("On Launch", zh: "启动时")) { OptionPopup(value: $settings.launchBehavior) }
            SettingRow(title: L("Restore windows and navigation history", zh: "恢复窗口与导航历史"), detail: L("After restart, return to the last folder, document, and scroll position", zh: "重启后回到上次的目录、文档与滚动位置")) {
                SettingSwitch(isOn: $settings.restoreSession)
            }
        }
        SettingsGroup(title: L("New", zh: "新建")) {
            SettingRow(title: L("Default New Type", zh: "默认新建类型"), detail: L("File type preselected when creating with ⌘N", zh: "⌘N 新建时预选的文件类型")) { OptionPopup(value: $settings.defaultNewType) }
            SettingRow(title: L("Name new items first", zh: "新建时先命名"), detail: L("When off, creates as “Untitled”; rename later", zh: "关闭后直接以「未命名文档」创建，之后可重命名")) {
                SettingSwitch(isOn: $settings.askNameOnCreate)
            }
            SettingRow(title: L("New Item Location", zh: "新建位置"), detail: L("When not in any folder", zh: "未在任何目录中时")) { OptionPopup(value: $settings.newItemLocation) }
            SettingRow(title: L("Dropped Files", zh: "外部拖入的文件")) { OptionPopup(value: $settings.externalDrop) }
        }
    }
}

struct AppearancePane: View {
    @Bindable var settings: AppSettings
    let theme: ThemeService
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: 5)

    var body: some View {
        PaneHeader(title: L("Appearance & Theme", zh: "外观与主题"), subtitle: L("Choose the overall look. Changes apply immediately.", zh: "选择整体视觉风格，立即生效"))
        SettingsGroup(title: L("Appearance", zh: "外观")) {
            SettingRow(title: L("Appearance Mode", zh: "外观模式"), detail: L("Or tap ☾ / ☀ at the bottom of the Sidebar to switch quickly", zh: "也可以点左栏底部的 ☾ / ☀ 快速切换")) {
                Picker("", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingRow(title: L("Window Material", zh: "窗口质感"),
                       detail: theme.reduceTransparency
                           ? L("Glass is off while Reduce Transparency is on in System Settings", zh: "系统已开启「降低透明度」，玻璃暂不生效")
                           : L("Glass lets the desktop show through the sidebars and toolbar, with any theme", zh: "玻璃：左栏、工具栏和检查器透出桌面，可搭配任意主题")) {
                OptionSegments(value: $settings.windowMaterial)
            }
        }
        Text(L("Theme", zh: "主题风格")).font(.ui(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).padding(.top, 16).padding(.bottom, 6)
        LazyVGrid(columns: columns, spacing: 10) {
            ForEach(theme.catalog.orderedThemes, id: \.key) { item in
                ThemeCard(definition: item.theme, palette: theme.palette(for: item.key, theme.appearance),
                          selected: settings.theme == item.key) { settings.theme = item.key }
            }
        }
        SettingsGroup(title: L("Cards", zh: "卡片")) {
            SettingRow(title: L("Card Size", zh: "卡片尺寸")) { OptionSegments(value: $settings.cardSize) }
            SettingRow(title: L("Card Style", zh: "卡片风格"), detail: L("Paper: paper texture and covers · Magazine: staggered large images · Simple: icon and name only", zh: "纸张：纸感与封面 · 杂志：大图错落 · 简洁：仅图标与名称")) {
                OptionSegments(value: $settings.cardStyle)
            }
            SettingRow(title: L("Show Folder Item Thumbnails", zh: "文件夹显示子项缩略图")) { SettingSwitch(isOn: $settings.folderThumbnails) }
        }
        SettingsGroup(title: L("Interface", zh: "界面")) {
            SettingRow(title: L("Interface Font Size", zh: "界面字号")) { OptionSegments(value: $settings.interfaceFontSize) }
            SettingRow(title: L("Top-Left Mascot", zh: "左上角小团子"), detail: L("Stays still when Reduce Motion is on", zh: "系统开启「减少动态效果」时保持静止")) {
                SettingSwitch(isOn: $settings.brandMascot)
            }
            SettingRow(title: L("App Icon", zh: "应用图标"), detail: L("Changes the Dock icon only while King is running", zh: "仅在 King 运行时更改程序坞图标")) {
                AppIconPicker(selection: $settings.appIcon)
            }
        }
    }
}

private struct AppIconPicker: View {
    @Binding var selection: KingIcon
    @Environment(\.kingColors) private var colors

    var body: some View {
        HStack(spacing: 6) {
            ForEach(KingIcon.allCases, id: \.self) { icon in
                let selected = selection == icon
                Button {
                    if !selected { selection = icon }
                } label: {
                    Image(nsImage: icon.preview)
                        .resizable().interpolation(.high)
                        .frame(width: 36, height: 36)
                        .padding(2)
                        .overlay {
                            if selected {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .strokeBorder(colors.accent, lineWidth: 2)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(icon.title)
                .accessibilityLabel(icon == .ink ? L("Ink, default icon", zh: "曜黑，默认图标") : icon.title)
                .accessibilityAddTraits(selected ? .isSelected : [])
            }
        }
    }
}

/// Theme preview: a mini window (title bar, sidebar, card grid) in the theme's current-appearance colors.
struct ThemeCard: View {
    let definition: ThemeDefinition
    let palette: ThemePalette
    let selected: Bool
    let action: () -> Void

    var body: some View {
        let c = KingColors(palette)
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.primary.opacity(0.18)).frame(width: 4, height: 4) }
                        Spacer()
                        Capsule().fill(c.accent).frame(width: 12, height: 4)
                    }
                    .padding(.horizontal, 5)
                    .frame(height: 10)
                    .background(c.toolbar)
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(c.accent.opacity(0.5)).frame(height: 3)
                            ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color.primary.opacity(0.12)).frame(height: 3) }
                        }
                        .padding(4)
                        .frame(width: 24)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(c.side)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 3), count: 3), spacing: 3) {
                            ForEach(0..<6, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(i == 0 ? c.accent.opacity(0.85) : c.card)
                                    .frame(height: 12)
                                    .shadow(color: .black.opacity(0.06), radius: 0.5, y: 0.5)
                            }
                        }
                        .padding(4)
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .background(c.win)
                }
                .frame(height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.chromeLine))
                HStack(spacing: 5) {
                    Circle().fill(c.accent).frame(width: 8, height: 8)
                    Text(L10n.isChinese ? definition.name : definition.en).font(.ui(size: 11.5, weight: .medium)).lineLimit(1)
                }
            }
            .padding(6)
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? c.accent : Color.chromeLine, lineWidth: selected ? 2 : 1)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(definition.name) \(definition.en)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ProjectsPane: View {
    @Bindable var settings: AppSettings
    let workspace: Workspace
    @State private var counts: [UUID: Int] = [:]

    var body: some View {
        PaneHeader(title: L("Project", zh: "项目"), subtitle: L("Browse and edit files in local folders. Folder structure is read-only; copy to a Space or reference on a Board.", zh: "浏览与编辑本地文件夹中的文件；目录结构只读，可复制到空间或引用到画板"))
        SettingsGroup {
            ForEach(workspace.projects.projects) { p in
                SettingRow(title: p.name,
                           detail: "\(AppSettings.displayPath(p.rootURL)) · " + status(p), monoDetail: true) {
                    HStack(spacing: 6) {
                        Button(L("Reauthorize", zh: "重新授权")) { reauthorize(p) }
                        Button(L("Remove", zh: "移除")) { workspace.removeProject(p.id) }
                    }
                    .controlSize(.small)
                }
            }
            SettingRow(title: "") {
                Button { workspace.addProjectWithPanel() } label: { Label(L("Add Project…", zh: "添加项目…"), systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task(id: workspace.projects.projects.map(\.id)) { await countFiles() }
        SettingsGroup(title: L("Behavior", zh: "行为")) {
            SettingRow(title: L("Default Copy-to-Space Location", zh: "复制到空间的默认位置")) { OptionPopup(value: $settings.projectCopyDestination) }
            SettingRow(title: L("Project Metadata", zh: "项目元数据"), detail: L("Project colors, expansion state, and similar data are stored in Application Support, not in the project.", zh: "项目颜色、展开状态等存于应用支持目录，不写入项目")) {
                Text("Application Support").font(.ui(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
            }
        }
        SettingsGroup(title: L("Ignore Rules", zh: "忽略规则")) {
            SettingRow(title: L("Follow .gitignore", zh: "遵循 .gitignore"), detail: L("Ignored files appear dimmed and are excluded from search and counts.", zh: "被忽略的文件变灰显示，不参与搜索和计数")) { SettingSwitch(isOn: $settings.projectFollowGitignore) }
            SettingRow(title: L("Ignored Folders", zh: "忽略的目录"), detail: L("Comma-separated; fully hidden. Unlisted names starting with . still appear and can be searched.", zh: "以逗号分隔，完全隐藏；未列出的 . 开头文件和目录会显示并可搜索")) {
                TextField("", text: $settings.projectIgnoredNames)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
        }
    }

    private func status(_ p: Project) -> String {
        guard FileManager.default.fileExists(atPath: p.path) else { return L("Folder not found", zh: "找不到文件夹") }
        if let n = counts[p.id] { return L("Authorized · \(n) files", zh: "已授权 · \(n) 个文件") }
        return L("Authorized", zh: "已授权")
    }

    private func reauthorize(_ p: Project) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = p.rootURL
        panel.prompt = L("Authorize", zh: "授权")
        guard panel.runModal() == .OK, let url = panel.url else { return }
        workspace.projects.reauthorize(p.id, with: url)
    }

    private func countFiles() async {
        for p in workspace.projects.projects where FileManager.default.fileExists(atPath: p.path) {
            let root = p.rootURL
            let extra = Set(settings.projectIgnoredNames.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty })
            let rules = IgnoreRules.forProject(root: root, respectGitignore: settings.projectFollowGitignore, names: extra)
            counts[p.id] = await ProjectStore.fileCount(root: root, rules: rules)
        }
    }
}

struct ReadingPane: View {
    @Bindable var settings: AppSettings
    var body: some View {
        PaneHeader(title: L("Reading", zh: "阅读"), subtitle: L("Body width, full screen, and editing", zh: "正文宽度、全屏与编辑"))
        SettingsGroup(title: L("Reading", zh: "阅读")) {
            SettingRow(title: L("Body Width", zh: "正文宽度"), detail: L("Maximum width of Markdown body text. Narrows automatically when the window is narrower.", zh: "Markdown 正文的最大宽度，窗口更窄时自动收窄")) {
                Picker("", selection: $settings.readingWidth) {
                    ForEach(AppSettings.readingWidths, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingRow(title: L("Full Screen Uses System Full Screen", zh: "全屏查看使用系统全屏"), detail: L("When off, hides the sidebar and panels in the current window (Focus View).", zh: "关闭后只在当前窗口内隐藏侧栏和面板（聚焦查看）")) {
                SettingSwitch(isOn: $settings.focusUsesNativeFullScreen)
            }
            SettingRow(title: L("Show Outline in Full Screen", zh: "全屏时显示大纲")) { SettingSwitch(isOn: $settings.outlineVisibleInReader) }
        }
        SettingsGroup(title: L("Edit", zh: "编辑")) {
            SettingRow(title: L("Markdown Editing", zh: "Markdown 编辑"), detail: L("WYSIWYG (Milkdown) or source", zh: "所见即所得（Milkdown）或源码")) { OptionSegments(value: $settings.markdownEditMode) }
            SettingRow(title: L("Autosave Drafts", zh: "自动保存草稿")) { SettingSwitch(isOn: $settings.autosaveDrafts) }
            SettingRow(title: L("Format JSON When Viewing", zh: "JSON 查看时格式化"), detail: L("Changes display only; does not rewrite the file.", zh: "仅改变显示，不改写文件")) { SettingSwitch(isOn: $settings.formatJSONOnView) }
            SettingRow(title: L("Text Encoding", zh: "文本编码")) { OptionPopup(value: $settings.textEncoding) }
        }
        SettingsGroup(title: L("Code Editor", zh: "代码编辑器")) {
            SettingRow(title: L("Tab Width", zh: "制表符宽度")) {
                Picker("", selection: $settings.codeTabWidth) {
                    ForEach(AppSettings.tabWidths, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
    }
}

struct BoardPane: View {
    @Bindable var settings: AppSettings
    var body: some View {
        PaneHeader(title: L("Board", zh: "画板"), subtitle: L("Mind maps, flowcharts, sequence diagrams, and to-dos are created on the Canvas.", zh: "思维导图、流程图、时序图与待办都在无限画板中创建"))
        SettingsGroup {
            SettingRow(title: L("Grid", zh: "网格")) { OptionPopup(value: $settings.boardGrid) }
            SettingRow(title: L("Drop External Files onto Board", zh: "拖入外部文件到画板")) { OptionPopup(value: $settings.boardDrop) }
            SettingRow(title: L("Project File References", zh: "项目文件引用")) { OptionPopup(value: $settings.boardProjectRef) }
            SettingRow(title: L("Default Mind Map Layout", zh: "思维导图默认布局")) { OptionPopup(value: $settings.mindmapLayout) }
            SettingRow(title: L("Connector Style", zh: "连线样式")) { OptionPopup(value: $settings.edgeStyle) }
        }
    }
}

struct KeysPane: View {
    static let shortcuts: [(String, String)] = [
        (L("Quick Open", zh: "快速打开"), "⌘K"), (L("Find in Current Document / Board / Folder", zh: "在当前文档 / 画板 / 目录中查找"), "⌘F"), (L("Next / Previous Match", zh: "下一个 / 上一个匹配"), "↩ / ⇧↩"),
        (L("View Body in Full Screen", zh: "全屏查看正文"), "⌃⌘F"), (L("Exit Full Screen", zh: "退出全屏"), "esc"), (L("New Document / Folder", zh: "新建文档 / 文件夹"), "⌘N / ⇧⌘N"),
        (L("Back / Forward", zh: "后退 / 前进"), "⌘[ / ⌘]"), (L("Close Current Content, Go Up / Close Window", zh: "关闭当前内容，回到上一级 / 关闭窗口"), "⌘W / ⇧⌘W"),
        (L("Quick Preview", zh: "快速预览"), L("Space", zh: "空格")), (L("Sidebar / Inspector", zh: "左栏 / 检查器"), "⌘\\ / ⌥⌘I"),
        (L("Move to Trash", zh: "移到回收站"), "⌘⌫"), (L("AI Assistant", zh: "AI 助手"), "⌘J"), (L("Settings", zh: "设置"), "⌘,"), (L("Mind Map: Child / Sibling / Delete", zh: "思维导图：子主题 / 同级 / 删除"), "Tab / ↩ / ⌫"),
    ]
    var body: some View {
        PaneHeader(title: L("Shortcuts", zh: "快捷键"), subtitle: L("Common Actions", zh: "常用操作"))
        SettingsGroup {
            ForEach(Self.shortcuts, id: \.0) { name, keys in
                SettingRow(title: name) {
                    Text(keys)
                        .font(.ui(size: 11.5, design: .monospaced))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 5))
                        .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(Color.chromeLine))
                }
            }
        }
    }
}

struct AboutPane: View {
    @Bindable var settings: AppSettings
    @Bindable private var updater = AppUpdater.shared
    @State private var exporting = false
    private var updateDetail: String {
        guard updater.isAvailable else { return L("Available only in King.app", zh: "仅 King.app 支持") }
        let v = updater.version.map { "King \($0)" } ?? L("New Version", zh: "新版本")
        switch updater.phase {
        case .checking: return L("Checking…", zh: "正在检查…")
        case .downloading:
            return updater.downloadProgress.map { L("Downloading \(v) (\(Int($0 * 100))%)", zh: "正在下载 \(v)（\(Int($0 * 100))%）") } ?? L("Downloading \(v)…", zh: "正在下载 \(v)…")
        case .extracting: return L("Preparing \(v)…", zh: "正在准备 \(v)…")
        case .ready: return L("\(v) is ready. Restart to install.", zh: "\(v) 已就绪，重启即可安装")
        case .pendingOnQuit: return L("\(v) will install when you quit", zh: "\(v) 将在退出时安装")
        case .installing: return L("Installing \(v)…", zh: "正在安装 \(v)…")
        case .failed(let message): return L("Update failed: \(message)", zh: "更新失败：\(message)")
        case .idle: break
        }
        guard let date = updater.lastCheckDate else { return L("Not checked yet", zh: "尚未检查") }
        return L("Last checked ", zh: "上次检查 ") + date.formatted(.dateTime.month().day().hour().minute())
    }
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
    var body: some View {
        PaneHeader(title: "King", subtitle: L("Version \(version)", zh: "版本 \(version)"))
        SettingsGroup {
            SettingRow(title: L("Check for Updates", zh: "检查更新"), detail: updateDetail) {
                Button(L("Check", zh: "检查")) { updater.checkForUpdates() }
                    .disabled(updater.isAvailable && !updater.canCheckForUpdates)
            }
            if updater.isAvailable {
                SettingRow(title: L("Automatically Check for Updates", zh: "自动检查更新"), detail: L("Checks at launch and daily, then downloads updates in the background.", zh: "每次启动时及之后每 24 小时检查，后台下载更新")) {
                    SettingSwitch(isOn: $updater.automaticallyChecks)
                }
            }
            SettingRow(title: L("Data Location", zh: "数据位置"), detail: "Application Support/King") {
                Button(L("Show", zh: "显示")) {
                    let dir = KingDirectories.standard.appSupport
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
            }
            SettingRow(title: L("Diagnostic Logs", zh: "诊断日志"), detail: exporting ? L("Packaging…", zh: "正在打包…") : L("Send to the developer if you run into a problem.", zh: "遇到问题时发给开发者")) {
                Menu(L("Send…", zh: "发送…")) {
                    Button(L("Export to Disk…", zh: "导出到本地…")) { AppDiagnostics.exportWithPanel { exporting = $0 } }
                    Button(L("Open Log Folder", zh: "打开日志文件夹")) { AppDiagnostics.revealLogFolder() }
                } primaryAction: {
                    AppDiagnostics.sendWithPrompt { exporting = $0 }
                }
                .menuStyle(.button)
                .fixedSize()
                .disabled(exporting)
            }
            SettingRow(L("Author", zh: "作者"), detail: AboutPanel.author)
            SettingRow(title: L("Contact", zh: "联系方式"), detail: AboutPanel.email) {
                Button(L("Copy", zh: "复制")) {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AboutPanel.email, forType: .string)
                }
            }
        }
    }
}
