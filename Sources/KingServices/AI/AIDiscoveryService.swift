import Foundation

/// Finds the local agent CLIs (spec/v7/13-ai.md §1). Apps launched from Finder get a minimal PATH, so the
/// search path comes from the user's login shell plus the usual install folders. All calls block; run them
/// off the main thread.
public enum AIDiscoveryService {
    static let shellMarker = "__KING_PATH__"

    /// Folders checked even when the login shell doesn't list them (or is too slow to answer).
    public static var fallbackFolders: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin",
                "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/.asdf/shims", "\(home)/.local/share/mise/shims",
                "\(home)/.cargo/bin"]
            + nodeVersionFolders(home: home) + ["/usr/bin", "/bin"]
    }

    /// `bin` folders of Node versions installed by nvm / fnm, newest first. Node CLIs (codex, gemini, …) live
    /// there, and their `#!/usr/bin/env node` needs that folder on PATH too.
    static func nodeVersionFolders(home: String) -> [String] {
        let fm = FileManager.default
        let roots: [(String, String)] = [
            ("\(home)/.nvm/versions/node", "bin"),
            ("\(home)/.fnm/node-versions", "installation/bin"),
            ("\(home)/Library/Application Support/fnm/node-versions", "installation/bin"),
        ]
        var out: [String] = []
        for (root, sub) in roots {
            let versions = (try? fm.contentsOfDirectory(atPath: root)) ?? []
            let sorted = versions.filter { !$0.hasPrefix(".") }.sorted { $0.compare($1, options: .numeric) == .orderedDescending }
            out += sorted.map { "\(root)/\($0)/\(sub)" }.filter { fm.fileExists(atPath: $0) }
        }
        return out
    }

    /// PATH of an interactive login shell (`$SHELL -ilc`), merged with the fallback folders. Never throws;
    /// a shell that hangs is killed after `timeout` (a heavy `.zshrc` with nvm / oh-my-zsh takes seconds).
    public static func searchPath(timeout: TimeInterval = 10) -> [String] {
        let shell = ProcessInfo.processInfo.environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
        var dirs: [String] = []
        if let out = run(URL(fileURLWithPath: shell), ["-ilc", "printf '\(shellMarker)%s' \"$PATH\""], timeout: timeout) {
            dirs = parseShellPath(out)
        }
        return merge(dirs, fallbackFolders + (ProcessInfo.processInfo.environment["PATH"] ?? "").split(separator: ":").map(String.init))
    }

    /// The PATH value after the marker (interactive shells may print banners first).
    static func parseShellPath(_ output: String) -> [String] {
        guard let r = output.range(of: shellMarker, options: .backwards) else { return [] }
        let value = output[r.upperBound...].split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return value.split(separator: ":").map(String.init)
    }

    public static func merge(_ a: [String], _ b: [String]) -> [String] {
        var seen = Set<String>(), out: [String] = []
        for d in a + b {
            let d = d.trimmingCharacters(in: .whitespaces)
            guard d.hasPrefix("/"), seen.insert(d).inserted else { continue }
            out.append(d)
        }
        return out
    }

    /// First executable named `name` in `path`.
    public static func which(_ name: String, in path: [String]) -> URL? {
        let fm = FileManager.default
        for dir in path {
            let p = (dir as NSString).appendingPathComponent(name)
            if fm.isExecutableFile(atPath: p) { return URL(fileURLWithPath: p) }
        }
        return nil
    }

    /// Detects one agent. An override path replaces the search; override arguments replace the launcher's.
    /// `withVersion: false` only looks at the disk; `--version` can take seconds.
    public static func detect(_ id: AIAgentID, path: [String], override: AIAgentOverride? = nil, withVersion: Bool = true) -> AIAgentStatus {
        guard id != .api else { return AIAgentStatus(id: id, state: .missing, protocol: .chatCompletions) }
        let spec = AIAgentSpec.spec(id)
        let customArgs = override?.argumentList
        if let p = override?.path.trimmingCharacters(in: .whitespaces), !p.isEmpty {
            let expanded = (p as NSString).expandingTildeInPath
            guard FileManager.default.isExecutableFile(atPath: expanded) else { return AIAgentStatus(id: id, state: .missing) }
            let url = URL(fileURLWithPath: expanded)
            let launcher = spec.launchers.first { $0.executable == url.lastPathComponent } ?? spec.launchers[0]
            return AIAgentStatus(id: id, state: .ready, executable: url, arguments: customArgs ?? launcher.arguments,
                                 version: withVersion ? version(of: url, path: path) : nil, protocol: launcher.protocol)
        }
        for launcher in spec.launchers {
            if let url = which(launcher.executable, in: path) {
                return AIAgentStatus(id: id, state: .ready, executable: url, arguments: customArgs ?? launcher.arguments,
                                     version: withVersion ? version(of: url, path: path) : nil, protocol: launcher.protocol)
            }
        }
        return AIAgentStatus(id: id, state: .missing)
    }

    /// Detects every local CLI. `path` skips the (slow) login-shell lookup, e.g. a PATH cached from an earlier run.
    public static func detectAll(path: [String]? = nil, overrides: [AIAgentID: AIAgentOverride] = [:],
                                 withVersions: Bool = true) -> (path: [String], agents: [AIAgentStatus]) {
        let path = path.map { merge($0, fallbackFolders) } ?? searchPath()
        let agents = Locked([AIAgentStatus?](repeating: nil, count: AIAgentID.localCLIs.count))
        DispatchQueue.concurrentPerform(iterations: AIAgentID.localCLIs.count) { i in
            let s = detect(AIAgentID.localCLIs[i], path: path, override: overrides[AIAgentID.localCLIs[i]], withVersion: withVersions)
            agents.withLock { $0[i] = s }
        }
        return (path, agents.current.compactMap { $0 })
    }

    /// Asks the ready CLIs for their versions, side by side. Ones that don't answer are left out.
    public static func versions(of agents: [AIAgentStatus], path: [String]) -> [AIAgentID: String] {
        let ready = agents.filter { $0.isReady && $0.executable != nil }
        let out = Locked<[AIAgentID: String]>([:])
        DispatchQueue.concurrentPerform(iterations: ready.count) { i in
            guard let exe = ready[i].executable, let v = version(of: exe, path: path) else { return }
            out.withLock { $0[ready[i].id] = v }
        }
        return out.current
    }

    /// `x.y.z` from `--version`, nil when it can't be read in 4 s.
    public static func version(of exe: URL, path: [String]) -> String? {
        guard let out = run(exe, ["--version"], timeout: 4, path: path) else { return nil }
        return parseVersion(out)
    }

    static func parseVersion(_ s: String) -> String? {
        guard let r = s.range(of: #"\d+\.\d+(\.\d+)?"#, options: .regularExpression) else { return nil }
        return String(s[r])
    }

    /// Environment for agents and probes: the user's environment with the discovered PATH.
    /// `executable`'s own folder goes first, so a script's `#!/usr/bin/env node` finds the Node it was installed with.
    public static func environment(path: [String], executable: URL? = nil) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        let own = executable.map { [$0.deletingLastPathComponent().path] } ?? []
        env["PATH"] = merge(own, path).joined(separator: ":")
        env["NO_COLOR"] = "1"
        env["TERM"] = "dumb"
        return env
    }

    /// Runs a short command; stdout + stderr as text, nil on launch failure or timeout.
    static func run(_ exe: URL, _ args: [String], timeout: TimeInterval, path: [String]? = nil) -> String? {
        let p = Process()
        p.executableURL = exe
        p.arguments = args
        if let path { p.environment = environment(path: path, executable: exe) }
        let out = Pipe()
        p.standardOutput = out
        p.standardError = out
        p.standardInput = FileHandle.nullDevice
        let done = DispatchSemaphore(value: 0)
        p.terminationHandler = { _ in done.signal() }
        do { try p.run() } catch { return nil }
        let data = Locked(Data())
        let reader = Thread { let d = out.fileHandleForReading.readDataToEndOfFile(); data.withLock { $0 = d } }
        reader.start()
        if done.wait(timeout: .now() + timeout) == .timedOut {
            p.terminate()
            kill(p.processIdentifier, SIGKILL)
            return nil
        }
        // Give the reader a moment to drain the pipe.
        for _ in 0..<50 where data.current.isEmpty { usleep(10_000) }
        return String(decoding: data.current, as: UTF8.self)
    }
}
