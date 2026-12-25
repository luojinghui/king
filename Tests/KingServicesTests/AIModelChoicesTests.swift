import Testing
import Foundation
@testable import KingServices

@Suite struct AIModelChoicesTests {
    let a = AIModelChoices.projectScope(UUID()), b = AIModelChoices.projectScope(UUID())

    @Test func projectsOverrideTheDefaultOnTheirOwn() {
        var c = AIModelChoices()
        #expect(c.agent(in: a) == nil && c.options(for: .codex, in: a).isEmpty)
        c.defaultAgent = .codex
        c.setDefault("m1", option: "model", for: .codex)
        c.remember(.grok, options: ["model": "g2"], in: a)
        #expect(c.agent(in: a) == .grok && c.options(for: .grok, in: a) == ["model": "g2"])
        for scope in [b, AIModelChoices.spaceScope, nil] {
            #expect(c.agent(in: scope) == .codex && c.options(for: .codex, in: scope) == ["model": "m1"])
        }
        c.forget(a)
        #expect(!c.hasChoice(in: a) && c.agent(in: a) == .codex)
    }

    @Test func changingTheDefaultLeavesProjectChoicesAlone() {
        var c = AIModelChoices(default: .init(agent: .codex, options: [.codex: ["model": "m1"]]))
        c.remember(.codex, options: [:], in: a)
        c.setDefault("m2", option: "model", for: .codex)
        c.setDefault("high", option: "effort", for: .codex)
        #expect(c.options(for: .codex, in: a).isEmpty)
        #expect(c.options(for: .codex, in: b) == ["model": "m2", "effort": "high"])
        c.setDefault(nil, option: "model", for: .codex)
        #expect(c.defaultOptions(for: .codex) == ["effort": "high"])
        c.resetDefaultOptions(for: .codex)
        #expect(c.defaultOptions(for: .codex).isEmpty && c.defaultAgent == .codex)
    }

    @Test func remembersEachServiceOfAProjectAndSurvivesARestart() throws {
        var c = AIModelChoices(default: .init(agent: .google))
        c.remember(.codex, options: ["model": "m1"], in: a)
        c.remember(.grok, options: ["model": "g1"], in: a)
        let d = try JSONDecoder().decode(AIModelChoices.self, from: JSONEncoder().encode(c))
        #expect(d == c && d.agent(in: a) == .grok && d.options(for: .codex, in: a) == ["model": "m1"])
    }

    @Test func readsSessionsSavedWithoutOptions() throws {
        let s = try JSONDecoder().decode(AgentCLISession.self, from: Data(#"{"agent":"codex","id":"T"}"#.utf8))
        #expect(s == AgentCLISession(agent: .codex, id: "T") && s.options == nil)
    }
}
