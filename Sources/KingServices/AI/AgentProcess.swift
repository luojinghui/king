import Foundation
import Darwin
import FileOneCore

/// A local agent CLI started in its own process group (spec/v7/13-ai.md §6), so stopping it also stops
/// whatever it spawned (shells, MCP servers). stdin / stdout carry ACP; stderr is kept as a short log.
public final class AgentProcess: @unchecked Sendable {
    public let pid: pid_t
    private let stdinHandle: FileHandle
    private let stdoutHandle: FileHandle
    private let stderrHandle: FileHandle
    private let lock = NSLock()
    private var stderrTail = ""
    private var exited = false
    private var exitHandlers: [@Sendable (Int32) -> Void] = []
    private let writeQueue = DispatchQueue(label: "king.ai.agent.stdin")
    /// Process groups still running, including ones whose handshake isn't finished.
    private static let live = Locked<Set<pid_t>>([])

    /// Quitting: ends every agent, also those still starting.
    public static func terminateAll() { live.current.forEach { killpg($0, SIGTERM) } }

    /// Starts `executable args…` in `cwd` with `environment`. Throws when the spawn fails.
    public init(executable: URL, arguments: [String], cwd: URL?, environment: [String: String]) throws {
        let inPipe = Pipe(), outPipe = Pipe(), errPipe = Pipe()

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_adddup2(&actions, inPipe.fileHandleForReading.fileDescriptor, 0)
        posix_spawn_file_actions_adddup2(&actions, outPipe.fileHandleForWriting.fileDescriptor, 1)
        posix_spawn_file_actions_adddup2(&actions, errPipe.fileHandleForWriting.fileDescriptor, 2)
        if let cwd { posix_spawn_file_actions_addchdir_np(&actions, cwd.path) }

        var attr: posix_spawnattr_t?
        posix_spawnattr_init(&attr)
        defer { posix_spawnattr_destroy(&attr) }
        // Own process group (pgid = pid); close every other inherited descriptor in the child.
        posix_spawnattr_setflags(&attr, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT
                                              | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&attr, 0)
        // Background threads block most signals and children inherit that: without this SIGTERM never arrives.
        var mask = sigset_t(), defaults = sigset_t()
        sigemptyset(&mask)
        sigemptyset(&defaults)
        for s in [SIGTERM, SIGINT, SIGHUP, SIGPIPE] { sigaddset(&defaults, s) }
        posix_spawnattr_setsigmask(&attr, &mask)
        posix_spawnattr_setsigdefault(&attr, &defaults)

        let argv = [executable.path] + arguments
        let env = environment.map { "\($0.key)=\($0.value)" }
        var cArgs = argv.map { strdup($0) } + [nil]
        var cEnv = env.map { strdup($0) } + [nil]
        defer {
            cArgs.forEach { free($0) }
            cEnv.forEach { free($0) }
        }
        var child: pid_t = 0
        let rc = posix_spawn(&child, executable.path, &actions, &attr, &cArgs, &cEnv)
        // The child holds its own copies now.
        try? inPipe.fileHandleForReading.close()
        try? outPipe.fileHandleForWriting.close()
        try? errPipe.fileHandleForWriting.close()
        guard rc == 0 else {
            throw AIError.launchFailed("\(executable.lastPathComponent)：\(String(cString: strerror(rc)))")
        }
        pid = child
        Self.live.withLock { _ = $0.insert(child) }
        stdinHandle = inPipe.fileHandleForWriting
        stdoutHandle = outPipe.fileHandleForReading
        stderrHandle = errPipe.fileHandleForReading
        signal(SIGPIPE, SIG_IGN)

        stderrHandle.readabilityHandler = { [weak self] h in
            let data = h.availableData
            guard let self, !data.isEmpty else { h.readabilityHandler = nil; return }
            self.lock.lock()
            self.stderrTail = String((self.stderrTail + String(decoding: data, as: UTF8.self)).suffix(8000))
            self.lock.unlock()
        }
        let pid = child
        Thread.detachNewThread { [weak self] in
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0 && errno == EINTR {}
            Self.live.withLock { _ = $0.remove(pid) }
            let code = (status & 0x7f) == 0 ? (status >> 8) & 0xff : -(status & 0x7f)
            self?.didExit(code)
        }
    }

