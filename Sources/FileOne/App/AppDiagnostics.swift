import AppKit
import KingServices
import FileOneCore

/// Wires KingLog / CrashCapture into the app lifecycle and runs the 「导出诊断日志」 flow.
@MainActor
enum AppDiagnostics {
    private static var memorySource: DispatchSourceMemoryPressure?
    static private(set) var isExporting = false

    static var version: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "dev"
    }

    /// Call from `applicationWillFinishLaunching`.
    static func start() {
        let info = ProcessInfo.processInfo
        let session = "King \(version) · macOS \(info.operatingSystemVersionString) · \(DiagnosticsExporter.machine())"
        let unclean = CrashCapture.install(sessionInfo: session)
        KingLog.info("app", "launch \(session) · pid \(info.processIdentifier) · bundle \(Bundle.main.bundlePath)")
        if let unclean {
            KingLog.warn("app", L("Last run did not exit normally (crash, force quit, or power loss): \(unclean.previous)", zh: "上次运行未正常退出（崩溃、被强制退出或断电）：\(unclean.previous)"))
        }
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            let level = source.data.contains(.critical) ? "critical" : "warning"
            KingLog.warn("memory", "memory pressure \(level) · resident \(residentMemory())")
        }
        source.resume()
        memorySource = source
    }

    /// Call from `applicationWillTerminate`.
    static func stop() {
        KingLog.info("app", "quit normally")
        KingLog.shared.flush()
        CrashCapture.markCleanExit()
    }

    static func residentMemory() -> String {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout<mach_task_basic_info>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard kr == KERN_SUCCESS else { return "-" }
        return ByteCountFormatter.string(fromByteCount: Int64(info.resident_size), countStyle: .memory)
    }

    static func revealLogFolder() {
        let dir = KingLog.standardDirectory
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        NSWorkspace.shared.open(dir)
    }

    private static func makeExporter() -> DiagnosticsExporter {
        var exporter = DiagnosticsExporter()
        let ws = Workspace.shared
        exporter.appInfo = [
            L("King version: \(version)", zh: "King 版本: \(version)"),
            "Bundle: \(Bundle.main.bundlePath)",
            L("Current resident memory: \(residentMemory())", zh: "当前常驻内存: \(residentMemory())"),
            L("Projects added: \(ws.projects.projects.count)", zh: "已添加项目: \(ws.projects.projects.count)"),
            L("Current location: \(String(describing: ws.location))", zh: "当前位置: \(String(describing: ws.location))"),
        ]
        if let id = Bundle.main.bundleIdentifier, let domain = UserDefaults.standard.persistentDomain(forName: id),
           let data = try? PropertyListSerialization.data(fromPropertyList: domain, format: .xml, options: 0) {
            exporter.extraFiles["settings.plist"] = data
        }
        if let data = try? Data(contentsOf: KingDirectories.standard.projectsFile) {
            exporter.extraFiles["projects.json"] = data
        }
        return exporter
    }

    private static var timestamp: String {
        Date().formatted(.verbatim("\(year: .defaultDigits)\(month: .twoDigits)\(day: .twoDigits)-\(hour: .twoDigits(clock: .twentyFourHour, hourCycle: .zeroBased))\(minute: .twoDigits)",
                                   timeZone: .current, calendar: .current))
    }

    /// Asks where to save, builds the zip in the background and reveals it in Finder.
    static func exportWithPanel(onStateChange: ((Bool) -> Void)? = nil) {
        guard !isExporting else { return }
        let stamp = timestamp
        let panel = NSSavePanel()
        panel.title = L("Export Diagnostics", zh: "导出诊断日志")
        panel.message = L("Includes run logs, crash reports, and system info. May contain file paths.", zh: "含运行日志、崩溃报告和系统信息，可能包含文件路径。")
        panel.nameFieldStringValue = L("King-Diagnostics-\(version)-\(stamp).zip", zh: "King-诊断-\(version)-\(stamp).zip")
        panel.allowedContentTypes = [.zip]
        panel.directoryURL = FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        guard panel.runModal() == .OK, let dest = panel.url else { return }

        let exporter = makeExporter()
        KingLog.info("diagnostics", "export to \(dest.path)")

        isExporting = true
        onStateChange?(true)
        Task.detached(priority: .userInitiated) {
            let result = Result { try exporter.export(to: dest) }
            await MainActor.run {
                isExporting = false
                onStateChange?(false)
                switch result {
                case .success:
                    NSWorkspace.shared.activateFileViewerSelecting([dest])
                case .failure(let error):
                    KingLog.error("diagnostics", "export failed: \(error.localizedDescription)")
                    Dialogs.inform(L("Failed to Export Diagnostics", zh: "导出诊断日志失败"), info: error.localizedDescription)
                }
            }
        }
    }

    // MARK: Send to 云传

    /// Packs the diagnostics, uploads them to luojh.com 云传 and shows the query code to pass on.
    static func sendWithPrompt(onStateChange: ((Bool) -> Void)? = nil) {
        guard !isExporting else { return }
        let alert = NSAlert()
        alert.messageText = L("Send Diagnostics", zh: "发送诊断日志")
        alert.informativeText = L("Logs will be uploaded to luojh.com Cloud Transfer and expire in 7 days. After sending, share the query code with the developer.\n\nLogs may contain file paths.", zh: "日志将上传到 luojh.com 云传，7 天内有效。发送后把查询码发给开发者即可。\n\n日志可能包含文件路径。")
        let editor = DescriptionEditor()
        alert.accessoryView = editor.view
        alert.addButton(withTitle: L("Send", zh: "发送"))
        alert.addButton(withTitle: L("Cancel", zh: "取消"))
        alert.window.initialFirstResponder = editor.textView
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let note = editor.textView.string.trimmingCharacters(in: .whitespacesAndNewlines)

        let exporter = makeExporter()
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("king-send-\(UUID().uuidString)", isDirectory: true)
        let zip = dir.appendingPathComponent(L("King-Diagnostics-\(version)-\(timestamp).zip", zh: "King-诊断-\(version)-\(timestamp).zip"))
        // The description comes first so it is what you see when opening the query code.
        let text = L("""

        [Issue]
        \(note.isEmpty ? "(Not provided)" : note)

        [Environment] King \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(DiagnosticsExporter.machine())

        """, zh: """
        【问题描述】
        \(note.isEmpty ? "（未填写）" : note)

        【环境】King \(version) · macOS \(ProcessInfo.processInfo.operatingSystemVersionString) · \(DiagnosticsExporter.machine())
        """)
        KingLog.info("diagnostics", "send to cloud")

        isExporting = true
        onStateChange?(true)
        Task.detached(priority: .userInitiated) {
            let result: Result<CloudShare.Result, Error>
            do {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try exporter.export(to: zip)
                result = .success(try await CloudShare().upload(file: zip, text: text))
            } catch {
                result = .failure(error)
            }
            try? FileManager.default.removeItem(at: dir)
            await MainActor.run {
                isExporting = false
                onStateChange?(false)
                switch result {
                case .success(let share):
                    KingLog.info("diagnostics", "sent, message \(share.messageId)")
                    showShared(share)
                case .failure(let error):
                    KingLog.error("diagnostics", "send failed: \(error.localizedDescription)")
                    Dialogs.inform(L("Failed to Send Diagnostics", zh: "发送诊断日志失败"), info: error.localizedDescription + L("\n\nYou can use Export… to save a zip and send it manually.", zh: "\n\n可改用「导出…」保存 zip 后手动发送。"))
                }
            }
        }
    }

    /// Multi-line description input shown in the send dialog.
    private final class DescriptionEditor {
        let view: NSView
        let textView: NSTextView

        init() {
            let width: CGFloat = 340
            let label = NSTextField(labelWithString: L("Description (optional): what you were doing, whether it always happens, etc.", zh: "问题描述（可选）：什么操作后出现、是否必现等"))
            label.font = .systemFont(ofSize: 11)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: 0, y: 112, width: width, height: 16)

            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: width, height: 106))
            scroll.hasVerticalScroller = true
            scroll.borderType = .bezelBorder
            let tv = NSTextView(frame: scroll.contentView.bounds)
            tv.autoresizingMask = [.width]
            tv.isRichText = false
            tv.allowsUndo = true
            tv.font = .systemFont(ofSize: 13)
            tv.textContainerInset = NSSize(width: 4, height: 4)
            tv.isAutomaticQuoteSubstitutionEnabled = false
            scroll.documentView = tv

            let container = NSView(frame: NSRect(x: 0, y: 0, width: width, height: 128))
            container.addSubview(label)
            container.addSubview(scroll)
            view = container
            textView = tv
        }
    }

    private static func showShared(_ share: CloudShare.Result) {
        let copyText = L("Cloud Transfer password: \(share.password)\nLink: \(share.link.absoluteString)", zh: "云传查看密码：\(share.password)\n链接：\(share.link.absoluteString)")
        let alert = NSAlert()
        alert.messageText = L("Diagnostics Sent", zh: "诊断日志已发送")
        alert.informativeText = L("Query code: \(share.password)\n\nShare the query code with the developer. Valid for 7 days.", zh: "查询码：\(share.password)\n\n把查询码发给开发者即可，7 天内有效。")
        alert.addButton(withTitle: L("Copy Query Code", zh: "复制查询码"))
        alert.addButton(withTitle: L("Done", zh: "完成"))
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(copyText, forType: .string)
        }
    }
}
