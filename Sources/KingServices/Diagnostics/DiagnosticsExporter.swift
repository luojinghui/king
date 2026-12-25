import Foundation
import Darwin
import FileOneCore

/// Builds a zip with everything needed to analyse a crash: King's run logs, crash.log,
/// macOS crash reports for King, recent unified-log lines and a system summary.
public struct DiagnosticsExporter: Sendable {
    /// Crash reports older than this are skipped.
    public var crashReportMaxAge: TimeInterval = 30 * 86_400
    /// How far back to pull from the unified log.
    public var unifiedLogWindow = "6h"
    /// Process names whose crash reports belong to King (bundle exe and `swift run` builds).
    public var processNames = ["King", "FileOne"]
    /// Extra files to include, e.g. `settings.plist`.
    public var extraFiles: [String: Data] = [:]
    /// Free-form lines added to `system.txt` (app version, project count…).
    public var appInfo: [String] = []

    public init() {}

    /// Writes the archive to `destination` (overwriting). Runs blocking work; call off the main thread.
    public func export(to destination: URL) throws {
        let fm = FileManager.default
        KingLog.shared.flush()
        let staging = fm.temporaryDirectory.appendingPathComponent("king-diag-\(UUID().uuidString)", isDirectory: true)
        let root = staging.appendingPathComponent(destination.deletingPathExtension().lastPathComponent, isDirectory: true)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: staging) }

        // 1. King's own logs.
        let logs = root.appendingPathComponent("logs", isDirectory: true)
        try fm.createDirectory(at: logs, withIntermediateDirectories: true)
        if let items = try? fm.contentsOfDirectory(at: KingLog.standardDirectory, includingPropertiesForKeys: nil) {
            for item in items { try? fm.copyItem(at: item, to: logs.appendingPathComponent(item.lastPathComponent)) }
        }

        // 2. macOS crash / hang reports.
        let reports = root.appendingPathComponent("crash-reports", isDirectory: true)
        try fm.createDirectory(at: reports, withIntermediateDirectories: true)
        var copied = 0
        for item in crashReports() {
            if (try? fm.copyItem(at: item, to: reports.appendingPathComponent(item.lastPathComponent))) != nil { copied += 1 }
        }

        // 3. Unified log (includes WebKit / AppKit messages from the King process).
        // King's own lines plus errors/faults (system frameworks are very chatty at default level).
        let processes = processNames.map { "process == \"\($0)\"" }.joined(separator: " OR ")
        let predicate = "(\(processes)) AND (subsystem == \"com.xylink.fileone\" OR messageType == error OR messageType == fault)"
        let unified = Self.run("/usr/bin/log", ["show", "--last", unifiedLogWindow, "--style", "compact", "--info",
                                                "--predicate", predicate], timeout: 60)
        try unified.write(to: root.appendingPathComponent("unified-log.txt"))

        // 4. System summary.
        var lines = [L("# King diagnostics", zh: "# King 诊断信息"), L("Exported at: \(Date())", zh: "导出时间: \(Date())"), ""] + appInfo + [""] + systemInfo()
        lines.append(L("macOS crash reports: \(copied)", zh: "macOS 崩溃报告: \(copied) 份"))
        try lines.joined(separator: "\n").write(to: root.appendingPathComponent("system.txt"), atomically: true, encoding: .utf8)

        for (name, data) in extraFiles { try data.write(to: root.appendingPathComponent(name)) }

        // 5. Zip.
        try? fm.removeItem(at: destination)
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--norsrc", "--keepParent", root.path, destination.path]
        try ditto.run()
        ditto.waitUntilExit()
        guard ditto.terminationStatus == 0 else {
            throw NSError(domain: "King.Diagnostics", code: Int(ditto.terminationStatus),
                          userInfo: [NSLocalizedDescriptionKey: L("Compression failed (ditto exit code \(ditto.terminationStatus))", zh: "压缩失败（ditto 退出码 \(ditto.terminationStatus)）")])
        }
    }

    /// King's crash, hang and resource reports in `~/Library/Logs/DiagnosticReports` (and `Retired`).
    public func crashReports() -> [URL] {
        let fm = FileManager.default
        let base = fm.urls(for: .libraryDirectory, in: .userDomainMask)[0].appendingPathComponent("Logs/DiagnosticReports")
        let cutoff = Date().addingTimeInterval(-crashReportMaxAge)
        var out: [URL] = []
        for dir in [base, base.appendingPathComponent("Retired")] {
            guard let items = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.contentModificationDateKey]) else { continue }
            for item in items where processNames.contains(where: { item.lastPathComponent.hasPrefix($0 + "-") || item.lastPathComponent.hasPrefix($0 + "_") }) {
                let date = (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                if date >= cutoff { out.append(item) }
            }
        }
        return out
    }

    public func systemInfo() -> [String] {
        let info = ProcessInfo.processInfo
        var lines = [
            "macOS: \(info.operatingSystemVersionString)",
            L("Model: \(Self.sysctl("hw.model") ?? "-")", zh: "机型: \(Self.sysctl("hw.model") ?? "-")"),
            "CPU: \(Self.sysctl("machdep.cpu.brand_string") ?? "-")",
            L("Architecture: \(Self.machine())\(Self.isTranslated ? " (Rosetta)" : "")", zh: "架构: \(Self.machine())\(Self.isTranslated ? "（Rosetta 转译运行）" : "")"),
            L("Cores: \(info.processorCount) (active \(info.activeProcessorCount))", zh: "核心数: \(info.processorCount)（活跃 \(info.activeProcessorCount)）"),
            L("Memory: \(ByteCountFormatter.string(fromByteCount: Int64(info.physicalMemory), countStyle: .memory))", zh: "内存: \(ByteCountFormatter.string(fromByteCount: Int64(info.physicalMemory), countStyle: .memory))"),
            L("Thermal state: \(info.thermalState.rawValue)  Low Power Mode: \(info.isLowPowerModeEnabled)", zh: "热状态: \(info.thermalState.rawValue)  低电量模式: \(info.isLowPowerModeEnabled)"),
            L("System uptime: \(Int(info.systemUptime / 3600)) hours", zh: "系统运行时间: \(Int(info.systemUptime / 3600)) 小时"),
            L("Language/Region: \(Locale.preferredLanguages.prefix(3).joined(separator: ", ")) / \(Locale.current.identifier)", zh: "语言/地区: \(Locale.preferredLanguages.prefix(3).joined(separator: ", ")) / \(Locale.current.identifier)"),
        ]
        if let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory()),
           let free = attrs[.systemFreeSize] as? Int64 {
            lines.append(L("Free space on home disk: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))", zh: "主目录所在磁盘剩余: \(ByteCountFormatter.string(fromByteCount: free, countStyle: .file))"))
        }
        let git = Self.run("/usr/bin/xcode-select", ["-p"], timeout: 5)
        lines.append("xcode-select -p: \(String(decoding: git, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))")
        return lines
    }

    // MARK: Helpers

    static func sysctl(_ name: String) -> String? {
        var size = 0
        guard sysctlbyname(name, nil, &size, nil, 0) == 0, size > 0 else { return nil }
        var buf = [CChar](repeating: 0, count: size)
        guard sysctlbyname(name, &buf, &size, nil, 0) == 0 else { return nil }
        return String(cString: buf)
    }

    static var isTranslated: Bool {
        var v: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("sysctl.proc_translated", &v, &size, nil, 0) == 0 && v == 1
    }

    public static func machine() -> String {
        var u = utsname()
        uname(&u)
        return withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix(while: { $0 != 0 }), as: UTF8.self) }
    }

    /// Runs a tool and returns stdout+stderr; never throws (failures end up in the text).
    static func run(_ path: String, _ args: [String], timeout: TimeInterval) -> Data {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("king-diag-\(UUID().uuidString).txt")
        FileManager.default.createFile(atPath: tmp.path, contents: nil)
        defer { try? FileManager.default.removeItem(at: tmp) }
        guard let out = try? FileHandle(forWritingTo: tmp) else { return Data() }
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        do { try p.run() } catch { return Data(L("Couldn’t run \(path): \(error.localizedDescription)\n", zh: "无法运行 \(path): \(error.localizedDescription)\n").utf8) }
        let timer = DispatchWorkItem { if p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: timer)
        p.waitUntilExit()
        timer.cancel()
        try? out.close()
        var data = (try? Data(contentsOf: tmp)) ?? Data()
        if p.terminationReason == .uncaughtSignal { data.append(Data(L("\n[Timed out after \(Int(timeout))s, output truncated]\n", zh: "\n[超时 \(Int(timeout))s，输出已截断]\n").utf8)) }
        return data
    }
}
