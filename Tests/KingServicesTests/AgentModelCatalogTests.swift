import Testing
import Foundation
@testable import KingServices

@Suite struct AgentModelCatalogTests {
    static func option(_ id: String, _ category: String, _ current: String, _ values: [String]) -> ACPConfigOption {
        ACPConfigOption(id: id, name: id, category: category, currentValue: current,
                        choices: values.map { .init(value: $0, name: $0.uppercased(), description: nil) })
    }
    static func session(_ model: String, effort: String, efforts: [String], models: [String] = ["m1", "m2"]) -> [ACPConfigOption] {
        [option("model", "model", model, models), option("effort", "thought_level", effort, efforts)]
    }
    static func current(_ list: [ACPConfigOption]) -> [String] { list.map(\.currentValue) }

    @Test func survivesARestart() {
        let dir = TempDir()
        let exe = dir.write("bin/grok")
        try! FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let statuses = [
            AIAgentStatus(id: .grok, state: .ready, executable: exe, arguments: ["agent", "stdio"], version: "2.0.1"),
            AIAgentStatus(id: .codex, state: .ready, executable: dir.path("bin/gone"), protocol: .codexAppServer),
            AIAgentStatus(id: .google, state: .missing),
        ]
        let first = AgentModelCatalog(directories: dir.directories)
        #expect(first.statuses.isEmpty && first.entry(.grok) == nil)
        first.setStatuses(statuses)
        first.record(Self.session("m1", effort: "low", efforts: ["low", "high"]), isDefault: true, for: .grok)
        first.record(commands: [ACPCommand(name: "plan", description: "Plan", hint: "what")], for: .grok)
        first.flush()

        let second = AgentModelCatalog(directories: dir.directories)
        // A CLI that was uninstalled meanwhile is not offered.
        #expect(second.statuses == [statuses[0], statuses[2]])
        #expect(second.entry(.grok) == first.entry(.grok))
        #expect(second.entry(.grok)?.commands.first?.hint == "what")
        #expect(second.entry(.codex) == nil)
    }

    @Test func ignoresADamagedFile() {
        let dir = TempDir()
        dir.write("AppSupport/King/ai-catalog.json", "{ not json")
        let c = AgentModelCatalog(directories: dir.directories)
        #expect(c.statuses.isEmpty)
        c.record(Self.session("m1", effort: "low", efforts: ["low"]), isDefault: true, for: .grok)
        c.flush()
        #expect(AgentModelCatalog(directories: dir.directories).entry(.grok)?.options.count == 2)
    }

    @Test func appliesPreferencesWithTheModelsOwnThinkingLevels() {
        var e = AgentCatalogEntry()
        e.recordDefaults(Self.session("m1", effort: "low", efforts: ["low", "high"]))
        #expect(Self.current(e.resolved(preferences: [:])) == ["m1", "low"])
        #expect(Self.current(e.resolved(preferences: ["effort": "high"])) == ["m1", "high"])

        // Picking m2 in a session teaches its levels without changing the default.
        e.recordChoices(Self.session("m2", effort: "max", efforts: ["medium", "max"]))
        #expect(Self.current(e.options) == ["m1", "low"])
        let m2 = e.resolved(preferences: ["model": "m2", "effort": "medium"])
        #expect(Self.current(m2) == ["m2", "medium"] && m2[1].choices.map(\.value) == ["medium", "max"])
        // "high" is not a level of m2.
        #expect(Self.current(e.resolved(preferences: ["model": "m2", "effort": "high"])) == ["m2", "max"])
    }

    @Test func fallsBackToTheDefaultWhenTheModelIsGone() {
        var e = AgentCatalogEntry()
        e.recordDefaults(Self.session("m1", effort: "low", efforts: ["low"]))
        e.recordChoices(Self.session("m2", effort: "max", efforts: ["max"]))
        e.recordDefaults(Self.session("m3", effort: "low", efforts: ["low"], models: ["m1", "m3"]))
        #expect(Self.current(e.resolved(preferences: ["model": "m2"])) == ["m3", "low"])
        #expect(Set(e.perModel.keys) == ["m1", "m3"])
        // The default itself disappeared from a later list: follow what the CLI uses now.
        e.recordChoices(Self.session("m4", effort: "low", efforts: ["low"], models: ["m4"]))
        #expect(Self.current(e.options) == ["m4", "low"])
    }

    @Test func detectsWithoutRunningTheCLI() throws {
        let dir = TempDir()
        let exe = dir.write("bin/grok", "#!/bin/sh\necho x >> \"\(dir.path("ran").path)\"\necho 'grok 3.2.1'\n")
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: exe.path)
        let path = [dir.path("bin").path]
        let s = AIDiscoveryService.detect(.grok, path: path, withVersion: false)
        #expect(s.isReady && s.version == nil && !dir.exists("ran"))
        #expect(AIDiscoveryService.versions(of: [s, AIAgentStatus(id: .google, state: .missing)], path: path) == [.grok: "3.2.1"])
        #expect(s.launchesSame(as: AIDiscoveryService.detect(.grok, path: path)))
    }

    @Test func quittingEndsAgentsThatAreStillStarting() async throws {
        let p = try AgentProcess(executable: URL(fileURLWithPath: "/bin/sleep"), arguments: ["30"], cwd: nil, environment: [:])
        #expect(p.isRunning)
        AgentProcess.terminateAll()
        for _ in 0..<200 where p.isRunning { try await Task.sleep(nanoseconds: 10_000_000) }
        #expect(!p.isRunning)
    }
}
