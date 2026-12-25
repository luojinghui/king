import Foundation
import Observation

/// Window back / forward stack (spec 01 §6). Only navigations push; selection, expansion, view and
/// sort changes, the inspector, find and focus mode never do. Each entry keeps a snapshot that
/// the workspace refreshes before leaving it and restores when returning.
@MainActor @Observable
final class Navigator {
    static let limit = 50

    private(set) var entries: [NavigationEntry] = []
    private(set) var index = -1

    var current: NavigationEntry? { entries.indices.contains(index) ? entries[index] : nil }
    var location: Location? { current?.location }
    var canGoBack: Bool { index > 0 }
    var canGoForward: Bool { index >= 0 && index < entries.count - 1 }
    var backEntry: NavigationEntry? { canGoBack ? entries[index - 1] : nil }
    var forwardEntry: NavigationEntry? { canGoForward ? entries[index + 1] : nil }

    /// Adds a new entry after the current one and drops the forward branch. Going to the place
    /// that is already current does nothing unless `allowSame` (e.g. a link to an anchor in the
    /// same document).
    func push(_ location: Location, snapshot: LocationSnapshot = .init(), allowSame: Bool = false) {
        let location = location.standardized
        if !allowSame, let current, current.location.isSamePlace(as: location) {
            entries[index].location = location
            return
        }
        if index < entries.count - 1 { entries.removeSubrange((index + 1)...) }
        entries.append(NavigationEntry(location: location, snapshot: snapshot))
        if entries.count > Self.limit { entries.removeFirst(entries.count - Self.limit) }
        index = entries.count - 1
    }

    /// Changes the current location without creating history (project selection, a trashed
    /// document falling back to its folder).
    func replaceCurrent(_ location: Location) {
        let location = location.standardized
        guard current != nil else { push(location); return }
        entries[index].location = location
    }

    func updateSnapshot(_ body: (inout LocationSnapshot) -> Void) {
        guard current != nil else { return }
        body(&entries[index].snapshot)
    }

    @discardableResult
    func goBack() -> NavigationEntry? {
        guard canGoBack else { return nil }
        index -= 1
        return entries[index]
    }

    @discardableResult
    func goForward() -> NavigationEntry? {
        guard canGoForward else { return nil }
        index += 1
        return entries[index]
    }

    /// Drops the entries of a file that no longer exists, except the current one, and merges
    /// neighbours that become the same place.
    func remove(_ url: URL) {
        let path = url.standardizedFileURL.path
        var kept: [NavigationEntry] = []
        var newIndex = -1
        for (i, entry) in entries.enumerated() {
            var entry = entry
            if i != index {
                switch entry.location {
                case .document(let u) where u.standardizedFileURL.path == path: continue
                case .project(let id, let sel?) where sel.standardizedFileURL.path == path:
                    entry.location = .project(id: id, selection: nil)
                default: break
                }
            }
            if let last = kept.last, last.location.standardized == entry.location.standardized {
                if i == index { kept[kept.count - 1] = entry; newIndex = kept.count - 1 }
                continue
            }
            kept.append(entry)
            if i == index { newIndex = kept.count - 1 }
        }
        entries = kept
        index = newIndex
    }

    /// Updates entries after a rename or move.
    func replaceURL(_ old: URL, with new: URL) {
        for i in entries.indices {
            entries[i].location = entries[i].location.replacingURL(old, with: new)
            if let sel = entries[i].snapshot.selectionID, sel == old.standardizedFileURL.path {
                entries[i].snapshot.selectionID = new.standardizedFileURL.path
            }
        }
    }
}
