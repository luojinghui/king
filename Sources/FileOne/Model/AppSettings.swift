import AppKit
import SwiftUI
import Observation
import FileOneCore
import KingServices

extension AppLanguage: SettingOption {
    var title: String {
        switch self {
        case .english: return "English"
        case .chinese: return "简体中文"
        }
    }
}

enum AppearanceMode: String, CaseIterable, Identifiable {
    case system, light, dark
    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: return L("Follow System", zh: "跟随系统")
        case .light: return L("Light", zh: "浅色")
        case .dark: return L("Dark", zh: "深色")
        }
    }
    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

/// A string-backed choice shown as a popup or segmented control in Settings (spec 08 §2).
protocol SettingOption: RawRepresentable, CaseIterable, Identifiable, Hashable where RawValue == String, AllCases: RandomAccessCollection {
    var title: String { get }
}
extension SettingOption { var id: String { rawValue } }

enum LaunchBehavior: String, SettingOption {
    case restore, libraryHome, recents
    var title: String { ["restore": L("Restore Last Location", zh: "恢复上次的位置"), "libraryHome": L("Open Space Home", zh: "打开空间首页"), "recents": L("Open Recents", zh: "打开最近")][rawValue]! }
}
/// Types offered when creating a file (spec 02 §5). `custom` keeps whatever extension the user typed.
enum NewItemType: String, SettingOption {
    case markdown, canvas, json, txt, html
    var title: String {
        ["markdown": "Markdown", "canvas": L("Canvas", zh: "无限画板"), "json": "JSON", "txt": L("Plain Text", zh: "纯文本"),
         "html": "HTML"][rawValue]!
    }
    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .canvas: return ItemType.canvasExtension
        case .json: return "json"
        case .txt: return "txt"
        case .html: return "html"
        }
    }
    var baseName: String {
        switch self {
        case .canvas: return L("Untitled Canvas", zh: "未命名画板")
        default: return L("Untitled", zh: "未命名文档")
        }
    }
    var symbolName: String {
        switch self {
        case .markdown: return "doc.richtext"
        case .canvas: return "square.on.square.dashed"
        case .json: return "curlybraces"
        case .txt: return "doc.plaintext"
        case .html: return "globe"
        }
    }
    static func forExtension(_ ext: String) -> NewItemType? {
        allCases.first { $0.fileExtension == ext.lowercased() } ?? (ext.lowercased() == "markdown" ? .markdown : nil)
    }
}
enum NewItemLocation: String, SettingOption {
    case inbox, root
    var title: String { self == .inbox ? L("Inbox", zh: "收件箱") : L("Space Root", zh: "空间根目录") }
}
enum ExternalDropMode: String, SettingOption {
    case copy, move
    var title: String { self == .copy ? L("Copy to Destination", zh: "复制到目标位置") : L("Move to Destination", zh: "移动到目标位置") }
}
enum CardSize: String, SettingOption {
    case small, large
    var title: String { self == .small ? L("Small", zh: "小") : L("Large", zh: "大") }
}
/// Surface of the window chrome (spec 08 §3.1); independent of the theme palette.
enum WindowMaterial: String, SettingOption {
    case solid, glass
    var title: String { self == .solid ? L("Standard", zh: "标准") : L("Glass", zh: "玻璃") }
}
enum CardStyle: String, SettingOption {
    case paper, magazine, minimal
    var title: String { ["paper": L("Paper", zh: "纸张"), "magazine": L("Magazine", zh: "杂志"), "minimal": L("Minimal", zh: "简洁")][rawValue]! }
}
enum InterfaceFontSize: String, SettingOption {
    case small, standard, large
    var title: String { ["small": L("Small", zh: "小"), "standard": L("Standard", zh: "标准"), "large": L("Large", zh: "大")][rawValue]! }
}
enum DeleteMode: String, SettingOption {
    case king, system
    var title: String { self == .king ? L("King Trash", zh: "King 回收站") : L("System Trash", zh: "系统废纸篓") }
}
enum TrashPurge: String, SettingOption {
    case days7, days30, never
    var title: String { ["days7": L("7 Days", zh: "7 天"), "days30": L("30 Days", zh: "30 天"), "never": L("Never", zh: "永不")][rawValue]! }
}
enum MarkdownEditMode: String, SettingOption {
    case wysiwyg, source
    var title: String { self == .wysiwyg ? L("WYSIWYG", zh: "所见即所得") : L("Source", zh: "源码") }
}
enum TextEncodingChoice: String, SettingOption {
    case auto, utf8, gbk, gb18030, big5, shiftJIS
    var title: String {
        ["auto": L("Auto Detect", zh: "自动识别"), "utf8": "UTF-8", "gbk": "GBK", "gb18030": "GB18030", "big5": "Big5", "shiftJIS": "Shift JIS"][rawValue]!
    }
}
enum BoardGrid: String, SettingOption {
    case dots, lines, none
    var title: String { ["dots": L("Dots", zh: "点阵"), "lines": L("Grid", zh: "方格"), "none": L("None", zh: "无")][rawValue]! }
}
enum BoardDropMode: String, SettingOption {
    case attachments, inbox
    var title: String { self == .attachments ? L("Copy to Attachments next to the board, then reference", zh: "复制到画板同目录「附件」后引用") : L("Copy to Inbox, then reference", zh: "复制到收件箱后引用") }
}
enum BoardProjectRef: String, SettingOption {
    case reference
    var title: String { L("Reference original + source mark", zh: "引用原文件 + 来源标记") }
}
/// Default direction of new mind maps; raw values are board.js `MindDir`.
enum MindmapLayout: String, SettingOption {
    case right, down, outline
    var title: String { ["right": L("Expand Right", zh: "向右展开"), "down": L("Expand Down (Org Chart)", zh: "向下展开（组织结构）"), "outline": L("Outline", zh: "大纲")][rawValue]! }
}
enum EdgeStyle: String, SettingOption {
    case curve, elbow, straight
    var title: String { ["curve": L("Curve", zh: "曲线"), "elbow": L("Elbow", zh: "折线"), "straight": L("Straight", zh: "直线")][rawValue]! }
}

