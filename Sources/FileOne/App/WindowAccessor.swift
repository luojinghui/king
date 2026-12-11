import SwiftUI
import AppKit

/// Configures the hosting NSWindow: chrome, traffic-light position, close handling, full-screen events.
struct WindowAccessor: NSViewRepresentable {
    let workspace: Workspace

    func makeNSView(context: Context) -> AccessorView {
        let v = AccessorView()
        v.workspace = workspace
        return v
    }

    func updateNSView(_ nsView: AccessorView, context: Context) {
        nsView.positionTrafficLights()
    }

    final class AccessorView: NSView {
        weak var workspace: Workspace?
        private var observers: [NSObjectProtocol] = []
        private let closeHandler = CloseHandler()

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
            window.setFrameAutosaveName("FileOneMainWindow")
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
            observers.append(center.addObserver(forName: NSWindow.didExitFullScreenNotification, object: window,
                                                queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.workspace?.windowDidExitFullScreen() }
                self?.positionTrafficLights()
            })
            DispatchQueue.main.async { self.positionTrafficLights() }
        }

        /// Centers the window controls vertically in the 38 pt tab row.
        func positionTrafficLights() {
            guard let window, !window.styleMask.contains(.fullScreen),
                  let close = window.standardWindowButton(.closeButton),
                  let titlebar = close.superview, let container = titlebar.superview else { return }
            let height = LayoutMetrics.tabRowHeight
            let frame = NSRect(x: container.frame.minX, y: window.frame.height - height,
                               width: container.frame.width, height: height)
            if container.frame != frame { container.frame = frame }
            for type in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
                guard let button = window.standardWindowButton(type) else { continue }
                let y = (titlebar.frame.height - button.frame.height) / 2
                if abs(button.frame.minY - y) > 0.5 { button.setFrameOrigin(NSPoint(x: button.frame.minX, y: y)) }
            }
        }

        deinit { observers.forEach(NotificationCenter.default.removeObserver) }
    }

    /// Asks about unsaved drafts before the window closes.
    final class CloseHandler: NSObject {
        weak var workspace: Workspace?

        @objc func performClose(_ sender: Any?) {
            MainActor.assumeIsolated {
                guard let workspace, let window = workspace.window else { return }
                if workspace.confirmCloseAll() { window.close() }
            }
        }
    }
}
