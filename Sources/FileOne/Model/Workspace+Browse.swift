import AppKit

/// Built-in browser (sidebar 「浏览」): pages, toolbar back / forward and the AI target.
extension Workspace {
    /// The browser page on screen, if any.
    var currentBrowsePage: BrowsePage? {
        if case .browse(let id) = location { return browser.page(id) }
        return nil
    }

    /// Sidebar ＋: a blank page with the address field focused.
    func newBrowsePage() {
        let page = browser.add()
        go(.browse(page.id))
        page.focusAddress()
    }

    /// Closes a page; leaving it if it is on screen (back when possible, else the library).
    func closeBrowsePage(_ id: UUID) {
        let showing: Bool = { if case .browse(id) = location { return true }; return false }()
        if showing { exitFocusMode() }
        browser.remove(id)
        guard showing else { return }
        if canGoBack { goBack() }
        if case .browse(id) = location {
            if let other = browser.pages.last { go(.browse(other.id)) } else { go(.folder(libraryRoot.rootURL)) }
        }
    }

    // MARK: Toolbar back / forward

    /// The page's own history first, then King's.
    var canGoBackInContext: Bool { (currentBrowsePage?.canGoBack ?? false) || canGoBack }
    var canGoForwardInContext: Bool { (currentBrowsePage?.canGoForward ?? false) || canGoForward }

    func goBackInContext() {
        if let page = currentBrowsePage, page.canGoBack { page.goBack() } else { goBack() }
    }

    func goForwardInContext() {
        if let page = currentBrowsePage, page.canGoForward { page.goForward() } else { goForward() }
    }

    // MARK: AI

    /// What the AI assistant talks about: the open file, or the snapshot of the browser page on screen.
    var aiDocumentURL: URL? {
        if let page = currentBrowsePage { return page.isBlank ? nil : page.snapshotURL.standardizedFileURL }
        return activeDocumentURL
    }
}
