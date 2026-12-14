import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        // SwiftPM executables launched outside a bundle still need a regular Dock presence.
        NSApp.setActivationPolicy(.regular)
        UserDefaults.standard.set(false, forKey: "NSFullScreenMenuItemEverywhere")
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            AppSettings.shared.applyAppearance()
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
            guard ws.confirmCloseAll() else { return .terminateCancel }
            ws.saveSession()
            return .terminateNow
        }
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
            WorkspaceView(workspace: workspace, settings: settings)
                .frame(minWidth: 520, minHeight: 380)
        }
        .windowStyle(.hiddenTitleBar)
        .defaultSize(WindowAccessor.WindowPlacement.defaultSize)
        // FileOne restores tabs itself; always present the main window at launch.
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

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About King") { AboutPanel.show() }
        }
        CommandGroup(replacing: .newItem) {
            Button("New File…") { workspace.showNewFile = true }
                .keyboardShortcut("n")
            Button("Open…") { workspace.showOpenPanel() }
                .keyboardShortcut("o")
            Button("Add Project…") { workspace.addProjectWithPanel() }
                .keyboardShortcut("o", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .saveItem) {
            Button("Close Tab") { workspace.closeActiveTabOrWindow() }
                .keyboardShortcut("w")
            Button("Save") { workspace.save() }
                .keyboardShortcut("s")
                .disabled(!(workspace.active?.isEditing ?? false))
            Button("Save As…") { if let s = workspace.active { workspace.saveAs(s) } }
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(!(workspace.active?.canEdit ?? false))
            Divider()
            Button("Rename…") { workspace.renameTarget = workspace.active?.url }
                .disabled(workspace.active == nil)
            Button("Move to Trash") { if let url = workspace.active?.url { workspace.moveToTrash(url) } }
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(workspace.active == nil)
            Divider()
            Button("Copy Path") { if let url = workspace.active?.url { FileService.copyPath(url) } }
                .keyboardShortcut("c", modifiers: [.command, .option])
                .disabled(workspace.active == nil)
            Button("Show in Finder") { if let url = workspace.active?.url { FileService.revealInFinder(url) } }
                .keyboardShortcut("r", modifiers: [.command, .shift])
                .disabled(workspace.active == nil)
        }
        CommandGroup(after: .textEditing) {
            Divider()
            Button(workspace.active?.isManualEditing == true
                   ? (workspace.active?.editsInPlace == true ? "Done Editing" : "Cancel Editing") : "Edit") {
                workspace.toggleEditing()
            }
            .keyboardShortcut("e")
            .disabled(!(workspace.active?.canEdit ?? false) || workspace.active?.isLive == true)
            Button("Format JSON") { workspace.active?.formatJSONDraft() }
                .disabled(!(workspace.active?.kind == .json && workspace.active?.isEditing == true))
        }
        CommandGroup(replacing: .sidebar) {
            Button(settings.sidebarVisible ? "Hide Sidebar" : "Show Sidebar") {
                if workspace.sidebarTemporarilyShown { workspace.sidebarTemporarilyShown = false }
                else { settings.sidebarVisible.toggle() }
            }
            .keyboardShortcut("s", modifiers: [.command, .control])
            Button(workspace.filesVisible ? "Hide Files" : "Show Files") { workspace.filesVisible.toggle() }
                .keyboardShortcut("f", modifiers: [.command, .control])
            Button(settings.outlineVisible ? "Hide Outline" : "Show Outline") { settings.outlineVisible.toggle() }
                .keyboardShortcut("o", modifiers: [.command, .control])
            Divider()
            Button(workspace.isReading ? "Exit Full Screen Reading" : "Full Screen Reading") {
                if workspace.isReading { workspace.exitReading() } else { workspace.enterReading() }
            }
            .keyboardShortcut("r", modifiers: [.command, .control])
            .disabled(workspace.active == nil)
            Divider()
            Button("Actual Size") { workspace.setZoom(1) }
                .keyboardShortcut("0")
            Button("Zoom In") { workspace.stepZoom(0.1) }
                .keyboardShortcut("+")
            Button("Zoom Out") { workspace.stepZoom(-0.1) }
                .keyboardShortcut("-")
            Divider()
        }
        CommandMenu("Go") {
            Button("Back") { workspace.goBack() }
                .keyboardShortcut("[")
                .disabled(!workspace.canGoBack)
            Button("Forward") { workspace.goForward() }
                .keyboardShortcut("]")
                .disabled(!workspace.canGoForward)
            Divider()
            Button("Next Tab") { workspace.selectNextTab(1) }
                .keyboardShortcut("]", modifiers: [.command, .shift])
            Button("Previous Tab") { workspace.selectNextTab(-1) }
                .keyboardShortcut("[", modifiers: [.command, .shift])
        }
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
            .credits: credits,
            .applicationName: "King",
        ])
        NSApp.activate()
    }
}
