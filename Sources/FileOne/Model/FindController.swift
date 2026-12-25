import Foundation
import Observation
import FileOneCore

/// Something the ⌘F find bar can search: a document viewer, an editor, later a gallery or board.
@MainActor
protocol FindTarget: AnyObject {
    /// Highlights matches of `q` and moves to match `index` (wrapping). Returns the number of
    /// matches and the index actually shown. Targets that can't count return
    /// `FindCount.unknown` when something was found (the bar then shows 「找到」).
    func find(_ q: String, index: Int) async -> (count: Int, index: Int)
    /// Removes highlights.
    func clearFind()
}

enum FindCount {
    /// Found at least one match; the total is unknown (WebKit's native find).
    static let unknown = -1
}

/// Window find bar state (spec 05 §1.1). The bar is UI only; the work is done by a `FindTarget`.
@MainActor @Observable
final class FindController {
    var isOpen = false
    var query = ""
    /// Shown match, 0-based.
    private(set) var index = 0
    /// nil until a search ran; `FindCount.unknown` when the target can't count.
    private(set) var count: Int?
    /// Bumped to focus the field and select its text (⌘F while open).
    private(set) var focusRequest = 0
    /// Label after the count, e.g. 「当前文档」.
    var scope = L("Current Document", zh: "当前文档")

    /// A target registered by the visible content (gallery, board, …) wins over `resolveTarget`.
    @ObservationIgnored weak var registeredTarget: (any FindTarget)?
    /// Default target for the current location (document viewers), set by the workspace.
    @ObservationIgnored var resolveTarget: () -> (any FindTarget)? = { nil }
    @ObservationIgnored private weak var lastTarget: (any FindTarget)?
    @ObservationIgnored private var task: Task<Void, Never>?

    var target: (any FindTarget)? { registeredTarget ?? resolveTarget() }

    var statusText: String {
        guard !query.isEmpty, let count else { return "" }
        if count == FindCount.unknown { return L("Found", zh: "找到") }
        if count == 0 { return L("No Results", zh: "无结果") }
        return "\(index + 1) / \(count)"
    }

    func open() {
        isOpen = true
        focusRequest += 1
        if !query.isEmpty { run(index: index) }
    }

    func toggle() { if isOpen { close() } else { open() } }

    /// Closes the bar and clears highlights. The query is kept for the next ⌘F.
    func close() {
        guard isOpen else { return }
        isOpen = false
        task?.cancel()
        lastTarget?.clearFind()
        target?.clearFind()
        lastTarget = nil
        count = nil
        index = 0
    }

    func queryDidChange() {
        index = 0
        run(index: 0)
    }

    func next() {
        guard isOpen, !query.isEmpty else { open(); return }
        run(index: index + 1)
    }

    func previous() {
        guard isOpen, !query.isEmpty else { open(); return }
        run(index: index - 1)
    }

    /// The content changed (navigation, reload): forget results without closing.
    func reset() {
        task?.cancel()
        lastTarget = nil
        count = nil
        index = 0
    }

    private func run(index wanted: Int) {
        task?.cancel()
        guard let target else { count = nil; return }
        let q = query
        if lastTarget !== target { lastTarget?.clearFind() }
        lastTarget = target
        guard !q.isEmpty else {
            target.clearFind()
            count = nil
            index = 0
            return
        }
        task = Task { [weak self] in
            let result = await target.find(q, index: wanted)
            guard let self, !Task.isCancelled, self.query == q, self.isOpen else { return }
            self.count = result.count
            self.index = max(0, result.index)
        }
    }
}
