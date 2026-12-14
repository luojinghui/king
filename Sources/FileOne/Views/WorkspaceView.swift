import SwiftUI
import FileOneCore

enum LayoutMetrics {
    static let trafficLightsWidth: CGFloat = 78
    static let tabRowHeight: CGFloat = 38
    static let pathRowHeight: CGFloat = 40
    static let outlineWidth: CGFloat = 220
    /// Smallest content width considered readable before side columns give way.
    static let minContentWidth: CGFloat = 440
    static let dividerHitWidth: CGFloat = 8
    /// Page width of Markdown and PDF at 100% zoom. Zoom scales it; narrower viewports reflow into it.
    static let pageWidth: CGFloat = 1208
}

/// Effective column layout for a given window width. User preferences stay untouched;
/// columns that don't fit are hidden temporarily: sidebar first, then Files, then the outline.
struct ColumnLayout: Equatable {
    var showSidebar: Bool
    var sidebarWidth: CGFloat
    var sidebarFits: Bool
    var showFiles: Bool
    var filesWidth: CGFloat
    var showOutline: Bool

    @MainActor init(width: CGFloat, settings: AppSettings, workspace: Workspace, hasOutline: Bool) {
        sidebarFits = width >= AppSettings.minSidebarWidth + LayoutMetrics.minContentWidth
        showSidebar = (settings.sidebarVisible && sidebarFits) || workspace.sidebarTemporarilyShown
        sidebarWidth = showSidebar
            ? min(settings.sidebarWidth, max(AppSettings.minSidebarWidth, width - LayoutMetrics.minContentWidth))
            : 0
        var remaining = width - sidebarWidth
        showFiles = workspace.filesVisible && remaining - AppSettings.minFilesWidth >= LayoutMetrics.minContentWidth
        filesWidth = showFiles
            ? min(settings.filesWidth, max(AppSettings.minFilesWidth, remaining - LayoutMetrics.minContentWidth))
            : 0
        remaining -= filesWidth
        showOutline = settings.outlineVisible && hasOutline
            && remaining - LayoutMetrics.outlineWidth >= LayoutMetrics.minContentWidth
    }
}

