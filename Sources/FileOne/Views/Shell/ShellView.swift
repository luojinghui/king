import SwiftUI
import FileOneCore

/// Effective column layout for a window width (spec 01 §7). User preferences stay untouched;
/// columns that don't fit are hidden temporarily: the inspector first, then the sidebar.
struct ShellLayout: Equatable {
    var showSidebar: Bool
    var sidebarWidth: CGFloat
    var sidebarFits: Bool
    var showInspector: Bool

    @MainActor init(width: CGFloat, settings: AppSettings, workspace: Workspace) {
        let minContent = LayoutMetrics.minContentWidth
        sidebarFits = width >= AppSettings.minSidebarWidth + minContent
        showSidebar = (settings.sidebarVisible && sidebarFits) || workspace.sidebarTemporarilyShown
        sidebarWidth = showSidebar
            ? min(settings.sidebarWidth, max(AppSettings.minSidebarWidth, width - minContent))
            : 0
        showInspector = settings.inspectorVisible
            && width - sidebarWidth - LayoutMetrics.inspectorWidth - 1 >= minContent
    }
}

/// The v7 window: one toolbar row, sidebar, main area (router) and inspector. Focus mode keeps
/// only the main area, whose view identity never changes so scroll and editors survive.
struct ShellView: View {
    @Bindable var workspace: Workspace
    @Bindable var settings: AppSettings
    @State private var showsKeyboardFocus = false
    @State private var renameText = ""
    @State private var aiInputHeight: CGFloat = 96
    var theme = ThemeService.shared

    var body: some View {
        GeometryReader { geo in
            let _ = settings.language
            let layout = ShellLayout(width: geo.size.width, settings: settings, workspace: workspace)
            let focus = workspace.isFocusMode
            VStack(spacing: 0) {
                if !focus {
                    ToolbarView(workspace: workspace, settings: settings, layout: layout,
                                showsKeyboardFocus: showsKeyboardFocus)
                }
                HStack(spacing: 0) {
                    if !focus && layout.showSidebar {
                        SidebarView(workspace: workspace, settings: settings, library: workspace.libraryRoot)
                            .frame(width: layout.sidebarWidth)
                            .background(theme.colors.side.chromeSurface())
                        ColumnDivider(label: L("Sidebar Width", zh: "左栏宽度"), currentWidth: layout.sidebarWidth,
                                      range: AppSettings.minSidebarWidth...AppSettings.maxSidebarWidth) {
                            settings.sidebarWidth = $0
                        }
                    }
                    mainArea
                    if !focus && layout.showInspector {
                        Rectangle().fill(Color.chromeLine).frame(width: 1)
                        InspectorView(workspace: workspace)
                            .frame(width: LayoutMetrics.inspectorWidth)
                            .background(theme.colors.insp.chromeSurface())
                    }
                }
            }
            .onChange(of: layout.sidebarFits) { _, fits in
                if fits { workspace.sidebarTemporarilyShown = false }
            }
        }
        .background(WindowAccessor(workspace: workspace, focusMode: workspace.isFocusMode))
        .background(ShellEventMonitor(handle: handleShellEvent))
        .ignoresSafeArea()
        .background(WindowBackdrop(solid: theme.colors.win))
        .environment(\.kingColors, theme.colors)
        .tint(theme.colors.accent)
        .overlay {
            if workspace.showQuickOpen {
                QuickOpenPanel(workspace: workspace)
            }
        }
        .sheet(item: $workspace.newFileRequest) { request in
            NewFileSheet(workspace: workspace, request: request)
        }
        // Warm the ⌘K index in the background (cached results are usable before it finishes). Wait a few
        // seconds so the rescan doesn't compete with launch work; opening ⌘K earlier refreshes right away.
        .task {
            try? await Task.sleep(for: .seconds(4))
            QuickOpenService.shared.refresh(workspace)
        }
        .alert(L("Rename", zh: "重命名"), isPresented: Binding(get: { workspace.renameTarget != nil },
                                            set: { if !$0 { workspace.renameTarget = nil } })) {
            TextField(L("Name", zh: "名称"), text: $renameText)
            Button(L("Rename", zh: "重命名")) {
                if let url = workspace.renameTarget { workspace.rename(url, to: renameText) }
                workspace.renameTarget = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(L("Cancel", zh: "取消"), role: .cancel) { workspace.renameTarget = nil }
        } message: {
            Text(L("Enter a new name (including the extension).", zh: "输入新名称（包括扩展名）。"))
        }
        .onChange(of: workspace.renameTarget) { _, url in renameText = url?.lastPathComponent ?? "" }
        .alert(L("Rename Project", zh: "重命名项目"), isPresented: Binding(get: { workspace.projectRenameTarget != nil },
                                              set: { if !$0 { workspace.projectRenameTarget = nil } })) {
            TextField(L("Project Name", zh: "项目名称"), text: $renameText)
            Button(L("Rename", zh: "重命名")) {
                if let id = workspace.projectRenameTarget { workspace.renameProject(id, to: renameText) }
                workspace.projectRenameTarget = nil
            }
            .keyboardShortcut(.defaultAction)
            Button(L("Cancel", zh: "取消"), role: .cancel) { workspace.projectRenameTarget = nil }
        } message: {
            Text(L("Changes only the name shown in King. The folder on disk is not renamed.", zh: "只修改在 King 中显示的名称，不会重命名磁盘上的文件夹。"))
        }
        .onChange(of: workspace.projectRenameTarget) { _, id in
            if let id { renameText = workspace.project(id)?.name ?? "" }
        }
        .alert("King", isPresented: Binding(get: { workspace.errorMessage != nil },
                                            set: { if !$0 { workspace.errorMessage = nil } })) {
            Button(L("OK", zh: "好"), role: .cancel) { workspace.errorMessage = nil }
        } message: {
            Text(workspace.errorMessage ?? "")
        }
    }

    private func handleShellEvent(_ event: NSEvent) -> Bool {
        if event.type != .keyDown {
            showsKeyboardFocus = false
        } else if event.keyCode == 48 { // Tab or Shift-Tab
            showsKeyboardFocus = true
        } else if event.keyCode == 53, event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
            return workspace.handleEscape()
        }
        return false
    }

