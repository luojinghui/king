import Foundation
import Testing
@testable import FileOneCore

struct RecentListTests {
    @Test func keepsOneEntryPerFileNewestFirst() {
        #expect(RecentList.placing("b", in: ["a", "b", "c"]) { $0 } == ["b", "a", "c"])
        var list: [String] = []
        for i in 0..<201 { list = RecentList.placing("f\(i)", in: list) { $0 } }
        #expect(list.count == 200)
        #expect(list.first == "f200" && list.last == "f1")
    }

    @Test func repeatedAutosavesOfTheTopFileAreSkipped() {
        let t = Date(timeIntervalSince1970: 1000)
        #expect(!RecentList.isCurrent("a", first: nil, now: t))
        #expect(RecentList.isCurrent("a", first: ("a", t), now: t + 59))
        #expect(!RecentList.isCurrent("a", first: ("a", t), now: t + 60))
        #expect(!RecentList.isCurrent("a", first: ("b", t), now: t + 1))
        #expect(!RecentList.isCurrent("a", first: ("a", t), now: t - 5))   // clock moved back
    }
}