    /// Reads stdout line by line (newline-delimited JSON). `onLine` runs on a background queue; `onEOF` once.
    public func readLines(_ onLine: @escaping @Sendable (Data) -> Void, onEOF: @escaping @Sendable () -> Void) {
        let buffer = LineBuffer()
        stdoutHandle.readabilityHandler = { h in
            let data = h.availableData
            if data.isEmpty {
                h.readabilityHandler = nil
                if let rest = buffer.flush() { onLine(rest) }
                onEOF()
                return
            }
            for line in buffer.append(data) { onLine(line) }
        }
    }

    /// Writes one line (a trailing newline is added). Ignored after exit.
    public func writeLine(_ data: Data) {
        writeQueue.async { [stdinHandle] in
            var d = data
            d.append(0x0A)
            try? stdinHandle.write(contentsOf: d)
        }
    }

    public var isRunning: Bool { lock.withLock { !exited } }
    public var recentStderr: String { lock.withLock { stderrTail } }

    public func onExit(_ handler: @escaping @Sendable (Int32) -> Void) {
        lock.lock()
        if exited { lock.unlock(); handler(-1); return }
        exitHandlers.append(handler)
        lock.unlock()
    }

    /// SIGTERM to the whole group, SIGKILL after `grace` seconds if anything is still alive.
    public func terminate(grace: TimeInterval = 1.5) {
        try? stdinHandle.close()
        let pgid = pid
        killpg(pgid, SIGTERM)
        DispatchQueue.global().asyncAfter(deadline: .now() + grace) {
            if killpg(pgid, 0) == 0 { killpg(pgid, SIGKILL) }
        }
    }

    private func didExit(_ code: Int32) {
        lock.lock()
        exited = true
        let handlers = exitHandlers
        exitHandlers = []
        lock.unlock()
        // Children left in the group (e.g. MCP servers) go with it.
        killpg(pid, SIGTERM)
        handlers.forEach { $0(code) }
    }

    deinit {
        stdoutHandle.readabilityHandler = nil
        stderrHandle.readabilityHandler = nil
        if isRunning { terminate(grace: 0.5) }
    }
}

/// Splits a byte stream into newline-terminated lines.
final class LineBuffer: @unchecked Sendable {
    private var pending = Data()
    private let lock = NSLock()

    func append(_ data: Data) -> [Data] {
        lock.lock(); defer { lock.unlock() }
        pending.append(data)
        var lines: [Data] = []
        while let nl = pending.firstIndex(of: 0x0A) {
            let line = pending[pending.startIndex..<nl]
            if !line.isEmpty { lines.append(Data(line)) }
            pending = Data(pending[(nl + 1)...])
        }
        return lines
    }

    func flush() -> Data? {
        lock.lock(); defer { lock.unlock() }
        defer { pending = Data() }
        return pending.isEmpty ? nil : pending
    }
}

public enum AIError: Error, LocalizedError, Sendable, Equatable {
    case launchFailed(String)
    case notInstalled(String)
    case disconnected(String)
    case rpc(code: Int, message: String)
    case timeout(String)

    public var errorDescription: String? {
        switch self {
        case .launchFailed(let m): return L("Couldn’t start: \(m)", zh: "无法启动：\(m)")
        case .notInstalled(let m): return m
        case .disconnected(let m): return m.isEmpty ? L("AI process exited", zh: "AI 进程已退出") : L("AI process exited: \(m)", zh: "AI 进程已退出：\(m)")
        case .rpc(_, let m): return m
        case .timeout(let m): return L("\(m) timed out", zh: "\(m)超时")
        }
    }
}