    private var mainArea: some View {
        GeometryReader { geo in
            // The composer floats over the main area; only the document content reserves room for the
            // input (`aiBottomReserve`), so side columns such as the project outline keep their full height.
            routerArea
                .environment(\.aiBottomReserve, aiVisible ? aiInputHeight + AIComposer.bottomInset + 10 : 0)
                .overlay(alignment: .bottom) {
                    if aiVisible, let dock = ai.dock {
                        AIComposer(assistant: ai, conversation: dock, availableHeight: geo.size.height, inputHeight: $aiInputHeight)
                    }
                }
                .overlay(alignment: .top) {
                    AgentToastView(workspace: workspace, assistant: ai)
                        .padding(.top, 12)
                        .animation(.spring(response: 0.3, dampingFraction: 0.85), value: ai.toast)
                }
        }
        .onChange(of: workspace.aiAnchor) { _, anchor in ai.placeDidChange(anchor) }
    }

    private var ai: AIAssistant { AIAssistant.shared }
    private var aiVisible: Bool { ai.isOpen && workspace.aiAnchor != nil }

    private var routerArea: some View {
        ZStack(alignment: .topTrailing) {
            MainRouter(workspace: workspace)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if ai.diffVisible, aiVisible, let dock = ai.dock, let path = dock.primaryDiffPath {
                AIDiffView(conversation: dock, path: path, zoom: workspace.active?.zoom ?? 1) { ai.diffVisible = false }
            }
            if workspace.isFocusMode, let page = workspace.currentBrowsePage {
                BrowseFocusOverlay(workspace: workspace, page: page)
            } else if workspace.isFocusMode, let session = workspace.active {
                FocusModeOverlay(workspace: workspace, session: session)
            }
            if workspace.find.isOpen {
                FindBar(find: workspace.find)
                    .padding(.top, 12)
                    .padding(.trailing, findBarTrailing)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity)
        .background(theme.colors.win)
    }

    /// Left of the floating focus-mode buttons, otherwise at the content's right edge.
    private var findBarTrailing: CGFloat {
        if workspace.isFocusMode, workspace.currentBrowsePage != nil { return 5 * 32 + 16 + 8 }
        guard workspace.isFocusMode, let s = workspace.active else { return 16 }
        return FocusModeOverlay.groupWidth(for: s) + 16 + 8
    }
}

/// Drag handle on the right edge of a column; stops at the range limits (6 pt hit area).
struct ColumnDivider: View {
    let label: String
    let currentWidth: CGFloat
    let range: ClosedRange<CGFloat>
    let setWidth: (CGFloat) -> Void
    @State private var dragStart: CGFloat?
    @State private var hovering = false

    var body: some View {
        Rectangle()
            .fill(hovering || dragStart != nil ? Color.primary.opacity(0.18) : Color.chromeLine)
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
                                setWidth(clamp((dragStart ?? currentWidth) + value.translation.width))
                            }
                            .onEnded { _ in dragStart = nil }
                    )
            }
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue("\(Int(currentWidth)) pt")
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

/// Observe navigation and handle Escape even when a web view or text view has focus.
struct ShellEventMonitor: NSViewRepresentable {
    let handle: (NSEvent) -> Bool

    func makeNSView(context: Context) -> MonitorView {
        let v = MonitorView()
        v.handle = handle
        return v
    }

    func updateNSView(_ v: MonitorView, context: Context) { v.handle = handle }

    final class MonitorView: NSView {
        var handle: ((NSEvent) -> Bool)?
        private var monitor: Any?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let monitor { NSEvent.removeMonitor(monitor); self.monitor = nil }
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown, .rightMouseDown]) { [weak self] event in
                guard let self, let window = self.window, event.window === window, window.attachedSheet == nil else { return event }
                let handled = MainActor.assumeIsolated { self.handle?(event) ?? false }
                return handled ? nil : event
            }
        }

        deinit { if let monitor { NSEvent.removeMonitor(monitor) } }
    }
}
