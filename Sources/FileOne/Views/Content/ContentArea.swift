import SwiftUI
import AppKit
import FileOneCore

/// Chooses the viewer or editor for the active tab.
struct DocumentContentView: View {
    @Bindable var session: DocumentSession
    /// Full-screen reading always shows the preview, using the draft snapshot when there is one.
    var reading = false

    var body: some View {
        Group {
            if let error = session.loadError {
                MessageView(symbol: "exclamationmark.triangle", title: "Couldn't open “\(session.displayName)”",
                            message: error) {
                    Button("Try Again") { session.load() }
                    Button("Open in Default App") { FileService.openWithDefaultApp(session.url) }
                }
            } else if session.isEditing && !reading {
                CodeTextView(session: session, text: "", editable: true, language: session.kind.language,
                             lineNumbers: session.kind != .text, wraps: true, zoom: session.zoom,
                             jumpLine: session.editorJumpLine)
                    .id("edit-\(session.id)-\(session.contentVersion)")
            } else {
                viewer
            }
        }
    }

    @ViewBuilder private var viewer: some View {
        switch session.kind {
        case .markdown:
            let source = reading && session.draft != nil
                ? MarkdownRenderer.render(session.draft!).html
                : (session.renderedMarkdown ?? "")
            WebContentView(session: session, source: source, isMarkdown: true, zoom: session.zoom,
                           version: session.contentVersion, pendingLocation: session.pendingLocation,
                           centered: reading)
        case .html:
            WebContentView(session: session, source: session.previewText(useDraft: reading),
                           isMarkdown: false, zoom: session.zoom, version: session.contentVersion,
                           pendingLocation: session.pendingLocation)
        case .json:
            let source = reading ? session.previewText(useDraft: true) : session.text
            let pretty = reading ? (try? JSONFormatter.format(source).get()) : session.jsonDisplay
            CodeTextView(session: session, text: pretty ?? source, editable: false, language: .json,
                         lineNumbers: true, wraps: true, zoom: session.zoom, jumpLine: nil)
                .id("view-\(session.id)")
        case .code(let lang):
            CodeTextView(session: session, text: session.previewText(useDraft: reading), editable: false,
                         language: lang, lineNumbers: true, wraps: true, zoom: session.zoom, jumpLine: nil)
                .id("view-\(session.id)")
        case .text:
            CodeTextView(session: session, text: session.previewText(useDraft: reading), editable: false,
                         language: nil, lineNumbers: false, wraps: true, zoom: session.zoom, jumpLine: nil)
                .id("view-\(session.id)")
        case .image:
            ImageContentView(session: session)
        case .pdf:
            PDFContentView(session: session, zoom: session.zoom, version: session.contentVersion)
        case .media:
            MediaPlayerView(url: session.url, version: session.contentVersion)
        case .document:
            QuickLookView(url: session.url, version: session.contentVersion)
        case .binary:
            UnsupportedFileView(session: session)
        }
    }
}

struct MessageView<Actions: View>: View {
    let symbol: String
    let title: String
    let message: String
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
            Text(title).font(.title3.weight(.semibold)).multilineTextAlignment(.center)
            Text(message).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
            HStack { actions }.padding(.top, 4)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Banners for disk conflicts, save errors and JSON problems above the content.
struct DocumentBanners: View {
    @Bindable var session: DocumentSession
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            if session.conflict == .missing {
                Banner(symbol: "exclamationmark.triangle.fill", tint: .orange,
                       text: "“\(session.displayName)” was moved or deleted. Your open content is kept.") {
                    Button("Save As…") { workspace.saveAs(session) }
                    Button("Close Tab") { workspace.close(session, force: !session.isDirty) }
                }
            } else if session.conflict == .changedOnDisk {
                Banner(symbol: "arrow.triangle.2.circlepath", tint: .orange,
                       text: "This file was changed by another application. Your draft is kept.") {
                    Button("Reload from Disk") { workspace.reloadFromDisk(session) }
                    Button("Keep My Draft") { workspace.keepDraftAfterConflict(session) }
                }
            }
            if let error = session.saveError {
                Banner(symbol: "xmark.octagon.fill", tint: .red, text: error) {
                    Button("Try Again") { workspace.save(session) }
                    Button("Save As…") { workspace.saveAs(session) }
                    Button("Dismiss") { session.saveError = nil }
                }
            }
            if session.kind == .json, let issue = session.jsonIssue {
                Banner(symbol: "exclamationmark.circle.fill", tint: .yellow,
                       text: "Invalid JSON — \(issue.localizedDescription)" + (session.isEditing ? "" : ". Showing the original text.")) {
                    if session.isEditing {
                        Button("Go to Line") { session.editorJumpLine = issue.line }
                    }
                }
            }
        }
    }
}

