import Foundation
import os

/// App-wide run log: `~/Library/Logs/King/king.log`, rotated to `king.1.log … king.N.log`.
/// Every line is also mirrored to the unified log (subsystem `com.xylink.fileone`).
/// Writes go through a serial queue; `error` lines are written synchronously so they survive a crash.
public final class KingLog: @unchecked Sendable {
    public enum Level: String, Sendable, Comparable {
        case debug = "DEBUG", info = "INFO", warn = "WARN", error = "ERROR"
        private var rank: Int { [.debug: 0, .info: 1, .warn: 2, .error: 3][self]! }
        public static func < (a: Level, b: Level) -> Bool { a.rank < b.rank }
    }

    /// `~/Library/Logs/King`
    public static var standardDirectory: URL {
        FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Logs/King", isDirectory: true)
    }

    /// The app's log. Under `swift test` it only mirrors to the unified log, so tests never touch the user's files.
    public static let shared: KingLog = {
        let log = KingLog(directory: standardDirectory)
        log.writesToFile = !isRunningTests
        return log
    }()

    static var isRunningTests: Bool {
        let name = ProcessInfo.processInfo.processName
        return name == "xctest" || name.hasPrefix("swiftpm-testing-helper") || NSClassFromString("XCTestCase") != nil
    }

    /// When false, lines only go to the unified log.
    public var writesToFile = true

    public let directory: URL
    public var fileURL: URL { directory.appendingPathComponent("king.log") }
    /// Lines below this level are dropped (still cheap to call).
    public var minimumLevel: Level = .info
    let maxBytes: UInt64
    let keepFiles: Int

    private let queue = DispatchQueue(label: "king.log", qos: .utility)
    private var handle: FileHandle?
    private var size: UInt64 = 0
    private let osLog = Logger(subsystem: "com.xylink.fileone", category: "king")
    private let formatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm:ss.SSS"
        return f
    }()

    public init(directory: URL, maxBytes: UInt64 = 4 << 20, keepFiles: Int = 4) {
        self.directory = directory
        self.maxBytes = maxBytes
        self.keepFiles = keepFiles
    }

    // MARK: Convenience

    public static func debug(_ category: String, _ message: @autoclosure () -> String) { shared.log(.debug, category, message()) }
    public static func info(_ category: String, _ message: @autoclosure () -> String) { shared.log(.info, category, message()) }
    public static func warn(_ category: String, _ message: @autoclosure () -> String) { shared.log(.warn, category, message()) }
    public static func error(_ category: String, _ message: @autoclosure () -> String) { shared.log(.error, category, message()) }

    public func log(_ level: Level, _ category: String, _ message: @autoclosure () -> String) {
        guard level >= minimumLevel else { return }
        let text = message()
        let thread = Thread.isMainThread ? "main" : "bg"
        let date = Date()
        switch level {
        case .debug: osLog.debug("[\(category, privacy: .public)] \(text, privacy: .public)")
        case .info: osLog.info("[\(category, privacy: .public)] \(text, privacy: .public)")
        case .warn: osLog.warning("[\(category, privacy: .public)] \(text, privacy: .public)")
        case .error: osLog.error("[\(category, privacy: .public)] \(text, privacy: .public)")
        }
        guard writesToFile else { return }
        let work = { [self] in
            let line = "\(formatter.string(from: date)) [\(level.rawValue)] [\(category)] (\(thread)) \(text)\n"
            write(Data(line.utf8))
        }
        if level == .error { queue.sync(execute: work) } else { queue.async(execute: work) }
    }

    /// Blocks until every queued line is on disk.
    public func flush() {
        queue.sync { try? handle?.synchronize() }
    }

    /// Current and rotated log files, newest first.
    public func logFiles() -> [URL] {
        ([fileURL] + (1...keepFiles).map { directory.appendingPathComponent("king.\($0).log") })
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    // MARK: File

    private func write(_ data: Data) {
        if handle == nil { open() }
        guard let handle else { return }
        if size + UInt64(data.count) > maxBytes {
            rotate()
            guard let h = self.handle else { return }
            h.write(data)
        } else {
            handle.write(data)
        }
        size += UInt64(data.count)
    }

    private func open() {
        let fm = FileManager.default
        try? fm.createDirectory(at: directory, withIntermediateDirectories: true)
        if !fm.fileExists(atPath: fileURL.path) { fm.createFile(atPath: fileURL.path, contents: nil) }
        handle = try? FileHandle(forWritingTo: fileURL)
        size = (try? handle?.seekToEnd()) ?? 0
    }

    private func rotate() {
        try? handle?.close()
        handle = nil
        let fm = FileManager.default
        func url(_ i: Int) -> URL { i == 0 ? fileURL : directory.appendingPathComponent("king.\(i).log") }
        try? fm.removeItem(at: url(keepFiles))
        for i in stride(from: keepFiles - 1, through: 0, by: -1) where fm.fileExists(atPath: url(i).path) {
            try? fm.moveItem(at: url(i), to: url(i + 1))
        }
        open()
    }
}