struct WorkspaceView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    @State private var renameText = ""
    @State private var lastSidebarFits = true

    var body: some View {
        Group {
            if workspace.isReading, let session = workspace.active {
                ReaderView(workspace: workspace, session: session, settings: settings)
            } else {
                GeometryReader { geo in
                    let layout = ColumnLayout(width: geo.size.width, settings: settings, workspace: workspace,
                                              hasOutline: workspace.active?.hasOutline ?? false)
                    mainLayout(layout)
                        .onChange(of: layout.sidebarFits) { _, fits in
                            if fits { workspace.sidebarTemporarilyShown = false }
                        }
                }
            }
        }
        .background(WindowAccessor(workspace: workspace))
        .ignoresSafeArea()
        .sheet(isPresented: $workspace.showNewFile) {
            NewFileSheet(workspace: workspace, directory: settings.newFileDirectory)
        }
        .alert("Rename", isPresented: Binding(get: { workspace.renameTarget != nil },
                                               set: { if !$0 { workspace.renameTarget = nil } })) {
            TextField("Name", text: $renameText)
            Button("Rename") {
                if let url = workspace.renameTarget { workspace.rename(url, to: renameText) }
                workspace.renameTarget = nil
            }
            .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) { workspace.renameTarget = nil }
        } message: {
            Text("Enter a new name, including the extension.")
        }
        .onChange(of: workspace.renameTarget) { _, url in renameText = url?.lastPathComponent ?? "" }
        .alert("King", isPresented: Binding(get: { workspace.errorMessage != nil },
                                                set: { if !$0 { workspace.errorMessage = nil } })) {
            Button("OK", role: .cancel) { workspace.errorMessage = nil }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
    }

    @ViewBuilder
    private func mainLayout(_ layout: ColumnLayout) -> some View {
        HStack(spacing: 0) {
            if layout.showSidebar {
                VStack(spacing: 0) {
                    HStack(spacing: 0) {
                        Spacer().frame(width: LayoutMetrics.trafficLightsWidth)
                        sidebarToggle(layout)
                        Spacer(minLength: 0)
                    }
                    .frame(height: LayoutMetrics.tabRowHeight)
                    .background(WindowDragArea())
                    SidebarView(workspace: workspace, settings: settings)
                }
                .frame(width: layout.sidebarWidth)
                .background(Color.sidebarBackground)
                ColumnDivider(label: "Sidebar width", currentWidth: layout.sidebarWidth,
                              range: AppSettings.minSidebarWidth...AppSettings.maxSidebarWidth,
                              direction: 1) { settings.sidebarWidth = $0 }
            }
            VStack(spacing: 0) {
                topRow(layout)
                HStack(spacing: 0) {
                    VStack(spacing: 0) {
                        if let session = workspace.active {
                            pathRow(session, layout: layout)
                            DocumentBanners(session: session, workspace: workspace)
                            HStack(spacing: 0) {
                                contentViewport(session)
                                if layout.showOutline {
                                    OutlineColumn(session: session) { settings.outlineVisible = false }
                                        .frame(width: LayoutMetrics.outlineWidth)
                                }
                            }
                        } else {
                            EmptyWorkspaceView(workspace: workspace)
                        }
                    }
                    .frame(maxWidth: .infinity)
                    if layout.showFiles {
                        ColumnDivider(label: "Files width", currentWidth: layout.filesWidth,
                                      range: AppSettings.minFilesWidth...AppSettings.maxFilesWidth,
                                      direction: -1) { settings.filesWidth = $0 }
                    }
                    // Kept mounted while hidden: showing Files again doesn't rebuild the tree or
                    // jump its scroll position.
                    // Hidden, it keeps its real width (clipped to zero), so showing it needs no
                    // relayout of the rows.
                    FilesPanel(workspace: workspace, tree: workspace.fileTree, isVisible: layout.showFiles)
                        .frame(width: (layout.showFiles ? layout.filesWidth : settings.filesWidth) - 1)
                        .frame(width: layout.showFiles ? layout.filesWidth - 1 : 0, alignment: .leading)
                        .clipped()
                        .opacity(layout.showFiles ? 1 : 0)
                        .allowsHitTesting(layout.showFiles)
                        .accessibilityHidden(!layout.showFiles)
                        .disabled(!layout.showFiles)
                }
            }
            .background(Color.contentBackground)
        }
    }

    private func sidebarToggle(_ layout: ColumnLayout) -> some View {
        IconButton(symbol: "sidebar.left", label: layout.showSidebar ? "Hide Sidebar" : "Show Sidebar", size: 30) {
            toggleSidebar(layout)
        }
    }

    private func toggleSidebar(_ layout: ColumnLayout) {
        if layout.showSidebar {
            if workspace.sidebarTemporarilyShown { workspace.sidebarTemporarilyShown = false }
            else { settings.sidebarVisible = false }
        } else if layout.sidebarFits {
            settings.sidebarVisible = true
        } else {
            workspace.sidebarTemporarilyShown = true
        }
    }

    // MARK: Rows

    private func topRow(_ layout: ColumnLayout) -> some View {
        HStack(spacing: 6) {
            if !layout.showSidebar {
                Spacer().frame(width: LayoutMetrics.trafficLightsWidth)
                sidebarToggle(layout)
            }
            HStack(spacing: 0) {
                IconButton(symbol: "chevron.left", label: "Back", size: 28, disabled: !workspace.canGoBack) {
                    workspace.goBack()
                }
                IconButton(symbol: "chevron.right", label: "Forward", size: 28, disabled: !workspace.canGoForward) {
                    workspace.goForward()
                }
            }
            TabBarView(workspace: workspace)
                .frame(maxWidth: .infinity)
                .layoutPriority(-1)
            toolbarActions(layout)
        }
        .padding(.leading, layout.showSidebar ? 10 : 0)
        .padding(.trailing, 12)
        .frame(height: LayoutMetrics.tabRowHeight)
        .background(WindowDragArea())
    }

    @ViewBuilder
    private func toolbarActions(_ layout: ColumnLayout) -> some View {
        let session = workspace.active
        HStack(spacing: 4) {
            if let session, session.isManualEditing, session.editsInPlace {
                DoneEditingButton(size: 28) { workspace.finishEditing(session) }
            } else if let session, session.isManualEditing {
                Button("Cancel") { workspace.cancelEditing(session) }
                    .controlSize(.small)
                    .accessibilityHint("Discards edits and returns to viewing")
                Button("Save") { workspace.save(session) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Saves to the original file")
            } else if let session, session.canEdit, !session.isLive {
                IconButton(symbol: "square.and.pencil", label: "Edit (⌘E)", size: 32, symbolSize: 18, weight: .medium) {
                    workspace.beginEditing(session)
                }
            }
            if let session, session.canEdit, !session.isLive {
                // Separates document actions from the window controls on the right.
                Rectangle()
                    .fill(Color.primary.opacity(0.12))
                    .frame(width: 1, height: 18)
                    .padding(.horizontal, 6)
                    .accessibilityHidden(true)
            }
            if session != nil {
                IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Full Screen Reading", size: 32) {
                    workspace.enterReading()
                }
            }
            IconButton(symbol: layout.showFiles ? "folder.fill" : "folder",
                       label: layout.showFiles ? "Hide Files" : "Show Files", size: 32, isOn: layout.showFiles) {
                workspace.filesVisible = !layout.showFiles
            }
        }
        .fixedSize()
    }

    private func pathRow(_ session: DocumentSession, layout: ColumnLayout) -> some View {
        HStack(spacing: 8) {
            PathBarView(session: session)
            Spacer(minLength: 8)
            if session.kind == .html {
                IconButton(symbol: "globe", label: "Open in Browser", size: 28) {
                    FileService.openWithDefaultApp(session.url)
                }
            }
            if session.kind == .json && session.isEditing {
                Button { session.formatJSONDraft() } label: {
                    Label("Format", systemImage: "chevron.left.forwardslash.chevron.right")
                }
                .buttonStyle(.borderless)
                .keyboardShortcut("f", modifiers: [.command, .shift])
                .hoverTip("Format the draft (⇧⌘F). Undo restores the original text.")
            }
            if let info = session.viewerInfo, [.image, .pdf].contains(session.kind) {
                Text(info)
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(info)
            }
            if [.image, .pdf, .media, .document, .binary].contains(session.kind) {
                IconButton(symbol: "arrow.up.forward.app", label: "Open in Default App", size: 28) {
                    FileService.openWithDefaultApp(session.url)
                }
            }
            if session.hasOutline && !layout.showOutline && !settings.outlineVisible {
                IconButton(symbol: "list.bullet", label: "Show Outline", size: 28) { settings.outlineVisible = true }
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 16)
        .frame(height: LayoutMetrics.pathRowHeight)
    }

    private func contentViewport(_ session: DocumentSession) -> some View {
        ZStack(alignment: .bottomTrailing) {
            DocumentContentView(session: session)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if session.kind.supportsZoom {
                CornerZoomPill(zoom: session.zoom) { workspace.setZoom($0, for: session) }
            }
        }
        .background(PinchZoomCatcher(zoom: session.zoom, enabled: session.kind.supportsZoom) {
            workspace.setZoom($0, for: session)
        })
        .clipped()
    }
}