struct Banner<Actions: View>: View {
    let symbol: String
    let tint: Color
    let text: String
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).foregroundStyle(tint)
            Text(text).font(.callout).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
            actions.controlSize(.small)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(tint.opacity(0.10))
        .overlay(alignment: .bottom) { Divider() }
        .accessibilityElement(children: .contain)
    }
}

/// Rounded percentage pill anchored to the bottom-right of the content viewport. Click resets to 100%.
struct ZoomPill: View {
    let zoom: Double
    let reset: () -> Void

    var body: some View {
        Button(action: reset) {
            Text("\(Int((zoom * 100).rounded()))%")
                .font(.system(size: 12, weight: .medium).monospacedDigit())
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minWidth: 54, minHeight: 26)
                .background(.regularMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hoverTip("Reset zoom to 100%")
        .accessibilityLabel("Zoom \(Int((zoom * 100).rounded())) percent")
        .accessibilityHint("Resets zoom to 100 percent")
    }
}

/// Captures trackpad pinch inside its bounds and reports a continuous scale.
struct PinchZoomCatcher: NSViewRepresentable {
    let zoom: Double
    var enabled = true
    let onChange: (Double) -> Void

    func makeNSView(context: Context) -> CatcherView {
        let v = CatcherView()
        v.handler = onChange
        v.currentZoom = zoom
        v.enabled = enabled
        return v
    }

    func updateNSView(_ v: CatcherView, context: Context) {
        v.handler = onChange
        v.currentZoom = zoom
        v.enabled = enabled
    }

    final class CatcherView: NSView {
        var handler: ((Double) -> Void)?
        var currentZoom = 1.0
        var enabled = true
        private var monitor: Any?
        private var gestureStart = 1.0
        private var cumulative = 1.0

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .magnify) { [weak self] event in
                guard let self, self.enabled, let window = self.window, event.window === window,
                      !self.isHiddenOrHasHiddenAncestor else {
                    return event
                }
                let p = self.convert(event.locationInWindow, from: nil)
                guard self.bounds.contains(p) else { return event }
                if event.phase == .began || event.phase == .mayBegin {
                    self.gestureStart = self.currentZoom
                    self.cumulative = 1.0
                }
                self.cumulative *= (1 + event.magnification)
                let value = min(max(self.gestureStart * self.cumulative, 0.8), 1.5)
                // Snap the result to whole percent steps.
                self.handler?((value * 100).rounded() / 100)
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}

/// Zoom pill that takes no space: it appears when the pointer reaches the bottom-right corner of the
/// content viewport, or briefly after the zoom changes, and otherwise stays hidden.
struct CornerZoomPill: View {
    let zoom: Double
    let reset: () -> Void
    @State private var cornerHovered = false
    @State private var pillHovered = false
    @State private var recentlyChanged = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            CornerHoverTracker { cornerHovered = $0 }
                .frame(width: 180, height: 96)
                .allowsHitTesting(false)
            ZoomPill(zoom: zoom, reset: reset)
                .onHover { pillHovered = $0 }
                .padding(16)
                .opacity(cornerHovered || pillHovered || recentlyChanged ? 1 : 0)
                .allowsHitTesting(cornerHovered || pillHovered || recentlyChanged)
                .animation(.easeOut(duration: 0.15), value: cornerHovered || pillHovered || recentlyChanged)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .onChange(of: zoom) { _, _ in
            recentlyChanged = true
            hideTask?.cancel()
            hideTask = Task {
                try? await Task.sleep(for: .milliseconds(1400))
                if !Task.isCancelled { recentlyChanged = false }
            }
        }
    }
}

/// Reports pointer enter/exit for its frame without intercepting clicks or scrolling,
/// so the content underneath (web view, text view) keeps working.
struct CornerHoverTracker: NSViewRepresentable {
    let onHover: (Bool) -> Void

    func makeNSView(context: Context) -> TrackerView {
        let v = TrackerView()
        v.onHover = onHover
        return v
    }

    func updateNSView(_ v: TrackerView, context: Context) { v.onHover = onHover }

    final class TrackerView: NSView {
        var onHover: ((Bool) -> Void)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: nil))
        }

        override func mouseEntered(with event: NSEvent) { onHover?(true) }
        override func mouseExited(with event: NSEvent) { onHover?(false) }
    }
}
