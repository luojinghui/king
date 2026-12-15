import Testing
@testable import FileOneCore

@Suite struct LineDiffTests {
    /// Rebuilds both sides from the diff: context + deleted = old, context + added = new.
    static func sides(_ d: GitFileDiff) -> (old: [String], new: [String]) {
        var o: [String] = [], n: [String] = []
        for (l, k) in zip(d.lines, d.kinds) {
            if k != .added { o.append(l) }
            if k != .deleted { n.append(l) }
        }
        return (o, n)
    }

    @Test func identicalTextsHaveNoChanges() {
        let d = LineDiff.diff(old: "a\nb\n", new: "a\nb\n")
        #expect(!d.hasChanges && d.lines == ["a", "b"])
    }

    @Test func countsReplacedLine() {
        let d = LineDiff.diff(old: "# T\n\nline a\nline b\n", new: "# T\n\nline a\nline B\n")
        #expect(d.addedCount == 1 && d.deletedCount == 1)
        #expect(d.kindString == "   -+")
        #expect(d.lines.last == "line B")
    }

    @Test func emptySides() {
        #expect(LineDiff.diff(old: "", new: "x\ny").kindString == "++")
        #expect(LineDiff.diff(old: "x\ny", new: "").kindString == "--")
    }

    @Test func normalizesLineEndings() {
        #expect(!LineDiff.diff(old: "a\r\nb", new: "a\nb\n").hasChanges)
    }

    @Test func deletionsComeBeforeAdditions() {
        let d = LineDiff.diff(old: "keep\nx\ny\nend", new: "keep\n1\n2\nend")
        #expect(d.kindString == " --++ ")
    }

    @Test func randomEditsRoundTrip() {
        var rng = SystemRandomNumberGenerator()
        let alphabet = ["a", "b", "c", "d", "e", ""]
        for _ in 0..<300 {
            let old = (0..<Int.random(in: 0...30, using: &rng)).map { _ in alphabet.randomElement(using: &rng)! }
            var new = old
            for _ in 0..<Int.random(in: 0...8, using: &rng) {
                switch Int.random(in: 0...2, using: &rng) {
                case 0 where !new.isEmpty: new.remove(at: Int.random(in: 0..<new.count, using: &rng))
                case 1: new.insert(alphabet.randomElement(using: &rng)!, at: Int.random(in: 0...new.count, using: &rng))
                default: if !new.isEmpty { new[Int.random(in: 0..<new.count, using: &rng)] = "z" }
                }
            }
            let oldText = old.joined(separator: "\n"), newText = new.joined(separator: "\n")
            let d = LineDiff.diff(old: oldText, new: newText)
            let s = Self.sides(d)
            #expect(s.old == LineDiff.lines(oldText) && s.new == LineDiff.lines(newText), "old=\(old) new=\(new)")
            // Minimality: never worse than deleting and re-adding everything that differs.
            #expect(d.addedCount + d.deletedCount <= old.count + new.count)
        }
    }

    @Test func minimalForSingleInsertion() {
        let old = (1...200).map(String.init).joined(separator: "\n")
        var lines = (1...200).map(String.init)
        lines.insert("new", at: 100)
        let d = LineDiff.diff(old: old, new: lines.joined(separator: "\n"))
        #expect(d.addedCount == 1 && d.deletedCount == 0)
    }
}
