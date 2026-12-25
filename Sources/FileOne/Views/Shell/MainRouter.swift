import SwiftUI
import FileOneCore

/// Chooses the main-area view for the current location. Mount points for later tracks:
/// `.folder` / `.smart` → gallery (track E), `.project` → project view, boards → `.document`
/// by file kind.
struct MainRouter: View {
    @Bindable var workspace: Workspace

    var body: some View {
        routed.overlay(alignment: .bottom) { LibraryToastOverlay(library: workspace.libraryRoot) }
    }

    @ViewBuilder
    private var routed: some View {
        switch workspace.location {
        case .document(let url):
            if let session = workspace.session(for: url), isBoardFile(url) {
                BoardDocumentPane(workspace: workspace, session: session)
            } else if let session = workspace.session(for: url) {
                DocumentPane(workspace: workspace, session: session)
            } else {
                MessageView(symbol: "doc.questionmark", title: L("Couldn’t open “\(url.lastPathComponent)”", zh: "无法打开“\(url.lastPathComponent)”"),
                            message: L("The file may have been moved or deleted.", zh: "文件可能已被移动或删除。")) {
                    Button(L("Back", zh: "后退")) { workspace.goBack() }.disabled(!workspace.canGoBack)
                }
            }
        case .browse(let id):
            if let page = workspace.browser.page(id) {
                BrowseView(workspace: workspace, page: page)
            } else {
                MessageView(symbol: "globe", title: L("Page closed", zh: "网页已关闭"), message: L("This browse page has been closed.", zh: "这个浏览页已经关闭。")) {
                    Button(L("New Browse Page", zh: "新建浏览页")) { workspace.newBrowsePage() }
                }
            }
        case .agent(let id?):
            if let c = AIAssistant.shared.conversation(id) {
                AgentThreadView(workspace: workspace, assistant: AIAssistant.shared, conversation: c)
                    .id(id)
            } else {
                MessageView(symbol: "sparkle", title: L("Conversation not found", zh: "对话不存在"), message: L("This conversation has been deleted.", zh: "这个对话已被删除。")) {
                    Button(L("All Conversations", zh: "全部对话")) { workspace.go(.agents) }
                }
            }
        case .agent(nil):
            AgentNewView(assistant: AIAssistant.shared)
        case .agents:
            AgentListView(workspace: workspace, assistant: AIAssistant.shared)
        case .folder(let url):
            FolderGalleryView(workspace: workspace, folder: url)
        case .smart(let view):
            SmartGalleryView(workspace: workspace, view: view)
        case .project where workspace.isFocusMode && workspace.active != nil:
            // 全屏查看 from the project view: only the previewed file; the project layout returns on exit.
            let session = workspace.active!
            if isBoardFile(session.url) {
                BoardDocumentPane(workspace: workspace, session: session)
            } else {
                DocumentPane(workspace: workspace, session: session)
            }
        case .project(let id, let selection):
            if let record = workspace.project(id) {
                ProjectView(workspace: workspace, project: record, selection: selection)
            } else {
                MessageView(symbol: "shippingbox", title: L("Project not found", zh: "项目不存在"), message: L("This project has been removed.", zh: "该项目已被移除。")) {
                    Button(L("Go to Space", zh: "前往空间")) { workspace.go(.folder(workspace.libraryRoot.rootURL)) }
                }
            }
        }
    }
}

/// A document's banners, viewer or editor, and zoom pill.
struct DocumentPane: View {
    let workspace: Workspace
    @Bindable var session: DocumentSession
    @Environment(\.aiBottomReserve) private var aiReserve
    /// The media editor always fits its canvas to the window.
    private var supportsZoom: Bool { session.kind.supportsZoom && session.mediaEditor == nil }

    var body: some View {
        VStack(spacing: 0) {
            DocumentBanners(session: session, workspace: workspace)
            ZStack(alignment: .bottomTrailing) {
                // The content runs under the floating AI input; it keeps its own end reachable above it.
                DocumentContentView(session: session, focus: workspace.isFocusMode, bottomReserve: aiReserve)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                if supportsZoom {
                    CornerZoomPill(zoom: session.zoom) { workspace.setZoom($0, for: session) }
                        .padding(.bottom, aiReserve)
                }
            }
            .background(PinchZoomCatcher(zoom: session.zoom, enabled: supportsZoom) {
                workspace.setZoom($0, for: session)
            })
            .clipped()
        }
    }
}

private struct AIBottomReserveKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// Height the floating AI composer's input covers at the bottom of the main area (0 when closed).
    var aiBottomReserve: CGFloat {
        get { self[AIBottomReserveKey.self] }
        set { self[AIBottomReserveKey.self] = newValue }
    }
}
