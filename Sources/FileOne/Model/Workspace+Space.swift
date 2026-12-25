import Foundation

extension SmartView {
    /// The views of the Space page in order; nil is 「全部」.
    static let spaceTabs: [SmartView?] = [nil, .recent, .pinned]
    var isSpaceTab: Bool { self != .trash }
}

/// The Space page: the root folder, 最近 and 置顶 are three views of one place (spec/v7/17-space-nav.md).
extension Workspace {
    private static let tabKey = "space.lastTab"

    private func isSpaceRoot(_ url: URL) -> Bool {
        url.standardizedFileURL.path == libraryRoot.rootURL.path
    }

    var isOnSpacePage: Bool {
        switch location {
        case .folder(let url): return isSpaceRoot(url)
        case .smart(let view): return view.isSpaceTab
        default: return false
        }
    }

    /// Sidebar 「空间」 is highlighted for its page and for documents lying directly in the root folder.
    var isSpaceRowActive: Bool {
        if case .document(let url) = location { return isSpaceRoot(url.deletingLastPathComponent()) }
        return isOnSpacePage
    }

    /// Sidebar 「空间」: back to the tab used last; on the Space page itself, to 「全部」.
    func openSpace() {
        let last = UserDefaults.standard.string(forKey: Self.tabKey).flatMap(SmartView.init(rawValue:))
        showSpaceTab(isOnSpacePage ? nil : last)
    }

    func showSpaceTab(_ tab: SmartView?) {
        if let tab, tab.isSpaceTab { go(.smart(tab)) } else { go(.folder(libraryRoot.rootURL)) }
    }

    /// Moves to the neighbouring tab (← → on the focused control). Stops at both ends.
    func stepSpaceTab(_ delta: Int) {
        let current: SmartView? = { if case .smart(let view) = location { return view }; return nil }()
        let tabs = SmartView.spaceTabs
        guard isOnSpacePage, let i = tabs.firstIndex(of: current), tabs.indices.contains(i + delta) else { return }
        showSpaceTab(tabs[i + delta])
    }

    /// Remembers the tab across launches.
    func noteSpaceTab(_ location: Location) {
        switch location {
        case .smart(let view) where view.isSpaceTab: UserDefaults.standard.set(view.rawValue, forKey: Self.tabKey)
        case .folder(let url) where isSpaceRoot(url): UserDefaults.standard.removeObject(forKey: Self.tabKey)
        default: break
        }
    }

    /// 最近 holds files of the current Space only; ⌘K uses the unfiltered list.
    var spaceRecents: [RecentRecord] { library.recents.filter { libraryRoot.contains($0.ref.url) } }
}
