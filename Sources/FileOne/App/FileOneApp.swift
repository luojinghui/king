import SwiftUI
import AppKit
import FileOneCore
import KingServices

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated { AppDiagnostics.start() }
        // SwiftPM executables launched outside a bundle still need a regular Dock presence.
        NSApp.setActivationPolicy(.regular)
        UserDefaults.standard.set(false, forKey: "NSFullScreenMenuItemEverywhere")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppSettings.shared.applyAppearance()
            NSApp.applicationIconImage = AppSettings.shared.appIcon.image()
            AppUpdater.shared.start()
            AIAssistant.shared.warmUpAfterLaunch()
        }
        NSApp.activate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        MainActor.assumeIsolated {
            for url in urls where url.isFileURL { Workspace.shared.open(url) }
        }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        MainActor.assumeIsolated {
            let ws = Workspace.shared
            let ai = AIAssistant.shared
            let running = ai.busyConversations.count
            if running > 0, !Dialogs.confirm(L("\(running) AI tasks are still running", zh: "\(running) 个 AI 任务还在执行"), info: L("Quitting will interrupt them. You can continue later in Agents.", zh: "退出会中断它们，之后可以在 Agents 中继续。"), ok: L("Quit", zh: "退出")) {
                return .terminateCancel
            }
            guard ws.confirmCloseAll() else { return .terminateCancel }
            ai.interruptAllForQuit()
            ws.saveSession()
            return .terminateNow
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { AppDiagnostics.stop() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

@main
struct FileOneApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    private let workspace = Workspace.shared
    private let settings = AppSettings.shared

    var body: some Scene {
        Window("King", id: "main") {
            ShellView(workspace: workspace, settings: settings)
                .frame(minWidth: 520, minHeight: 380)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(WindowAccessor.WindowPlacement.defaultSize)
        // King restores its last location itself; always present the main window at launch.
        .defaultLaunchBehavior(.presented)
        .restorationBehavior(.disabled)
        .commands { FileOneCommands(workspace: workspace, settings: settings) }

        Settings {
            SettingsView(settings: settings)
        }
    }
}

struct FileOneCommands: Commands {
    let workspace: Workspace
    @Bindable var settings: AppSettings

    private var active: DocumentSession? { workspace.active }

    var body: some Commands {
        let _ = settings.language
        CommandGroup(replacing: .appInfo) {
            Button("About King") { AboutPanel.show() }
            Button(L("Check for Updates…", zh: "检查更新…")) { AppUpdater.shared.checkForUpdates() }
                .disabled(AppUpdater.shared.isAvailable && !AppUpdater.shared.canCheckForUpdates)
        }
        CommandGroup(after: .help) {
            Button(L("Export Diagnostics…", zh: "导出诊断日志…")) { AppDiagnostics.exportWithPanel() }
            Button(L("Send Diagnostics…", zh: "发送诊断日志…")) { AppDiagnostics.sendWithPrompt() }
            Button(L("Open Log Folder", zh: "打开日志文件夹")) { AppDiagnostics.revealLogFolder() }
        }
        CommandGroup(replacing: .newItem) {
            Button(L("New Document…", zh: "新建文档…")) { workspace.newItem(.document, in: workspace.newItemFolder) }
                .keyboardShortcut("n")
            Button(L("New MD Document", zh: "新建 MD 文档")) { workspace.newDocumentNow(.markdown, in: workspace.newItemFolder) }
                .keyboardShortcut("n", modifiers: [.command, .option])
            Button(L("New Folder", zh: "新建文件夹")) { workspace.newItem(.folder, in: workspace.newItemFolder) }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Divider()
            Button(L("Open…", zh: "打开…")) { workspace.showOpenPanel() }
                .keyboardShortcut("o")
            Button(L("Quick Open…", zh: "快速打开…")) { workspace.showQuickOpen = true }
                .keyboardShortcut("k")
            Button(L("Add Project…", zh: "添加项目…")) { workspace.addProjectWithPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
            Button(L("New Browse Page", zh: "新建浏览页")) { workspace.newBrowsePage() }
                .keyboardShortcut("t")
        }
        CommandGroup(replacing: .saveItem) {
            Button(L("Close", zh: "关闭")) { workspace.closeCurrent() }
                .keyboardShortcut("w")
            Button(L("Close Window", zh: "关闭窗口")) { workspace.closeWindow() }
                .keyboardShortcut("w", modifiers: [.command, .shift])
            Button(active?.mediaEditor == nil ? L("Save", zh: "保存") : L("Save…", zh: "保存…")) {
                if let s = active, s.mediaEditor != nil { workspace.requestMediaSave(s) } else { workspace.save() }
            }
                .keyboardShortcut("s")
                .disabled(!(active?.isEditing ?? false) && active?.mediaEditor == nil)
            Button(L("Save As…", zh: "另存为…")) { if let s = active { workspace.saveAs(s) } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!(active?.canEdit ?? false) && active?.mediaEditor == nil)
            Button(L("Export as PDF…", zh: "导出为 PDF…")) { if let url = workspace.commandTarget { workspace.exportPDF(url) } }
                .disabled(!(workspace.commandTarget.map(MarkdownPDFExporter.canExport) ?? false))
            Divider()
            Button(L("Rename…", zh: "重命名…")) { workspace.renameTarget = workspace.commandTarget }
                .disabled(workspace.commandTarget == nil)
            Button(L("Move to Trash", zh: "移到废纸篓")) { if let url = workspace.commandTarget { workspace.moveToTrash(url) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(workspace.commandTarget == nil)
            Divider()
            Button(L("Copy Path", zh: "复制路径")) { if let url = workspace.commandTarget { FileService.copyPath(url) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(workspace.commandTarget == nil)
            Button(L("Show in Finder", zh: "在 Finder 中显示")) { if let url = workspace.commandTarget { FileService.revealInFinder(url) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(workspace.commandTarget == nil)
        }
        CommandGroup(replacing: .textEditing) {
            Button(L("Find…", zh: "查找…")) { workspace.openFind() }
                .keyboardShortcut("f")
            Button(L("Search in Project…", zh: "在项目中搜索…")) { workspace.openProjectSearch() }
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .disabled(!workspace.canSearchProject)
            Button(L("Find Next", zh: "查找下一个")) { workspace.find.next() }
                .keyboardShortcut("g")
            Button(L("Find Previous", zh: "查找上一个")) { workspace.find.previous() }
                .keyboardShortcut("g", modifiers: [.command, .shift])
            Divider()
            Button(editTitle) { workspace.toggleEditing() }
                .keyboardShortcut("e")
                .disabled(!(active?.canEdit ?? false || active?.canEditMedia ?? false) || active?.isLive == true)
            Button(L("Finish Editing", zh: "完成编辑")) { workspace.completeEditing() }
                .keyboardShortcut(.return, modifiers: .command)
                .disabled(!(active?.isManualEditing ?? false) && active?.mediaEditor == nil)
            Button(L("Format JSON", zh: "格式化 JSON")) { active?.formatJSONDraft() }
                .keyboardShortcut("f", modifiers: [.shift, .option])
                .disabled(!(active?.kind == .json && active?.isEditing == true))
        }
        CommandGroup(replacing: .sidebar) {
            Button(settings.sidebarVisible ? L("Hide Sidebar", zh: "隐藏左栏") : L("Show Sidebar", zh: "显示左栏")) { workspace.toggleSidebar() }
                .keyboardShortcut("\\", modifiers: .command)
            Button(settings.inspectorVisible ? L("Hide Inspector", zh: "隐藏检查器") : L("Show Inspector", zh: "显示检查器")) { workspace.toggleInspector() }
                .keyboardShortcut("i", modifiers: [.command, .option])
            Divider()
            Button(workspace.isFocusMode ? L("Exit Full Screen", zh: "退出全屏查看") : L("Full Screen", zh: "全屏查看")) { workspace.toggleFocusMode() }
                .keyboardShortcut("f", modifiers: [.command, .control])
                .disabled(!workspace.canEnterFocusMode && !workspace.isFocusMode)
            Button(AIAssistant.shared.isOpen ? L("Hide AI Assistant", zh: "收起 AI 助手") : L("AI Assistant", zh: "AI 助手")) { AIAssistant.shared.toggle() }
                .keyboardShortcut("j")
            Button(L("New AI Chat", zh: "新建 AI 对话")) { workspace.go(.agent(nil)) }
                .keyboardShortcut("j", modifiers: [.command, .shift])
            Button("Agents") { workspace.go(.agents) }
                .keyboardShortcut("j", modifiers: [.command, .option])
            Divider()
            Button(L("Actual Size", zh: "实际大小")) { workspace.setZoom(1) }
                .keyboardShortcut("0")
            Button(L("Zoom In", zh: "放大")) { workspace.stepZoom(0.1) }
                .keyboardShortcut("+")
            Button(L("Zoom Out", zh: "缩小")) { workspace.stepZoom(-0.1) }
                .keyboardShortcut("-")
            Divider()
        }
        CommandMenu(L("Go", zh: "前往")) {
            Button(L("Back", zh: "后退")) { workspace.goBackInContext() }
                .keyboardShortcut("[")
                .disabled(!workspace.canGoBackInContext)
            Button(L("Forward", zh: "前进")) { workspace.goForwardInContext() }
                .keyboardShortcut("]")
                .disabled(!workspace.canGoForwardInContext)
            Divider()
            Button(L("Open URL…", zh: "打开网址…")) { workspace.currentBrowsePage?.focusAddress() }
                .keyboardShortcut("l")
                .disabled(workspace.currentBrowsePage == nil)
            Button(L("Reload Page", zh: "重新加载网页")) { workspace.currentBrowsePage?.reload() }
                .keyboardShortcut("r")
                .disabled(workspace.currentBrowsePage?.isBlank ?? true)
            Divider()
            Button(L("Space", zh: "空间")) { workspace.go(.folder(workspace.libraryRoot.rootURL)) }
            ForEach(SmartView.allCases, id: \.self) { view in
                Button(view.title) { workspace.go(.smart(view)) }
            }
        }
    }

    private var editTitle: String {
        if active?.mediaEditor != nil { return L("Cancel Editing", zh: "取消编辑") }
        guard let s = active, s.isManualEditing else { return L("Edit", zh: "编辑") }
        return s.editsInPlace ? L("Finish Editing", zh: "完成编辑") : L("Cancel Editing", zh: "取消编辑")
    }
}

/// Standard About panel with author credits.
enum AboutPanel {
    static let author = "Jinghui Luo"
    static let email = "kingjing424@gmail.com"

    @MainActor
    static func show() {
        let center = NSMutableParagraphStyle()
        center.alignment = .center
        let base: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(ofSize: 11),
            .foregroundColor: NSColor.secondaryLabelColor,
            .paragraphStyle: center,
        ]
        let credits = NSMutableAttributedString(string: "Author: \(author)\n", attributes: base)
        var link = base
        link[.link] = URL(string: "mailto:\(email)")
        credits.append(NSAttributedString(string: email, attributes: link))
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationIcon: NSApp.applicationIconImage ?? AppSettings.shared.appIcon.image(),
            .credits: credits,
            .applicationName: "King",
        ])
        NSApp.activate()
    }
}
