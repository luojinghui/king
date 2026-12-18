import Foundation
import Darwin

/// Records what the system crash report can't: uncaught Objective-C exceptions (with reason) and a
/// backtrace for fatal signals, plus whether the previous session ended without a normal quit.
/// After writing, the default handler is restored and the signal re-raised, so macOS still writes
/// its own report to `~/Library/Logs/DiagnosticReports/King-*.ips`.
public enum CrashCapture {
    public static var crashLogURL: URL { KingLog.standardDirectory.appendingPathComponent("crash.log") }
    static var markerURL: URL { KingLog.standardDirectory.appendingPathComponent("session.running") }

    /// Info about a session that ended without `markCleanExit()`.
    public struct UncleanExit: Sendable {
        public var previous: String
    }

    /// Call once, as early as possible. Returns the previous session if it did not quit normally.
    @discardableResult
    public static func install(sessionInfo: String) -> UncleanExit? {
        let fm = FileManager.default
        try? fm.createDirectory(at: KingLog.standardDirectory, withIntermediateDirectories: true)

        var unclean: UncleanExit?
        if let prev = try? String(contentsOf: markerURL, encoding: .utf8) {
            unclean = UncleanExit(previous: prev.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        let stamp = ISO8601DateFormatter().string(from: Date())
        try? "pid \(getpid()) · started \(stamp) · \(sessionInfo)\n".write(to: markerURL, atomically: true, encoding: .utf8)

        crashFD = Darwin.open(crashLogURL.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        crashFrames = .allocate(capacity: crashFrameCapacity)
        installAltStack()
        NSSetUncaughtExceptionHandler { exception in
            let lines = [
                "",
                "=== Uncaught exception \(Date()) ===",
                "name: \(exception.name.rawValue)",
                "reason: \(exception.reason ?? "-")",
                "userInfo: \(exception.userInfo.map { "\($0)" } ?? "-")",
                "stack:",
            ] + exception.callStackSymbols
            KingLog.error("crash", "uncaught exception \(exception.name.rawValue): \(exception.reason ?? "-")")
            if crashFD >= 0 {
                let text = lines.joined(separator: "\n") + "\n"
                text.withCString { _ = Darwin.write(crashFD, $0, strlen($0)) }
            }
        }
        for sig in fatalSignals {
            var action = sigaction()
            action.__sigaction_u.__sa_handler = crashSignalHandler
            action.sa_flags = SA_ONSTACK
            sigemptyset(&action.sa_mask)
            sigaction(sig, &action, nil)
        }
        return unclean
    }

    /// Call from `applicationWillTerminate`.
    public static func markCleanExit() {
        try? FileManager.default.removeItem(at: markerURL)
    }

    static let fatalSignals: [Int32] = [SIGABRT, SIGSEGV, SIGBUS, SIGILL, SIGTRAP, SIGFPE]

    /// A dedicated stack so a stack overflow can still be reported.
    private static func installAltStack() {
        let size = Int(SIGSTKSZ) * 4
        guard let mem = malloc(size) else { return }
        var ss = stack_t(ss_sp: mem, ss_size: size, ss_flags: 0)
        sigaltstack(&ss, nil)
    }
}

/// File descriptor for `crash.log`, opened before any crash so the handler only uses async-signal-safe calls.
nonisolated(unsafe) private var crashFD: Int32 = -1
/// Preallocated backtrace buffer: the handler must not call malloc.
nonisolated(unsafe) private var crashFrames: UnsafeMutablePointer<UnsafeMutableRawPointer?>?
private let crashFrameCapacity = 128

private func crashSignalHandler(_ sig: Int32) {
    if crashFD >= 0 {
        writeRaw("\n=== Fatal signal ")
        writeNumber(Int(sig))
        writeRaw(" (")
        writeRaw(signalName(sig))
        writeRaw(") at unix time ")
        writeNumber(time(nil))
        writeRaw(" ===\n")
        if let frames = crashFrames {
            let n = backtrace(frames, Int32(crashFrameCapacity))
            backtrace_symbols_fd(frames, n, crashFD)
        }
    }
    // Hand over to the default action so macOS writes its crash report.
    signal(sig, SIG_DFL)
    raise(sig)
}

private func writeRaw(_ s: StaticString) {
    _ = Darwin.write(crashFD, s.utf8Start, s.utf8CodeUnitCount)
}

private func writeNumber(_ value: Int) {
    withUnsafeTemporaryAllocation(of: UInt8.self, capacity: 24) { buf in
        var v = value < 0 ? -value : value
        var i = buf.count
        repeat { i -= 1; buf[i] = UInt8(48 + v % 10); v /= 10 } while v > 0 && i > 0
        _ = Darwin.write(crashFD, buf.baseAddress! + i, buf.count - i)
    }
}

private func signalName(_ sig: Int32) -> StaticString {
    switch sig {
    case SIGABRT: return "SIGABRT"
    case SIGSEGV: return "SIGSEGV"
    case SIGBUS: return "SIGBUS"
    case SIGILL: return "SIGILL"
    case SIGTRAP: return "SIGTRAP"
    case SIGFPE: return "SIGFPE"
    default: return "?"
    }
}
