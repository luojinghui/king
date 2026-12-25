import SwiftUI
import AppKit
import WebKit
import FileOneCore

// MARK: Main area

/// A browser page in the main area: the web view, a load error, or the blank start page.
struct BrowseView: View {
    let workspace: Workspace
    @Bindable var page: BrowsePage
    @Environment(\.aiBottomReserve) private var aiReserve

    var body: some View {
        ZStack {
            if page.isBlank {
                BrowseStartPage(page: page)
            } else {
                BrowseWebHost(page: page)
                    .padding(.bottom, aiReserve)
                if let error = page.loadError {
                    MessageView(symbol: "wifi.exclamationmark", title: L("Couldn’t open page", zh: "无法打开网页"), message: error) {
                        Button(L("Reload", zh: "重新加载")) { page.reload() }
                        Button(L("Edit URL", zh: "编辑网址")) { page.focusAddress() }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.contentBackground)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.contentBackground)
    }
}

/// Empty page shown by ＋: a hint pointing at the address field.
private struct BrowseStartPage: View {
    let page: BrowsePage

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: "globe")
                .font(.ui(size: 40, weight: .light))
                .foregroundStyle(.tertiary)
            Text(L("New Tab", zh: "新标签页")).font(.title3.weight(.semibold))
            Text(L("Enter a URL or search in the address bar at the top, then press Return.", zh: "在顶部地址栏输入网址或搜索内容，按回车打开。"))
                .foregroundStyle(.secondary)
            Button(L("Enter URL ⌘L", zh: "输入网址 ⌘L")) { page.focusAddress() }
                .buttonStyle(.borderedProminent)
                .padding(.top, 4)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Hosts the page's own web view (kept by the page so history and scroll survive navigation).
struct BrowseWebHost: NSViewRepresentable {
    let page: BrowsePage

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ host: NSView, context: Context) {
        let web = page.webView
        for other in host.subviews where other !== web { other.removeFromSuperview() }
        guard web.superview !== host else { return }
        web.removeFromSuperview()
        web.frame = host.bounds
        web.autoresizingMask = [.width, .height]
        host.addSubview(web)
    }
}

// MARK: Toolbar

/// Address field replacing the breadcrumb on browser pages: shows the URL, ⏎ loads what was typed.
struct BrowseAddressBar: View {
    @Bindable var page: BrowsePage
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: symbol)
                .font(.ui(size: 11.5))
                .foregroundStyle(.secondary)
                .frame(width: 14)
            TextField(L("Enter URL or search", zh: "输入网址或搜索"), text: $page.address)
                .textFieldStyle(.plain)
                .font(.ui(size: 12.5))
                .focused($focused)
                .onSubmit {
                    page.submitAddress()
                    focused = false
                }
                .onExitCommand {
                    page.address = page.url?.absoluteString ?? ""
                    focused = false
                }
            if !page.isBlank {
                Button {
                    if page.isLoading { page.stopLoading() } else { page.reload() }
                } label: {
                    Image(systemName: page.isLoading ? "xmark" : "arrow.clockwise")
                        .font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverTip(page.isLoading ? L("Stop loading", zh: "停止加载") : L("Reload ⌘R", zh: "重新加载 ⌘R"))
                .accessibilityLabel(page.isLoading ? L("Stop loading", zh: "停止加载") : L("Reload", zh: "重新加载"))
            }
        }
        .padding(.leading, 9)
        .padding(.trailing, 4)
        .frame(height: 26)
        .frame(minWidth: 200, maxWidth: 460)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(alignment: .bottomLeading) {
            if page.isLoading {
                GeometryReader { geo in
                    Capsule()
                        .fill(Color.accentColor)
                        .frame(width: max(8, geo.size.width * page.progress), height: 2)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                        .animation(.easeOut(duration: 0.2), value: page.progress)
                }
                .padding(.horizontal, 4)
                .allowsHitTesting(false)
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .strokeBorder(focused ? Color.accentColor.opacity(0.6) : .clear, lineWidth: 1.5))
        .onChange(of: page.addressFocusRequest, initial: true) { _, _ in
            guard page.addressFocusRequest > 0 else { return }
            DispatchQueue.main.async { focused = true }
        }
    }

