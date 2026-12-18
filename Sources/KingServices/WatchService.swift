import Foundation
import CoreServices

/// Watches one or more roots with FSEvents and publishes the set of changed directories after a debounce
/// (default 200 ms). Create one per root (library, each project) or share one for several roots.
///
/// ```swift
/// let watch = WatchService(roots: [library.root])
/// for await dirs in watch.changes() { … }   // or watch.start { dirs in … }
/// watch.stop()
/// ```
public final class WatchService: @unchecked Sendable {
    public let roots: [URL]
    public let debounce: TimeInterval
    /// Path components whose events are ignored (e.g. `.king` for UI refreshes). Empty by default.
    public let ignoredComponents: Set<String>
    /// Extra per-path filter (absolute path → ignore?), evaluated on the watch queue.
    public let ignorePath: (@Sendable (String) -> Bool)?

    private let queue = DispatchQueue(label: "king.watch")
    private var stream: FSEventStreamRef?
    private var pending = Set<URL>()
    private var flushItem: DispatchWorkItem?
    private var handler: (@Sendable (Set<URL>) -> Void)?
    private var continuation: AsyncStream<Set<URL>>.Continuation?

    public init(roots: [URL], debounce: TimeInterval = 0.2, ignoredComponents: Set<String> = [],
                ignorePath: (@Sendable (String) -> Bool)? = nil) {
        self.roots = roots
        self.debounce = debounce
        self.ignoredComponents = ignoredComponents
        self.ignorePath = ignorePath
    }

    deinit { stopOnQueue() }

    public var isRunning: Bool { queue.sync { stream != nil } }

    /// Starts watching; `handler` is called on a background queue with changed directory URLs.
    public func start(_ handler: @escaping @Sendable (Set<URL>) -> Void) {
        queue.sync {
            self.handler = handler
            startOnQueue()
        }
    }

    /// Starts watching and returns the debounced changes as an AsyncStream. Ends when `stop()` is called.
    public func changes() -> AsyncStream<Set<URL>> {
        AsyncStream { continuation in
            queue.sync {
                self.continuation = continuation
                startOnQueue()
            }
            continuation.onTermination = { [weak self] _ in
                guard let self else { return }
                self.queue.async { self.stopOnQueue() }
            }
        }
    }

    /// Stops the stream; safe to call more than once.
    public func stop() {
        queue.sync { stopOnQueue() }
    }

    private func startOnQueue() {
        guard stream == nil else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let me = Unmanaged<WatchService>.fromOpaque(info).takeUnretainedValue()
            let array = unsafeBitCast(paths, to: NSArray.self)
            var urls: [URL] = []
            for i in 0..<count {
                if let p = array[i] as? String { urls.append(URL(fileURLWithPath: p)) }
            }
            me.receive(urls)
        }
        let flags = UInt32(kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagNoDefer)
        guard let s = FSEventStreamCreate(kCFAllocatorDefault, callback, &context, roots.map(\.path) as CFArray,
                                          FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.05, flags) else { return }
        FSEventStreamSetDispatchQueue(s, queue)
        FSEventStreamStart(s)
        stream = s
    }

    private func stopOnQueue() {
        if let s = stream {
            FSEventStreamStop(s)
            FSEventStreamInvalidate(s)
            FSEventStreamRelease(s)
            stream = nil
        }
        flushItem?.cancel()
        flushItem = nil
        pending.removeAll()
        let c = continuation
        continuation = nil
        c?.finish()
        handler = nil
    }

    /// Called on `queue`.
    private func receive(_ urls: [URL]) {
        for url in urls {
            if !ignoredComponents.isEmpty, url.pathComponents.contains(where: ignoredComponents.contains) { continue }
            if let ignorePath, ignorePath(url.path) { continue }
            // File events report the item; publish its directory (and the dir itself for folder events).
            pending.insert(url.deletingLastPathComponent().standardizedFileURL)
            if FileIO.isDirectory(url) { pending.insert(url.standardizedFileURL) }
        }
        guard !pending.isEmpty else { return }
        flushItem?.cancel()
        let item = DispatchWorkItem { [weak self] in self?.flush() }
        flushItem = item
        queue.asyncAfter(deadline: .now() + debounce, execute: item)
    }

    private func flush() {
        guard stream != nil, !pending.isEmpty else { return }
        let batch = pending
        pending.removeAll()
        handler?(batch)
        continuation?.yield(batch)
    }
}
