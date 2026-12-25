import SwiftUI
import FileOneCore

/// Document page: segmented 「大纲 | 信息」 (Markdown opens on 大纲). The project view reuses it
/// for the selected file and appends the project summary under 信息 via `footer`.
struct DocumentInspector<Footer: View>: View {
    @Bindable var workspace: Workspace
    @Bindable var session: DocumentSession
    @ViewBuilder var footer: Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            InspectorSegments(selection: $workspace.inspectorTab,
                              items: [(.outline, L("Outline", zh: "大纲")), (.info, L("Info", zh: "信息"))])
                .padding(EdgeInsets(top: 16, leading: 16, bottom: 12, trailing: 16))
            switch workspace.inspectorTab {
            case .outline:
                if session.hasOutline {
                    OutlineList(session: session)
                        .padding(.horizontal, 16)
                } else {
                    Text(session.kind == .markdown ? L("This document has no headings", zh: "文档中没有标题") : L("This type has no outline", zh: "此类型没有大纲"))
                        .font(.ui(size: 12))
                        .foregroundStyle(.tertiary)
                        .padding(.horizontal, 16)
                    Spacer()
                }
            default:
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        DocumentInfo(session: session)
                        footer
                    }
                    .padding(EdgeInsets(top: 4, leading: 16, bottom: 16, trailing: 16))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
    }
}

extension DocumentInspector where Footer == EmptyView {
    init(workspace: Workspace, session: DocumentSession) {
        self.init(workspace: workspace, session: session) { EmptyView() }
    }
}

/// Simplified 信息: a title block (icon · name · kind · size), a two-column fact grid, the
/// location box and, for non-text files, an open action.
struct DocumentInfo: View {
    @Bindable var session: DocumentSession

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: session.kind.symbolName)
                    .font(.ui(size: 16))
                    .foregroundStyle(.secondary)
                    .frame(width: 34, height: 34)
                    .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(session.displayName)
                        .font(.ui(size: 13.5, weight: .semibold))
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                    Text("\(kindTitle(session.kind)) · \(ByteCountFormatter.string(fromByteCount: session.fileSize, countStyle: .file))")
                        .font(.ui(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            InspectorDivider()
            InspectorFacts(rows: facts)
            InspectorDivider()
            InspectorLocation(url: session.url, compact: true)
            if session.kind == .html {
                inspectorButton(L("Open in Browser", zh: "在浏览器中打开"), symbol: "globe") { FileService.openWithDefaultApp(session.url) }
                    .padding(.top, 12)
            } else if !session.kind.isText {
                inspectorButton(L("Open with Default App", zh: "用默认应用打开"), symbol: "arrow.up.forward.app") {
                    FileService.openWithDefaultApp(session.url)
                }
                .padding(.top, 12)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var facts: [(String, String)] {
        var rows: [(String, String)] = []
        if let date = session.diskModificationDate { rows.append((L("Date Modified", zh: "修改时间"), date.formatted(inspectorDateFormat))) }
        if let decoded = session.decoded {
            rows.append((L("Encoding", zh: "编码"), Self.encodingName(decoded.encoding) + (decoded.hasBOM ? " · BOM" : "")))
        }
        if let info = session.viewerInfo { rows.append((L("View", zh: "查看"), info)) }
        return rows
    }

    /// "UTF-8" instead of "Unicode (UTF-8)": the inspector column is narrow.
    static func encodingName(_ encoding: String.Encoding) -> String {
        let name = String.localizedName(of: encoding)
        if let open = name.firstIndex(of: "("), let close = name.lastIndex(of: ")"), open < close {
            return String(name[name.index(after: open)..<close])
        }
        return name
    }
}

/// Left-aligned label / value grid with a fixed label column so rows line up.
struct InspectorFacts: View {
    let rows: [(String, String)]

    var body: some View {
        Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 7) {
            ForEach(rows.indices, id: \.self) { i in
                GridRow {
                    Text(rows[i].0)
                        .foregroundStyle(.secondary)
                        .frame(width: 52, alignment: .leading)
                    Text(rows[i].1)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.ui(size: 12))
    }
}

struct InspectorDivider: View {
    var body: some View {
        Rectangle().fill(Color.chromeLine).frame(height: 1).padding(.vertical, 14)
    }
}

/// The prototype's `.ins-seg`: a soft track with a raised selected segment.
struct InspectorSegments<Value: Hashable>: View {
    @Binding var selection: Value
    let items: [(Value, String)]

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items, id: \.0) { value, title in
                let on = selection == value
                Button { selection = value } label: {
                    Text(title)
                        .font(.ui(size: 12))
                        .foregroundStyle(on ? Color.primary : Color.secondary)
                        .frame(maxWidth: .infinity, minHeight: 24)
                        .background {
                            if on {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.raisedBackground)
                                    .shadow(color: .black.opacity(0.12), radius: 1, y: 0.5)
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
        .padding(2)
        .background(Color.hoverFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
    }
}
