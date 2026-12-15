import SwiftUI
import AppKit

/// Configures the hosting NSWindow: chrome, traffic-light position, close handling, full-screen
/// events. In focus mode the traffic lights hide and reappear when the pointer is in the
/// top-left corner.
struct WindowAccessor: NSViewRepresentable {
    let workspace: Workspace
    let focusMode: Bool

    func makeNSView(context: Context) -> AccessorView {
        let v = AccessorView()
        v.workspace = workspace
        return v
    }

    func updateNSView(_ nsView: AccessorView, context: Context) {
        nsView.focusMode = focusMode
        nsView.positionTrafficLights()
    }

    final class AccessorView: NSView {
        weak var workspace: Workspace?
        private var observers: [NSObjectProtocol] = []
        private let closeHandler = CloseHandler()
        private var mouseMonitor: Any?
        private var lightsRevealed = false
        var focusMode = false {
            didSet { if focusMode != oldValue { lightsRevealed = false; updateTrafficLights() } }
        }

        /// Corner that reveals the window controls in focus mode.
        private static let revealArea = NSSize(width: 110, height: 40)

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            observers.forEach(NotificationCenter.default.removeObserver)
            observers = []
            guard let window else { return }
            MainActor.assumeIsolated {
                workspace?.window = window
                closeHandler.workspace = workspace
            }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.styleMask.insert(.fullSizeContentView)
            window.tabbingMode = .disallowed
            window.minSize = NSSize(width: 520, height: 380)
            window.isMovableByWindowBackground = false
            window.acceptsMouseMovedEvents = true
            WindowPlacement.restore(window)
            installMouseMonitor()
            if let close = window.standardWindowButton(.closeButton) {
                close.target = closeHandler
                close.action = #selector(CloseHandler.performClose(_:))
            }
            let center = NotificationCenter.default
            for name in [NSWindow.didResizeNotification, NSWindow.didEndLiveResizeNotification,
                         NSWindow.didBecomeKeyNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                    self?.positionTrafficLights()
                })
            }
            for name in [NSWindow.didMoveNotification, NSWindow.didEndLiveResizeNotification,
                         NSWindow.didChangeScreenNotification, NSWindow.willCloseNotification] {
                observers.append(center.addObserver(forName: name, object: window, queue: .main) { _ in
                    WindowPlacement.save(window)
                })
            }
            observers.append(center.addObserver(forName: NSWindow.didEnterFullScreenNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.workspace?.isNativeFullScreen = true }
            })
            observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.workspace?.nativeFullScreenDidExit() }
                self?.positionTrafficLights()
                self?.updateTrafficLights()
            })
            DispatchQueue.main.async { self.positionTrafficLights() }
        }

        private func installMouseMonitor() {
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .mouseMoved) { [weak self] event in
                guard let self, self.focusMode, let window = self.window, event.window === window else { return event }
                let p = event.locationInWindow
                let inside = p.x <= Self.revealArea.width && p.y >= window.frame.height - Self.revealArea.height
                if inside != self.lightsRevealed {
                    self.lightsRevealed = inside
                    self.updateTrafficLights()
                }
                return event
            }
        }

        private func updateTrafficLights() {
            guard let window else { return }
            let hidden = focusMode && !lightsRevealed && !window.styleMask.contains(.fullScreen)
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type) else { continue }
                if hidden != (button.alphaValue == 0) {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.15
                        button.animator().alphaValue = hidden ? 0 : 1
                    }
                }
            }
        }

        /// Centers the window controls vertically in the 52 pt toolbar.
        func positionTrafficLights() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            let height = LayoutMetrics.toolbarHeight
            let frame = NSRect(x: container.frame.minX, y: window.frame.height - height,
                               width: container.frame.width, height: height)
            if container.frame != frame { container.frame = frame }
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type) else { continue }
                let y = (titlebar.frame.height - button.frame.height) / 2
                if abs(button.frame.minY - y) > 0.5 { button.setFrameOrigin(NSPoint(x: button.frame.minX, y: y)) }
            }
        }

        deinit {
            observers.forEach(NotificationCenter.default.removeObserver)
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
        }
    }

    /// Remembers where the main window was (screen + top-left corner) and reopens it there at the default size.
    enum WindowPlacement {
        static let defaultSize = NSSize(width: 1360, height: 860)
        private static let key = "MainWindowTopLeft"
        private static var restored = false

        static func save(_ window: NSWindow) {
            guard restored, window.isVisible || window.isMiniaturized,
                  !window.styleMask.contains(.fullScreen) else { return }
            let f = window.frame
            UserDefaults.standard.set(NSStringFromPoint(NSPoint(x: f.minX, y: f.maxY)), forKey: key)
        }

        static func restore(_ window: NSWindow) {
            guard !restored else { return }
            restored = true
            UserDefaults.standard.removeObject(forKey: "NSWindow Frame FileOneMainWindow")
            guard let raw = UserDefaults.standard.string(forKey: key) else { return }
            let topLeft = NSPointFromString(raw)
            let saved = NSRect(x: topLeft.x, y: topLeft.y - defaultSize.height,
                               width: defaultSize.width, height: defaultSize.height)
            // Use the screen the window was mostly on; fall back to the main screen if that display is gone.
            func overlap(_ s: NSScreen) -> CGFloat {
                let r = s.frame.intersection(saved)
                return r.isNull ? 0 : r.width * r.height
            }
            let screen = NSScreen.screens.filter { overlap($0) > 0 }.max { overlap($0) < overlap($1) } ?? NSScreen.main
            guard let visible = screen?.visibleFrame else { return }
            let w = min(defaultSize.width, visible.width), h = min(defaultSize.height, visible.height)
            let x = min(max(topLeft.x, visible.minX), visible.maxX - w)
            let top = min(max(topLeft.y, visible.minY + h), visible.maxY)
            window.setFrame(NSRect(x: x, y: top - h, width: w, height: h), display: false)
        }
    }

    /// Asks about unsaved drafts before the window closes.
    final class CloseHandler: NSObject {
        weak var workspace: Workspace?

        @objc func performClose(_ sender: Any?) {
            MainActor.assumeIsolated { workspace?.closeMainWindow() }
        }
    }
}