/// Drag handle between two columns. `direction` is +1 when the resized column is on the left
/// (dragging right widens it) and -1 when it's on the right. Stops at the range limits.
private struct ColumnDivider: View {
    let label: String
    let currentWidth: CGFloat
    let range: ClosedRange<CGFloat>
    let direction: CGFloat
    let setWidth: (CGFloat) -> Void
    @State private var dragStart: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(hovering || dragStart != nil ? 0.18 : 0.08))
            .frame(width: 1)
            .overlay {
                Color.clear
                    .frame(width: LayoutMetrics.dividerHitWidth)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        hovering = inside
                        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 1, coordinateSpace: .global)
                            .onChanged { value in
                                if dragStart == nil { dragStart = currentWidth }
                                let proposed = (dragStart ?? currentWidth) + direction * value.translation.width
                                setWidth(clamp(proposed))
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(currentWidth)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: setWidth(clamp(currentWidth + 20))
                case .decrement: setWidth(clamp(currentWidth - 20))
                @unknown default: break
                }
            }
    }

    private func clamp(_ w: CGFloat) -> CGFloat { min(max(w, range.lowerBound), range.upperBound) }
}

private struct EmptyWorkspaceView: View {
    let workspace: Workspace

    var body: some View {
        VStack(spacing: 0) {
            if !workspace.missingFromSession.isEmpty {
                ForEach(workspace.missingFromSession, id: \.path) { ref in
                    Banner(symbol: "exclamationmark.triangle.fill", tint: .orange,
                           text: "“\(ref.url.lastPathComponent)” from your last session can't be found.") {
                        Button("Locate…") { workspace.locateMissingSessionFile(ref) }
                        Button("Dismiss") { workspace.missingFromSession.removeAll { $0 == ref } }
                    }
                }
            }
            VStack(spacing: 14) {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 40, weight: .light))
                    .foregroundStyle(.tertiary)
                Text("No File Open").font(.title2.weight(.semibold))
                Text("Open a file from Finder, Projects or Recents, or create a new one.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 10) {
                    Button("Open File…") { workspace.showOpenPanel() }
                        .keyboardShortcut(.defaultAction)
                    Button("New File") { workspace.showNewFile = true }
                }
                .controlSize(.large)
                .padding(.top, 6)
            }
            .padding(40)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// Full-screen reading: content, optional outline, outline toggle and an icon-only exit.
struct ReaderView: View {
    @Bindable var workspace: Workspace
    @Bindable var session: DocumentSession
    @Bindable var settings: AppSettings

