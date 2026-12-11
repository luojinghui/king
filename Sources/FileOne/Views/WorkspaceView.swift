import SwiftUI
import FileOneCore

enum LayoutMetrics {
    static let trafficLightsWidth: CGFloat = 78
    static let tabRowHeight: CGFloat = 38
    static let pathRowHeight: CGFloat = 40
    static let filesWidth: CGFloat = 224
    static let outlineWidth: CGFloat = 220
    /// Smallest content width considered readable before side columns give way.
    static let minContentWidth: CGFloat = 440
    static let dividerHitWidth: CGFloat = 8
}

/// Effective column layout for a given window width. User preferences stay untouched;
/// columns that don't fit are hidden temporarily: sidebar first, then Files, then the outline.
struct ColumnLayout: Equatable {
    var showSidebar: Bool
    var sidebarWidth: CGFloat
    var sidebarFits: Bool
    var showFiles: Bool
    var showOutline: Bool

    @MainActor init(width: CGFloat, settings: AppSettings, workspace: Workspace, hasOutline: Bool) {
        sidebarFits = width >= AppSettings.minSidebarWidth + LayoutMetrics.minContentWidth
        showSidebar = (settings.sidebarVisible && sidebarFits) || workspace.sidebarTemporarilyShown
        sidebarWidth = showSidebar
            ? min(settings.sidebarWidth, max(AppSettings.minSidebarWidth, width - LayoutMetrics.minContentWidth))
            : 0
        var remaining = width - sidebarWidth
        showFiles = workspace.filesVisible && remaining - LayoutMetrics.filesWidth >= LayoutMetrics.minContentWidth
        if showFiles { remaining -= LayoutMetrics.filesWidth }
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
        .alert("FileOne", isPresented: Binding(get: { workspace.errorMessage != nil },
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
                    SidebarView(workspace: workspace)
                }
                .frame(width: layout.sidebarWidth)
                .background(Color.sidebarBackground)
                SidebarDivider(settings: settings, currentWidth: layout.sidebarWidth)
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
                        Rectangle().fill(Color.primary.opacity(0.08)).frame(width: 1)
                        FilesPanel(workspace: workspace, tree: workspace.fileTree)
                            .frame(width: LayoutMetrics.filesWidth - 1)
                    }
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
            if let session, session.isEditing {
                Button("Cancel") { workspace.cancelEditing(session) }
                    .controlSize(.small)
                    .accessibilityHint("Discards edits and returns to viewing")
                Button("Save") { workspace.save(session) }
                    .controlSize(.small)
                    .buttonStyle(.borderedProminent)
                    .accessibilityHint("Saves to the original file")
            } else if let session, session.canEdit {
                IconButton(symbol: "square.and.pencil", label: "Edit (⌘E)", size: 32, weight: .semibold) {
                    workspace.beginEditing(session)
                }
            }
            IconButton(symbol: "arrow.up.left.and.arrow.down.right", label: "Full Screen Reading", size: 32,
                       disabled: session == nil) {
                workspace.enterReading()
            }
            AppearanceMenu(settings: settings)
            SettingsButton()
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
                Button { FileService.openWithDefaultApp(session.url) } label: {
                    Label("Open in Browser", systemImage: "globe")
                }
                .buttonStyle(.borderless)
                .hoverTip("Open the saved file in your default browser")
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
                Button { FileService.openWithDefaultApp(session.url) } label: {
                    Label("Open in Default App", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderless)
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
                CornerZoomPill(zoom: session.zoom) { workspace.setZoom(1, for: session) }
            }
        }
        .background(PinchZoomCatcher(zoom: session.zoom, enabled: session.kind.supportsZoom) {
            workspace.setZoom($0, for: session)
        })
        .clipped()
    }
}

/// Drag handle between the sidebar and the content. Stops at the minimum width.
private struct SidebarDivider: View {
    @Bindable var settings: AppSettings
    let currentWidth: CGFloat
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
                                let proposed = (dragStart ?? currentWidth) + value.translation.width
                                settings.sidebarWidth = min(max(proposed, AppSettings.minSidebarWidth), AppSettings.maxSidebarWidth)
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel("Sidebar width")
            .accessibilityValue("\(Int(currentWidth)) points")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: settings.sidebarWidth = min(settings.sidebarWidth + 20, AppSettings.maxSidebarWidth)
                case .decrement: settings.sidebarWidth = max(settings.sidebarWidth - 20, AppSettings.minSidebarWidth)
                @unknown default: break
                }
            }
    }
}

private struct AppearanceMenu: View {
    @Bindable var settings: AppSettings

    var body: some View {
        Menu {
            Picker("Appearance", selection: $settings.appearance) {
                ForEach(AppearanceMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            Image(systemName: "circle.lefthalf.filled")
                .font(.system(size: 16))
                .foregroundStyle(Color.primary.opacity(0.78))
                .frame(width: 32, height: 29)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .hoverTip("Appearance: \(settings.appearance.title)")
        .accessibilityLabel("Appearance")
        .accessibilityValue(settings.appearance.title)
    }
}

private struct SettingsButton: View {
    @State private var hovering = false

    var body: some View {
        SettingsLink {
            Image(systemName: "gearshape")
                .font(.system(size: 16))
                .foregroundStyle(Color.primary.opacity(0.78))
                .frame(width: 32, height: 29)
                .background(hovering ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 7))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }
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

    /// Reading column width at 100% zoom. Zooming in widens it proportionally; zooming out keeps it.
    static func columnWidth(for kind: FileKind) -> CGFloat? {
        switch kind {
        case .markdown: return 824          // ~760px text column plus page margins
        case .code, .json, .text: return 900
        case .html: return 1100              // web pages need room for their own layout
        case .image, .pdf, .media, .document, .binary: return nil
        }
    }

    var body: some View {
        let showOutline = session.hasOutline && settings.outlineVisibleInReader
        let column = Self.columnWidth(for: session.kind).map { $0 * max(session.zoom, 1) }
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
            .padding(.top, 20)
            .background(PinchZoomCatcher(zoom: session.zoom, enabled: session.kind.supportsZoom) {
                workspace.setZoom($0, for: session)
            })

            HStack(spacing: 10) {
                if session.hasOutline {
                    ReaderButton(symbol: "list.bullet", label: showOutline ? "Hide Outline" : "Show Outline",
                                 isOn: showOutline) {
                        settings.outlineVisibleInReader.toggle()
                    }
                }
                ReaderButton(symbol: "arrow.down.right.and.arrow.up.left", label: "Exit Full Screen (Esc)", isOn: false) {
                    workspace.exitReading()
                }
            }
            .padding(.top, 18)
            .padding(.trailing, 24)
        }
        .overlay(alignment: .bottomTrailing) {
            if session.kind.supportsZoom {
                CornerZoomPill(zoom: session.zoom) { workspace.setZoom(1, for: session) }
            }
        }
        .background(Color.contentBackground)
        .background(EscapeKeyMonitor { workspace.exitReading() })
    }
}

private struct ReaderButton: View {
    let symbol: String
    let label: String
    let isOn: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(isOn ? Color.accentColor : .primary)
                .frame(width: 34, height: 34)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 9))
                .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(Color.primary.opacity(hovering ? 0.25 : 0.12)))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(label)
        .accessibilityLabel(label)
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
