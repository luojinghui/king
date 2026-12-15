import Testing
import Foundation
import FileOneCore
@testable import KingServices

@Suite struct GitServiceTests {
    private func sh(_ dir: URL, _ args: String...) throws {
        let r = try GitService.runSync(URL(fileURLWithPath: "/usr/bin/env"),
                                       ["git", "-c", "user.name=t", "-c", "user.email=t@t", "-c", "init.defaultBranch=main"] + args,
                                       cwd: dir)
        #expect(r.status == 0, "git \(args) failed: \(r.stderr)")
    }

    @Test func snapshotBranchesDiffAndSwitch() async throws {
        guard let git = GitService.locateGit() else { return }
        let t = TempDir("king-git")
        try sh(t.url, "init", "-q")
        t.write("app/Card.js", "a\nb\nc\n")
        t.write("app/old.txt", "x\n")
        t.write("README.md", "hi\n")
        try sh(t.url, "add", ".")
        try sh(t.url, "commit", "-qm", "init")
        try sh(t.url, "branch", "other")

        // The project is the app/ folder inside the repository.
        let repo = try #require(await GitService.repo(git: git, projectRoot: t.path("app")))
        #expect(repo.prefix == "app")
        #expect(repo.projectRel("app/Card.js") == "Card.js")
        #expect(repo.projectRel("README.md") == nil)

        t.write("app/Card.js", "a\nB\nc\nd\n")
        try FileManager.default.removeItem(at: t.path("app/old.txt"))
        t.write("app/新 文件.md", "1\n2\n")
        t.write("README.md", "changed outside the project\n")
        let snap = try await GitService.snapshot(git: git, repo: repo)
        #expect(snap.branch.head == "main")
        #expect(snap.changes.map(\.path) == ["app/Card.js", "app/old.txt", "app/新 文件.md"])
        #expect(snap.changes.map(\.kind) == [.modified, .deleted, .untracked])
        #expect(snap.changes[0].added == 2 && snap.changes[0].deleted == 1)
        #expect(snap.changes[2].added == 2)

        let head = try #require(try await GitService.headContent(git: git, repo: repo, path: "app/Card.js"))
        let d = try await GitService.diff(git: git, old: String(decoding: head, as: UTF8.self), new: "a\r\nB\r\nc\r\nd\r\n")
        #expect(d.lines == ["a", "b", "B", "c", "d"])
        #expect(d.kindString == " -+ +")

        let branches = try await GitService.branches(git: git, repo: repo)
        #expect(branches.map(\.name) == ["main", "other"] || branches.map(\.name) == ["main", "other"].reversed())
        #expect(branches.first?.isCurrent == true)

        try await GitService.stash(git: git, repo: repo, message: "King test")
        let other = try #require(branches.first { $0.name == "other" })
        try await GitService.switchBranch(git: git, repo: repo, to: other)
        let after = try await GitService.snapshot(git: git, repo: repo)
        #expect(after.branch.head == "other")
        #expect(after.changes.isEmpty)
    }

    @Test func notARepository() async {
        guard let git = GitService.locateGit() else { return }
        let t = TempDir("king-nogit")
        #expect(await GitService.repo(git: git, projectRoot: t.url) == nil)
    }
}