    /// Reading column width, or nil when the content centers its own page (Markdown keeps the web view
    /// full width so its scrollbar stays at the window edge; PDF sizes its pages itself; HTML fills).
    static func columnWidth(for kind: FileKind, zoom: Double, withOutline: Bool) -> CGFloat? {
        let page = LayoutMetrics.pageWidth
        switch kind {
        case .markdown: return withOutline ? page * zoom : nil
        case .code, .json, .text: return page * max(zoom, 1)
        // HTML pages paint their own background and layout, so they fill the whole area.
        case .html, .image, .pdf, .media, .document, .binary: return nil
        }
    }

    var body: some View {
        let showOutline = session.hasOutline && settings.outlineVisibleInReader
        let column = Self.columnWidth(for: session.kind, zoom: session.zoom, withOutline: showOutline)
        ZStack(alignment: .topTrailing) {
            HStack(alignment: .top, spacing: 24) {
                DocumentContentView(session: session, reading: true)
                    .frame(maxWidth: column ?? .infinity, maxHeight: .infinity)
                if showOutline {
                    OutlineColumn(session: session) { settings.outlineVisibleInReader = false }
                        .frame(width: 240)
                        .padding(.top, 64)
                }
            }
            // Content and outline stay together, centered on wide screens.
            .frame(maxWidth: column.map { $0 + (showOutline ? 264 : 0) } ?? .infinity)
            .frame(maxWidth: .infinity)
            // HTML pages paint their own background edge to edge; a top inset would show a band of
            // the reader background above them.
            .padding(.top, session.kind == .html ? 0 : 20)
            .background(PinchZoomCatcher(zoom: session.zoom, enabled: session.kind.supportsZoom) {
                workspace.setZoom($0, for: session)
            })

            HStack(spacing: 4) {
                if session.editsInPlace && session.canEdit {
                    if session.isEditing {
                        DoneEditingButton(size: 28) { workspace.toggleEditing(session) }
                    } else {
                        IconButton(symbol: "square.and.pencil", label: "Edit (⌘E)", size: 32, symbolSize: 18, weight: .medium) {
                            workspace.toggleEditing(session)
                        }
                    }
                }
                if session.hasOutline {
                    IconButton(symbol: "list.bullet", label: showOutline ? "Hide Outline" : "Show Outline",
                               size: 32, isOn: showOutline) {
                        settings.outlineVisibleInReader.toggle()
                    }
                }
                IconButton(symbol: "arrow.down.right.and.arrow.up.left", label: "Exit Full Screen (Esc)", size: 32) {
                    workspace.exitReading()
                }
            }
            .padding(.top, 18)
            .padding(.trailing, 24)
        }
        .overlay(alignment: .bottomTrailing) {
            if session.kind.supportsZoom {
                CornerZoomPill(zoom: session.zoom) { workspace.setZoom($0, for: session) }
            }
        }
        .background(Color.contentBackground)
        .background(EscapeKeyMonitor { workspace.exitReading() })
    }
}

/// Esc exits reading even when a web view or text view has keyboard focus.
private struct EscapeKeyMonitor: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> MonitorView {
        let v = MonitorView()
        v.action = action
        return v
    }

    func updateNSView(_ v: MonitorView, context: Context) { v.action = action }

    final class MonitorView: NSView {
        var action: (() -> Void)?
        private var monitor: Any?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
                guard let self, event.window === self.window, event.keyCode == 53,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else { return event }
                self.action?()
                return nil
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