    private var symbol: String {
        guard let scheme = page.url?.scheme?.lowercased() else { return "magnifyingglass" }
        switch scheme {
        case "https": return "lock.fill"
        case "file": return "doc"
        default: return "globe"
        }
    }
}

/// Right-hand toolbar actions for a browser page: 全屏查看 and a ⋯ menu.
struct BrowseActions: View {
    let workspace: Workspace
    let page: BrowsePage

    var body: some View {
        HStack(spacing: 10) {
            ToolbarButton(symbol: "arrow.up.left.and.arrow.down.right",
                          help: AppSettings.shared.focusUsesNativeFullScreen ? L("Full Screen ⌃⌘F", zh: "全屏查看 ⌃⌘F") : L("Focus View ⌃⌘F", zh: "聚焦查看 ⌃⌘F"),
                          disabled: page.isBlank) {
                workspace.enterFocusMode()
            }
            ToolbarMenu(symbol: "ellipsis.circle", help: L("More Actions", zh: "更多操作")) {
                BrowsePageMenuItems(workspace: workspace, page: page)
            }
        }
    }
}

/// Page commands shared by the toolbar ⋯ menu and the sidebar row.
struct BrowsePageMenuItems: View {
    let workspace: Workspace
    let page: BrowsePage

    var body: some View {
        Button { page.reload() } label: { Label(L("Reload", zh: "重新加载"), systemImage: "arrow.clockwise") }
            .disabled(page.isBlank)
        Button {
            if let url = page.url {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(url.absoluteString, forType: .string)
            }
        } label: { Label(L("Copy URL", zh: "复制网址"), systemImage: "link") }
            .disabled(page.isBlank)
        Button { if let url = page.url { NSWorkspace.shared.open(url) } } label: {
            Label(L("Open in default browser", zh: "在默认浏览器中打开"), systemImage: "safari")
        }
        .disabled(page.isBlank)
        Divider()
        Button(role: .destructive) { workspace.closeBrowsePage(page.id) } label: {
            Label(L("Close page", zh: "关闭网页"), systemImage: "xmark")
        }
    }
}

// MARK: Inspector

/// Inspector page for a browser page: the page's headings (click to scroll) and where it is.
struct BrowseInspector: View {
    let workspace: Workspace
    @Bindable var page: BrowsePage

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorHeading(L("Outline", zh: "大纲"), top: 14)
                .padding(.horizontal, 16)
            if page.outline.isEmpty {
                Text(page.isBlank ? L("Open a page to see its heading outline.", zh: "打开网页后显示它的标题结构。") : L("This page has no headings.", zh: "这个网页没有标题。"))
                    .font(.ui(size: 12))
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 16)
                Spacer(minLength: 0)
            } else {
                BrowseOutlineList(page: page)
                    .padding(.horizontal, 8)
            }
            if let url = page.url {
                InspectorDivider()
                VStack(alignment: .leading, spacing: 4) {
                    Text(page.displayTitle).font(.ui(size: 13, weight: .semibold)).lineLimit(2)
                    Text(url.absoluteString)
                        .font(.ui(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

/// Page headings (H1–H4 indented); the heading at the top of the viewport is highlighted.
struct BrowseOutlineList: View {
    @Bindable var page: BrowsePage

    var body: some View {
        let minLevel = page.outline.map(\.level).min() ?? 1
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 1) {
                    ForEach(page.outline) { h in
                        OutlineRow(title: h.title, level: h.level, indent: CGFloat(h.level - minLevel) * 12,
                                   isTopLevel: h.level == minLevel, isActive: h.id == page.activeHeading) {
                            page.scroll(to: h)
                        }
                        .id(h.id)
                    }
                }
            }
            .scrollIndicators(.never)
            .onChange(of: page.activeHeading) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id, anchor: .center) } }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Outline", zh: "大纲"))
    }
}

