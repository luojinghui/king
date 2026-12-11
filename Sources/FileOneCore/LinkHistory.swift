import Foundation

/// A position inside a file: either a named anchor or a vertical scroll offset.
public struct DocumentLocation: Equatable, Codable, Sendable {
    public var url: URL
    public var anchor: String?
    public var scrollY: Double

    public init(url: URL, anchor: String? = nil, scrollY: Double = 0) {
        self.url = url
        self.anchor = anchor
        self.scrollY = scrollY
    }

    public func sameFile(as other: DocumentLocation) -> Bool {
        url.standardizedFileURL.path == other.url.standardizedFileURL.path
    }
}

/// Window-level back/forward history for followed local links.
public struct LinkHistory: Equatable, Sendable {
    public private(set) var entries: [DocumentLocation] = []
    public private(set) var index: Int = -1

    public init() {}

    public var canGoBack: Bool { index > 0 }
    public var canGoForward: Bool { index >= 0 && index < entries.count - 1 }

    /// Records a followed link. `source` is where the reader currently is.
    public mutating func follow(from source: DocumentLocation, to target: DocumentLocation) {
        if index >= 0, entries[index].sameFile(as: source) {
            entries[index] = source
        } else {
            // The user switched files manually; the jump starts from the current reading position.
            if index >= 0 { entries.removeSubrange((index + 1)...) }
            entries.append(source)
            index = entries.count - 1
        }
        entries.removeSubrange((index + 1)...)
        entries.append(target)
        index = entries.count - 1
    }

    /// Moves back. `current` refreshes the stored position of the entry being left.
    public mutating func goBack(current: DocumentLocation?) -> DocumentLocation? {
        guard canGoBack else { return nil }
        refresh(current)
        index -= 1
        return entries[index]
    }

    public mutating func goForward(current: DocumentLocation?) -> DocumentLocation? {
        guard canGoForward else { return nil }
        refresh(current)
        index += 1
        return entries[index]
    }

    private mutating func refresh(_ current: DocumentLocation?) {
        guard let current, index >= 0, entries[index].sameFile(as: current) else { return }
        // Keep the anchor of the entry if the reader has not scrolled away from where it led.
        var updated = current
        if current.anchor == nil, entries[index].anchor != nil, current.scrollY == entries[index].scrollY {
            updated.anchor = entries[index].anchor
        }
        entries[index] = updated
    }

    /// Updates entries after a rename or move.
    public mutating func replaceURL(_ old: URL, with new: URL) {
        for i in entries.indices where entries[i].url.standardizedFileURL.path == old.standardizedFileURL.path {
            entries[i].url = new
        }
    }
}
