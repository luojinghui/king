import Foundation
import Testing
@testable import KingServices

@Suite struct AgentStoreTests {
    private func record(_ title: String, status: AgentStatus = .idle, updated: Date = Date(),
                        anchor: AgentAnchor = AgentAnchor(kind: .document, path: "/lib/a.md", name: "a.md")) -> AgentRecord {
        AgentRecord(summary: AgentSummary(id: UUID(), title: title, status: status, anchor: anchor, updated: updated),
                    cwd: "/lib", cliSession: AgentCLISession(agent: .codex, id: "T"),
                    entries: [AgentEntry(role: .user, text: "hello \(title)"), AgentEntry(role: .assistant, text: "secret-word")])
    }

    @Test func savesLoadsAndOrdersWithoutALimit() {
        let dir = TempDir("king-agents")
        let store = AgentStore(root: dir.url)
        var ids: [UUID] = []
        for i in 0..<15 {
            let r = record("c\(i)", updated: Date(timeIntervalSince1970: Double(1000 + i)))
            ids.append(r.summary.id)
            store.save(r)
        }
        store.flush()
        #expect(store.summaries.count == 15)
        #expect(store.summaries.first?.title == "c14")
        let reopened = AgentStore(root: dir.url)
        #expect(reopened.summaries.map(\.id) == store.summaries.map(\.id))
        let loaded = reopened.load(ids[3])
        #expect(loaded?.entries.first?.text == "hello c3" && loaded?.cliSession?.id == "T")
        reopened.delete(ids[3])
        reopened.flush()
        #expect(reopened.load(ids[3]) == nil && reopened.summaries.count == 14)
        #expect(!FileManager.default.fileExists(atPath: reopened.folder(ids[3]).path))
    }

    @Test func runningBecomesInterruptedAfterRestart() {
        let dir = TempDir("king-agents")
        let store = AgentStore(root: dir.url)
        let r = record("busy", status: .running)
        store.save(r)
        store.flush()
        let next = AgentStore(root: dir.url)
        next.markRunningInterrupted()
        next.flush()
        #expect(next.summary(r.summary.id)?.status == .interrupted)
        #expect(AgentStore(root: dir.url).load(r.summary.id)?.summary.status == .interrupted)
    }

    @Test func searchesTitlesAndContent() {
        let dir = TempDir("king-agents")
        let store = AgentStore(root: dir.url)
        let a = record("周报"), b = record("other")
        store.save(a); store.save(b); store.flush()
        #expect(store.search("周报", in: [a.summary.id, b.summary.id]) == [a.summary.id])
        #expect(store.search("SECRET", in: [a.summary.id, b.summary.id]).count == 2)
    }

    @Test func anchorsFollowRenamesAndShareProjectPlaces() {
        let a = AgentAnchor(kind: .document, path: "/lib/x/a.md", name: "a.md")
        #expect(a.replacingPath("/lib/x/a.md", with: "/lib/x/b.md").name == "b.md")
        #expect(a.replacingPath("/lib/x", with: "/lib/y").path == "/lib/y/a.md")
        let id = UUID()
        let p1 = AgentAnchor(kind: .project, path: "/w/a.swift", projectID: id, name: "W")
        let p2 = AgentAnchor(kind: .project, path: "/w/b.swift", projectID: id, name: "W")
        #expect(p1.placeKey == p2.placeKey)
        #expect(a.placeKey != AgentAnchor(kind: .folder, path: "/lib/x/a.md", name: "a.md").placeKey)
    }
}
