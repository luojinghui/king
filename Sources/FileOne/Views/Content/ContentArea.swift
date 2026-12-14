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
            } else if session.kind == .markdown {
                // The preview keeps the same identity in both modes; the editor loads on top of it
                // invisibly and fades in once rendered, so entering edit mode never shows a blank page.
                let editorShown = session.isEditing && session.editorReady
                ZStack {
                    viewer
                        .opacity(editorShown ? 0 : 1)
                        .allowsHitTesting(!session.isEditing)
                    if session.isEditing {
                        MarkdownEditorView(session: session, zoom: session.zoom, centered: reading,
                                           jumpLine: session.editorJumpLine)
                            .opacity(editorShown ? 1 : 0)
                    }
                }
                .animation(.easeOut(duration: 0.15), value: editorShown)
            } else if session.isEditing && session.kind != .html && !reading {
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
                           pendingLocation: session.pendingLocation, editing: session.isEditing)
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

/// Rounded zoom control anchored to the bottom-right of the content viewport:
/// − and + step by 5%, clicking the percentage resets to 100%.
struct ZoomPill: View {
    static let range = 0.8...1.5
    static let step = 0.05

    let zoom: Double
    let setZoom: (Double) -> Void

    private var percent: Int { Int((zoom * 100).rounded()) }

    var body: some View {
        HStack(spacing: 0) {
            stepButton("minus", label: "Zoom Out", delta: -Self.step, disabled: zoom <= Self.range.lowerBound + 0.001)
            Button { setZoom(1) } label: {
                Text("\(percent)%")
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(.primary)
                    .frame(minWidth: 40, minHeight: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .hoverTip("Reset zoom to 100%")
            .accessibilityLabel("Zoom \(percent) percent")
            .accessibilityHint("Resets zoom to 100 percent")
            stepButton("plus", label: "Zoom In", delta: Self.step, disabled: zoom >= Self.range.upperBound - 0.001)
        }
        .padding(.horizontal, 4)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12)))
    }

    private func stepButton(_ symbol: String, label: String, delta: Double, disabled: Bool) -> some View {
        ZoomStepButton(symbol: symbol, label: label, disabled: disabled) {
            // Snap to the 5% grid so steps stay round after a pinch.
            let next = ((zoom + delta) / Self.step).rounded() * Self.step
            setZoom(min(max(next, Self.range.lowerBound), Self.range.upperBound))
        }
    }
}

private struct ZoomStepButton: View {
    let symbol: String
    let label: String
    let disabled: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(disabled ? Color.secondary.opacity(0.4) : Color.primary.opacity(0.75))
                .frame(width: 22, height: 22)
                .background(hovering && !disabled ? Color.primary.opacity(0.08) : .clear, in: Circle())
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .onHover { hovering = $0 }
        .hoverTip(label)
        .accessibilityLabel(label)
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

/// Zoom pill anchored to the bottom-right of the content viewport. Always visible; dimmed while the
/// zoom is at 100% and fully opaque when zoomed or hovered.
struct CornerZoomPill: View {
    let zoom: Double
    let setZoom: (Double) -> Void
    @State private var hovered = false

    private var isDefault: Bool { abs(zoom - 1) < 0.001 }

    var body: some View {
        ZoomPill(zoom: zoom, setZoom: setZoom)
            .onHover { hovered = $0 }
            .padding(16)
            .opacity(isDefault && !hovered ? 0.4 : 1)
            .animation(.easeOut(duration: 0.15), value: isDefault && !hovered)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
    }
}