/// Product preferences stored in UserDefaults. Every change applies immediately (spec 08 §1).
@MainActor @Observable
final class AppSettings {
    static let shared = AppSettings()
    static let defaultSidebarWidth: CGFloat = 248
    static let minSidebarWidth: CGFloat = 180
    static let maxSidebarWidth: CGFloat = 420
    static let tabWidths = [2, 4]
    /// Markdown reading column (px): 840 · 1000 · 1200 (default).
    static let readingWidths = [840, 1000, 1200]
    static let defaultReadingWidth = 1200

    @ObservationIgnored private let defaults = UserDefaults.standard

    // MARK: Window state

    var sidebarWidth: CGFloat { didSet { defaults.set(Double(sidebarWidth), forKey: "sidebarWidth") } }
    var sidebarVisible: Bool { didSet { defaults.set(sidebarVisible, forKey: "sidebarVisible") } }
    var inspectorVisible: Bool { didSet { defaults.set(inspectorVisible, forKey: "inspectorVisible") } }
    /// v6 「新建文件」 folder (kept for the generic new-file sheet).
    var newFileDirectory: URL { didSet { defaults.set(newFileDirectory.path, forKey: "newFileDirectory") } }

    // MARK: 通用

    var language: AppLanguage {
        didSet {
            defaults.set(language.rawValue, forKey: L10n.defaultsKey)
            L10n.language = language
            BoardController.prefsDidChange()
            MarkdownEditorStore.shared.languageDidChange()
        }
    }
    var launchBehavior: LaunchBehavior { didSet { put(launchBehavior, "launchBehavior") } }
    var restoreSession: Bool { didSet { defaults.set(restoreSession, forKey: "restoreSession") } }
    var defaultNewType: NewItemType { didSet { put(defaultNewType, "defaultNewType") } }
    var askNameOnCreate: Bool { didSet { defaults.set(askNameOnCreate, forKey: "askNameOnCreate") } }
    var newItemLocation: NewItemLocation { didSet { put(newItemLocation, "newItemLocation") } }
    var externalDrop: ExternalDropMode { didSet { put(externalDrop, "externalDrop") } }

    // MARK: 外观与主题

