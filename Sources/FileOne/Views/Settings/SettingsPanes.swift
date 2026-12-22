import SwiftUI
import AppKit
import KingServices

struct GeneralPane: View {
    @Bindable var settings: AppSettings
    var body: some View {
        PaneHeader(title: "通用", subtitle: "启动、新建与会话")
        SettingsGroup(title: "启动") {
            SettingRow(title: "启动时") { OptionPopup(value: $settings.launchBehavior) }
            SettingRow(title: "恢复窗口与导航历史", detail: "重启后回到上次的目录、文档与滚动位置") {
                SettingSwitch(isOn: $settings.restoreSession)
            }
        }
        SettingsGroup(title: "新建") {
            SettingRow(title: "默认新建类型", detail: "⌘N 新建时预选的文件类型") { OptionPopup(value: $settings.defaultNewType) }
            SettingRow(title: "新建时先命名", detail: "关闭后直接以「未命名文档」创建，之后可重命名") {
                SettingSwitch(isOn: $settings.askNameOnCreate)
            }
            SettingRow(title: "新建位置", detail: "未在任何目录中时") { OptionPopup(value: $settings.newItemLocation) }
            SettingRow(title: "外部拖入的文件") { OptionPopup(value: $settings.externalDrop) }
        }
    }
}

struct AppearancePane: View {
    @Bindable var settings: AppSettings
    let theme: ThemeService
    private let columns = Array(repeating: GridItem(.flexible(), spacing: 12), count: 4)