// MARK: Sidebar

/// Sidebar row for a browser page: globe, title, × on hover.
struct BrowseSidebarRow: View {
    let workspace: Workspace
    @Bindable var page: BrowsePage

    var body: some View {
        let isOn: Bool = { if case .browse(page.id) = workspace.location { return true }; return false }()
        SidebarRow(isSelected: isOn) {
            workspace.go(.browse(page.id))
        } content: { hovering in
            Image(systemName: page.isBlank ? "plus.square.dashed" : "globe")
                .font(.ui(size: 12.5))
                .foregroundStyle(isOn ? Color.accentColor : .secondary)
                .frame(width: 18)
            Text(page.displayTitle)
                .font(.ui(size: 13.5))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            if page.isLoading {
                ProgressView().controlSize(.mini)
            } else if hovering {
                SidebarRowButton(symbol: "xmark", help: L("Close", zh: "关闭")) { workspace.closeBrowsePage(page.id) }
            }
        }
        .hoverTip(page.url?.absoluteString ?? L("New Tab", zh: "新标签页"))
        .contextMenu { BrowsePageMenuItems(workspace: workspace, page: page) }
    }
}

// MARK: Focus mode

/// Full-screen chrome for a browser page: AI, outline and exit at the top right, like documents.
struct BrowseFocusOverlay: View {
    let workspace: Workspace
    @Bindable var page: BrowsePage
    @State private var hovering = false
    private var ai: AIAssistant { AIAssistant.shared }

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            HStack(spacing: 2) {
                ToolbarButton(symbol: "chevron.left", help: L("Back ⌘[", zh: "后退 ⌘["), disabled: !page.canGoBack) { page.goBack() }
                ToolbarButton(symbol: "chevron.right", help: L("Forward ⌘]", zh: "前进 ⌘]"), disabled: !page.canGoForward) { page.goForward() }
                ToolbarButton(symbol: "sparkle", help: ai.isOpen ? L("Hide AI ⌘J", zh: "收起 AI ⌘J") : L("AI Assistant ⌘J", zh: "AI 助手 ⌘J"), isOn: ai.isOpen) {
                    ai.toggle()
                }
                if !page.outline.isEmpty {
                    ToolbarButton(symbol: "list.bullet.indent", help: L("Outline", zh: "大纲"), isOn: workspace.focusOutlineVisible) {
                        workspace.focusOutlineVisible.toggle()
                    }
                }
                ToolbarButton(symbol: "arrow.down.right.and.arrow.up.left",
                              help: workspace.isNativeFullScreen ? L("Exit Full Screen esc", zh: "退出全屏 esc") : L("Exit Focus esc", zh: "退出聚焦 esc")) {
                    workspace.exitFocusMode()
                }
            }
            .padding(4)
            .floatingSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), shadow: 0.1, radius: 12, y: 6)
            .opacity(hovering ? 1 : 0.5)
            .animation(.easeOut(duration: 0.2), value: hovering)
            .onHover { hovering = $0 }
            if !page.outline.isEmpty && workspace.focusOutlineVisible {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("Outline", zh: "大纲"))
                        .font(.ui(size: 11, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 8)
                    BrowseOutlineList(page: page)
                }
                .padding(.vertical, 10)
                .padding(.horizontal, 8)
                .frame(width: LayoutMetrics.focusOutlineWidth)
                .frame(maxHeight: 460)
                .fixedSize(horizontal: false, vertical: true)
                .floatingSurface(RoundedRectangle(cornerRadius: 12, style: .continuous), stroke: 0.1, shadow: 0.08, radius: 12, y: 6)
            }
        }
        .padding(.top, 14)
        .padding(.trailing, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
    }
}