    var appearance: AppearanceMode {
        didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() }
    }
    var appIcon: KingIcon {
        didSet {
            defaults.set(appIcon.rawValue, forKey: "appIcon")
            NSApp.applicationIconImage = appIcon.image()
        }
    }
    var theme: ThemeKey {
        didSet { defaults.set(theme.rawValue, forKey: "theme"); ThemeService.shared.publish() }
    }
    var windowMaterial: WindowMaterial { didSet { put(windowMaterial, "windowMaterial") } }
    var cardSize: CardSize { didSet { put(cardSize, "cardSize") } }
    var cardStyle: CardStyle { didSet { put(cardStyle, "cardStyle") } }
    var folderThumbnails: Bool { didSet { defaults.set(folderThumbnails, forKey: "folderThumbnails") } }
    var interfaceFontSize: InterfaceFontSize { didSet { put(interfaceFontSize, "interfaceFontSize") } }
    /// The little mascot next to 「King」 in the sidebar header (spec 15).
    var brandMascot: Bool { didSet { defaults.set(brandMascot, forKey: "brandMascot") } }

    // MARK: 文库

    /// Library root. Changed only through the relocation dialog (move or switch).
    var libraryPath: String { didSet { defaults.set(libraryPath, forKey: "libraryPath") } }
    var showHiddenFiles: Bool { didSet { defaults.set(showHiddenFiles, forKey: "showHiddenFiles") } }
    var deleteMode: DeleteMode { didSet { put(deleteMode, "deleteMode") } }
    var trashPurge: TrashPurge { didSet { put(trashPurge, "trashPurge") } }

    // MARK: 项目

    var projectCopyDestination: NewItemLocation { didSet { put(projectCopyDestination, "projectCopyDestination") } }
    var projectFollowGitignore: Bool { didSet { defaults.set(projectFollowGitignore, forKey: "projectFollowGitignore") } }
    /// Extra ignored folder names, comma separated.
    var projectIgnoredNames: String { didSet { defaults.set(projectIgnoredNames, forKey: "projectIgnoredNames") } }

    // MARK: 阅读

    var readingWidth: Int { didSet { defaults.set(readingWidth, forKey: "readingWidth") } }
    /// 「全屏时显示大纲」: initial state of the outline panel in focus mode.
    var outlineVisibleInReader: Bool { didSet { defaults.set(outlineVisibleInReader, forKey: "outlineVisibleInReader") } }
    /// 「全屏查看」 also puts the window into macOS full screen (off: hide panels inside the window only).
    var focusUsesNativeFullScreen: Bool { didSet { defaults.set(focusUsesNativeFullScreen, forKey: "focusUsesNativeFullScreen") } }
    var markdownEditMode: MarkdownEditMode { didSet { put(markdownEditMode, "markdownEditMode") } }
    var autosaveDrafts: Bool { didSet { defaults.set(autosaveDrafts, forKey: "autosaveDrafts") } }
    var formatJSONOnView: Bool { didSet { defaults.set(formatJSONOnView, forKey: "formatJSONOnView") } }
    var textEncoding: TextEncodingChoice { didSet { put(textEncoding, "textEncoding") } }
    var codeTabWidth: Int { didSet { defaults.set(codeTabWidth, forKey: "codeTabWidth") } }

    // MARK: 画板

    // Grid, mind map layout and edge style are pushed to open boards (`board.prefs`); the drop mode is read per drop.
    var boardGrid: BoardGrid { didSet { put(boardGrid, "boardGrid"); BoardController.prefsDidChange() } }
    var boardDrop: BoardDropMode { didSet { put(boardDrop, "boardDrop") } }
    var boardProjectRef: BoardProjectRef { didSet { put(boardProjectRef, "boardProjectRef") } }
    var mindmapLayout: MindmapLayout { didSet { put(mindmapLayout, "mindmapLayout"); BoardController.prefsDidChange() } }
    var edgeStyle: EdgeStyle { didSet { put(edgeStyle, "edgeStyle"); BoardController.prefsDidChange() } }

    static var defaultNewFileDirectory: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/FileOne", isDirectory: true)
    }

    var libraryURL: URL { URL(fileURLWithPath: libraryPath, isDirectory: true) }

    private init() {
        let d = UserDefaults.standard
        func get<T: SettingOption>(_ key: String, _ fallback: T) -> T { T(rawValue: d.string(forKey: key) ?? "") ?? fallback }
        func bool(_ key: String, _ fallback: Bool) -> Bool { d.object(forKey: key) as? Bool ?? fallback }
        func int(_ key: String, _ fallback: Int) -> Int { d.object(forKey: key) as? Int ?? fallback }

        let w = d.double(forKey: "sidebarWidth")
        sidebarWidth = w > 0 ? min(max(CGFloat(w), Self.minSidebarWidth), Self.maxSidebarWidth) : Self.defaultSidebarWidth
        sidebarVisible = bool("sidebarVisible", true)
        inspectorVisible = bool("inspectorVisible", true)
        newFileDirectory = d.string(forKey: "newFileDirectory").map { URL(fileURLWithPath: $0, isDirectory: true) }
            ?? Self.defaultNewFileDirectory

        let lang = L10n.load()
        language = lang
        L10n.language = lang
        launchBehavior = get("launchBehavior", .restore)
        restoreSession = bool("restoreSession", true)
        defaultNewType = get("defaultNewType", .markdown)
        askNameOnCreate = bool("askNameOnCreate", true)
        newItemLocation = get("newItemLocation", .inbox)
        externalDrop = get("externalDrop", .copy)

        appearance = AppearanceMode(rawValue: d.string(forKey: "appearance") ?? "") ?? .system
        appIcon = KingIcon(rawValue: d.string(forKey: "appIcon") ?? "") ?? .ink
        theme = ThemeKey(rawValue: d.string(forKey: "theme") ?? "") ?? .paper
        windowMaterial = get("windowMaterial", .solid)
        cardSize = get("cardSize", .small)
        cardStyle = get("cardStyle", .paper)
        folderThumbnails = bool("folderThumbnails", true)
        interfaceFontSize = get("interfaceFontSize", .standard)
        brandMascot = bool("brandMascot", true)

        libraryPath = d.string(forKey: "libraryPath") ?? KingDirectories.defaultLibraryRoot.path
        showHiddenFiles = bool("showHiddenFiles", false)
        deleteMode = get("deleteMode", .king)
        trashPurge = get("trashPurge", .days30)

        projectCopyDestination = get("projectCopyDestination", .inbox)
        projectFollowGitignore = bool("projectFollowGitignore", true)
        projectIgnoredNames = d.string(forKey: "projectIgnoredNames") ?? IgnoreRules.defaultNames.sorted().joined(separator: ", ")

        let rw = int("readingWidth", Self.defaultReadingWidth)
        readingWidth = Self.readingWidths.contains(rw) ? rw : Self.defaultReadingWidth
        outlineVisibleInReader = bool("outlineVisibleInReader", true)
        focusUsesNativeFullScreen = bool("focusUsesNativeFullScreen", true)
        markdownEditMode = get("markdownEditMode", .wysiwyg)
        autosaveDrafts = bool("autosaveDrafts", true)
        formatJSONOnView = bool("formatJSONOnView", true)
        textEncoding = get("textEncoding", .auto)
        let tab = int("codeTabWidth", 2)
        codeTabWidth = Self.tabWidths.contains(tab) ? tab : 4

        boardGrid = get("boardGrid", .dots)
        boardDrop = get("boardDrop", .attachments)
        boardProjectRef = get("boardProjectRef", .reference)
        mindmapLayout = get("mindmapLayout", .right)
        edgeStyle = get("edgeStyle", .curve)
    }

    private func put<T: SettingOption>(_ value: T, _ key: String) { defaults.set(value.rawValue, forKey: key) }

    func applyAppearance() {
        NSApp.appearance = appearance.nsAppearance
    }

    /// Whether the app currently shows dark, resolving `.system`.
    var isEffectivelyDark: Bool {
        switch appearance {
        case .dark: return true
        case .light: return false
        case .system: return ThemeService.shared.isDark
        }
    }

    /// Sidebar footer switch: flips between light and dark and stores the explicit choice.
    func toggleLightDark() {
        appearance = isEffectivelyDark ? .light : .dark
    }

    /// Abbreviates the home directory as `~` for display.
    static func displayPath(_ url: URL) -> String {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let p = url.path
        if p == home { return "~" }
        if p.hasPrefix(home + "/") { return "~" + p.dropFirst(home.count) }
        return p
    }
}

extension InterfaceFontSize {
    /// Multiplier for fixed-size UI fonts (spec 08 §2 「界面字号」).
    var scale: CGFloat {
        switch self {
        case .small: return 0.92
        case .standard: return 1
        case .large: return 1.12
        }
    }
}

extension Font {
    /// System font scaled by 「界面字号」. Reading the setting inside `body` keeps views in sync with it.
    @MainActor static func ui(size: CGFloat, weight: Font.Weight? = nil, design: Font.Design? = nil) -> Font {
        .system(size: size * AppSettings.shared.interfaceFontSize.scale, weight: weight, design: design)
    }
}