    var body: some View {
        PaneHeader(title: "外观与主题", subtitle: "选择整体视觉风格，立即生效")
        SettingsGroup(title: "外观") {
            SettingRow(title: "外观模式", detail: "也可以点左栏底部的 ☾ / ☀ 快速切换") {
                Picker("", selection: $settings.appearance) {
                    ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
        }
        Text("主题风格").font(.ui(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
            .padding(.leading, 4).padding(.top, 16).padding(.bottom, 6)
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(theme.catalog.orderedThemes, id: \.key) { item in
                ThemeCard(definition: item.theme, palette: theme.palette(for: item.key, theme.appearance),
                          selected: settings.theme == item.key) { settings.theme = item.key }
            }
        }
        SettingsGroup(title: "卡片") {
            SettingRow(title: "卡片尺寸") { OptionSegments(value: $settings.cardSize) }
            SettingRow(title: "卡片风格", detail: "纸张：纸感与封面 · 杂志：大图错落 · 简洁：仅图标与名称") {
                OptionSegments(value: $settings.cardStyle)
            }
            SettingRow(title: "文件夹显示子项缩略图") { SettingSwitch(isOn: $settings.folderThumbnails) }
        }
        SettingsGroup(title: "界面") {
            SettingRow(title: "界面字号") { OptionSegments(value: $settings.interfaceFontSize) }
            SettingRow(title: "左上角小团子", detail: "系统开启「减少动态效果」时保持静止") {
                SettingSwitch(isOn: $settings.brandMascot)
            }
            SettingRow(title: "应用图标", detail: "仅在 King 运行时更改程序坞图标") {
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
                .accessibilityLabel(icon == .ink ? "曜黑，默认图标" : icon.title)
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
            VStack(alignment: .leading, spacing: 8) {
                VStack(spacing: 0) {
                    HStack(spacing: 3) {
                        ForEach(0..<3, id: \.self) { _ in Circle().fill(Color.primary.opacity(0.18)).frame(width: 5, height: 5) }
                        Spacer()
                        Capsule().fill(c.accent).frame(width: 14, height: 5)
                    }
                    .padding(.horizontal, 6)
                    .frame(height: 13)
                    .background(c.toolbar)
                    HStack(spacing: 0) {
                        VStack(alignment: .leading, spacing: 3) {
                            Capsule().fill(c.accent.opacity(0.5)).frame(height: 4)
                            ForEach(0..<3, id: \.self) { _ in Capsule().fill(Color.primary.opacity(0.12)).frame(height: 4) }
                        }
                        .padding(5)
                        .frame(width: 30)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .background(c.side)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                            ForEach(0..<6, id: \.self) { i in
                                RoundedRectangle(cornerRadius: 2)
                                    .fill(i == 0 ? c.accent.opacity(0.85) : c.card)
                                    .frame(height: 16)
                                    .shadow(color: .black.opacity(0.06), radius: 0.5, y: 0.5)
                            }
                        }
                        .padding(5)
                        .frame(maxHeight: .infinity, alignment: .top)
                    }
                    .background(c.win)
                }
                .frame(height: 72)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.chromeLine))
                HStack(spacing: 6) {
                    Circle().fill(c.accent).frame(width: 9, height: 9)
                    Text(definition.name).font(.ui(size: 12, weight: .medium))
                    Text(definition.en).font(.ui(size: 11)).foregroundStyle(.secondary)
                }
            }
            .padding(8)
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
        PaneHeader(title: "项目", subtitle: "浏览与编辑本地文件夹中的文件；目录结构只读，可复制到空间或引用到画板")
        SettingsGroup {
            ForEach(workspace.projects.projects) { p in
                SettingRow(title: p.name,
                           detail: "\(AppSettings.displayPath(p.rootURL)) · " + status(p), monoDetail: true) {
                    HStack(spacing: 6) {
                        Button("重新授权") { reauthorize(p) }
                        Button("移除") { workspace.removeProject(p.id) }
                    }
                    .controlSize(.small)
                }
            }
            SettingRow(title: "") {
                Button { workspace.addProjectWithPanel() } label: { Label("添加项目…", systemImage: "plus") }
                    .buttonStyle(.borderedProminent)
            }
        }
        .task(id: workspace.projects.projects.map(\.id)) { await countFiles() }
        SettingsGroup(title: "行为") {
            SettingRow(title: "复制到空间的默认位置") { OptionPopup(value: $settings.projectCopyDestination) }
            SettingRow(title: "项目元数据", detail: "项目颜色、展开状态等存于应用支持目录，不写入项目") {
                Text("Application Support").font(.ui(size: 11.5, design: .monospaced)).foregroundStyle(.tertiary)
            }
        }
        SettingsGroup(title: "忽略规则") {
            SettingRow(title: "遵循 .gitignore", detail: "被忽略的文件变灰显示，不参与搜索和计数") { SettingSwitch(isOn: $settings.projectFollowGitignore) }
            SettingRow(title: "忽略的目录", detail: "以逗号分隔，完全隐藏；未列出的 . 开头文件和目录会显示并可搜索") {
                TextField("", text: $settings.projectIgnoredNames)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 260)
            }
        }
    }

    private func status(_ p: Project) -> String {
        guard FileManager.default.fileExists(atPath: p.path) else { return "找不到文件夹" }
        if let n = counts[p.id] { return "已授权 · \(n) 个文件" }
        return "已授权"
    }

    private func reauthorize(_ p: Project) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.directoryURL = p.rootURL
        panel.prompt = "授权"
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
        PaneHeader(title: "阅读", subtitle: "正文宽度、全屏与编辑")
        SettingsGroup(title: "阅读") {
            SettingRow(title: "正文宽度", detail: "Markdown 正文的最大宽度，窗口更窄时自动收窄") {
                Picker("", selection: $settings.readingWidth) {
                    ForEach(AppSettings.readingWidths, id: \.self) { Text("\($0)").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
            }
            SettingRow(title: "全屏查看使用系统全屏", detail: "关闭后只在当前窗口内隐藏侧栏和面板（聚焦查看）") {
                SettingSwitch(isOn: $settings.focusUsesNativeFullScreen)
            }
            SettingRow(title: "全屏时显示大纲") { SettingSwitch(isOn: $settings.outlineVisibleInReader) }
        }
        SettingsGroup(title: "编辑") {
            SettingRow(title: "Markdown 编辑", detail: "所见即所得（Milkdown）或源码") { OptionSegments(value: $settings.markdownEditMode) }
            SettingRow(title: "自动保存草稿") { SettingSwitch(isOn: $settings.autosaveDrafts) }
            SettingRow(title: "JSON 查看时格式化", detail: "仅改变显示，不改写文件") { SettingSwitch(isOn: $settings.formatJSONOnView) }
            SettingRow(title: "文本编码") { OptionPopup(value: $settings.textEncoding) }
        }
        SettingsGroup(title: "代码编辑器") {
            SettingRow(title: "制表符宽度") {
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
        PaneHeader(title: "画板", subtitle: "思维导图、流程图、时序图与待办都在无限画板中创建")
        SettingsGroup {
            SettingRow(title: "网格") { OptionPopup(value: $settings.boardGrid) }
            SettingRow(title: "拖入外部文件到画板") { OptionPopup(value: $settings.boardDrop) }
            SettingRow(title: "项目文件引用") { OptionPopup(value: $settings.boardProjectRef) }
            SettingRow(title: "思维导图默认布局") { OptionPopup(value: $settings.mindmapLayout) }
            SettingRow(title: "连线样式") { OptionPopup(value: $settings.edgeStyle) }
        }
    }
}

struct KeysPane: View {
    static let shortcuts: [(String, String)] = [
        ("快速打开", "⌘K"), ("在当前文档 / 画板 / 目录中查找", "⌘F"), ("下一个 / 上一个匹配", "↩ / ⇧↩"),
        ("全屏查看正文", "⌃⌘F"), ("退出全屏", "esc"), ("新建文档 / 文件夹", "⌘N / ⇧⌘N"),
        ("后退 / 前进", "⌘[ / ⌘]"), ("关闭当前内容，回到上一级 / 关闭窗口", "⌘W / ⇧⌘W"),
        ("快速预览", "空格"), ("左栏 / 检查器", "⌘\\ / ⌥⌘I"),
        ("移到回收站", "⌘⌫"), ("AI 助手", "⌘J"), ("设置", "⌘,"), ("思维导图：子主题 / 同级 / 删除", "Tab / ↩ / ⌫"),
    ]
    var body: some View {
        PaneHeader(title: "快捷键", subtitle: "常用操作")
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
        guard updater.isAvailable else { return "仅 King.app 支持" }
        let v = updater.version.map { "King \($0)" } ?? "新版本"
        switch updater.phase {
        case .checking: return "正在检查…"
        case .downloading:
            return updater.downloadProgress.map { "正在下载 \(v)（\(Int($0 * 100))%）" } ?? "正在下载 \(v)…"
        case .extracting: return "正在准备 \(v)…"
        case .ready: return "\(v) 已就绪，重启即可安装"
        case .pendingOnQuit: return "\(v) 将在退出时安装"
        case .installing: return "正在安装 \(v)…"
        case .failed(let message): return "更新失败：\(message)"
        case .idle: break
        }
        guard let date = updater.lastCheckDate else { return "尚未检查" }
        return "上次检查 " + date.formatted(.dateTime.month().day().hour().minute())
    }
    private var version: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
    }
    var body: some View {
        PaneHeader(title: "King", subtitle: "版本 \(version)")
        SettingsGroup {
            SettingRow(title: "检查更新", detail: updateDetail) {
                Button("检查") { updater.checkForUpdates() }
                    .disabled(updater.isAvailable && !updater.canCheckForUpdates)
            }
            if updater.isAvailable {
                SettingRow(title: "自动检查更新", detail: "每天检查，后台下载") {
                    SettingSwitch(isOn: $updater.automaticallyChecks)
                }
            }
            SettingRow(title: "数据位置", detail: "Application Support/King") {
                Button("显示") {
                    let dir = KingDirectories.standard.appSupport
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    NSWorkspace.shared.open(dir)
                }
            }
            SettingRow(title: "诊断日志", detail: exporting ? "正在打包…" : "遇到问题时发给开发者") {
                Menu("发送…") {
                    Button("导出到本地…") { AppDiagnostics.exportWithPanel { exporting = $0 } }
                    Button("打开日志文件夹") { AppDiagnostics.revealLogFolder() }
                } primaryAction: {
                    AppDiagnostics.sendWithPrompt { exporting = $0 }
                }
                .menuStyle(.button)
                .fixedSize()
                .disabled(exporting)
            }
            SettingRow("作者", detail: AboutPanel.author)
            SettingRow(title: "联系方式", detail: AboutPanel.email) {
                Button("复制") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(AboutPanel.email, forType: .string)
                }
            }
        }
    }
}
