import Foundation
import Testing
@testable import KingServices

@Suite struct ProjectMoveTests {
    private typealias Step = ProjectMove.Step

    @Test func stepsSkipNoOpsAndNestedItems() {
        #expect(ProjectMove.steps(["a/x.md"], into: "b") == [Step(from: "a/x.md", to: "b/x.md")])
        #expect(ProjectMove.steps(["a/x.md"], into: "") == [Step(from: "a/x.md", to: "x.md")])
        #expect(ProjectMove.steps(["a/x.md"], into: "a").isEmpty)
        #expect(ProjectMove.steps(["x.md"], into: "").isEmpty)
        #expect(ProjectMove.steps([""], into: "a").isEmpty)
        // A checked file inside a checked folder travels with the folder.
        #expect(ProjectMove.steps(["a", "a/x.md", "y.md"], into: "b")
                == [Step(from: "a", to: "b/a"), Step(from: "y.md", to: "b/y.md")])
        // Items already in the target stay; the others move.
        #expect(ProjectMove.steps(["b/z.md", "y.md"], into: "b") == [Step(from: "y.md", to: "b/y.md")])
    }

    @Test func foldersCannotMoveIntoThemselves() {
        #expect(ProjectMove.steps(["a"], into: "a").isEmpty)
        #expect(ProjectMove.steps(["a"], into: "a/b/c").isEmpty)
        #expect(ProjectMove.steps(["a", "y.md"], into: "a/b").isEmpty)
        #expect(ProjectMove.steps(["a"], into: "ab") == [Step(from: "a", to: "ab/a")])   // same prefix, different folder
    }

    @Test func movesAndMovesBack() throws {
        let d = TempDir()
        d.write("a/in/x.md", "x"); d.write("y.md", "y"); d.mkdir("b")
        let steps = ProjectMove.steps(["a", "y.md"], into: "b")
        try ProjectMove.perform(steps, root: d.url)
        #expect(d.read("b/a/in/x.md") == "x" && d.read("b/y.md") == "y")
        #expect(!d.exists("a") && !d.exists("y.md"))
        try ProjectMove.perform(steps.map(\.reversed), root: d.url)
        #expect(d.read("a/in/x.md") == "x" && d.read("y.md") == "y" && !d.exists("b/a"))
    }

    @Test func aTakenNameStopsTheWholeMove() throws {
        let d = TempDir()
        d.write("a.md", "a"); d.write("x.md", "new"); d.write("b/x.md", "old")
        #expect(throws: FileOperationError.exists("x.md")) {
            try ProjectMove.perform(ProjectMove.steps(["a.md", "x.md"], into: "b"), root: d.url)
        }
        #expect(d.read("a.md") == "a" && d.read("x.md") == "new" && d.read("b/x.md") == "old" && !d.exists("b/a.md"))
        // Two dragged items with the same name can't land in one folder.
        d.write("p/same.md"); d.write("q/same.md")
        #expect(throws: FileOperationError.exists("same.md")) {
            try ProjectMove.perform(ProjectMove.steps(["p/same.md", "q/same.md"], into: "b"), root: d.url)
        }
        #expect(d.exists("p/same.md") && d.exists("q/same.md"))
        #expect(throws: FileOperationError.notFound("gone.md")) {
            try ProjectMove.perform([Step(from: "gone.md", to: "b/gone.md")], root: d.url)
        }
    }

    @Test func relocatesPathsInsideMovedFolders() {
        let steps = [Step(from: "a", to: "b/a"), Step(from: "y.md", to: "b/y.md")]
        #expect(ProjectMove.relocated("a", by: steps) == "b/a")
        #expect(ProjectMove.relocated("a/in/x.md", by: steps) == "b/a/in/x.md")
        #expect(ProjectMove.relocated("ab/x.md", by: steps) == "ab/x.md")
        #expect(ProjectMove.relocated("", by: steps) == "")
    }
}
