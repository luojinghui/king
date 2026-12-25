import SwiftUI
import AppKit
import FileOneCore

/// Settings panes (spec 08 §1–2), in navigation order.
enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, library, projects, reading, board, ai, keys, about
    var id: String { rawValue }
    var title: String {
        switch self {
        case .general: return L("General", zh: "通用")
        case .appearance: return L("Appearance & Theme", zh: "外观与主题")
        case .library: return L("Space", zh: "空间")
        case .projects: return L("Project", zh: "项目")
        case .reading: return L("Reading", zh: "阅读")
        case .board: return L("Board", zh: "画板")
        case .ai: return "AI"
        case .keys: return L("Shortcuts", zh: "快捷键")
        case .about: return L("About", zh: "关于")
        }
    }
    var symbol: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintpalette"
        case .library: return "books.vertical"
        case .projects: return "shippingbox"
        case .reading: return "doc.text"
        case .board: return "square.on.square.dashed"
        case .ai: return "sparkles"
        case .keys: return "command"
        case .about: return "info.circle"
        }
    }
}

/// Native settings window: 196 pt navigation + content (880 × 620). Every change applies immediately.
struct SettingsView: View {
    @Bindable var settings: AppSettings
    var theme = ThemeService.shared
    @AppStorage("settingsPane") private var pane: SettingsPane = .general

    var body: some View {
        let colors = theme.colors
        let _ = settings.language
        HStack(spacing: 0) {
            nav
                .frame(width: 196)
                .frame(maxHeight: .infinity, alignment: .top)
                .background(colors.side.chromeSurface())
                .background(WindowBackdrop(solid: colors.side))
            Rectangle().fill(Color.chromeLine).frame(width: 1)
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    content
                }
                .padding(.horizontal, 32)
                .padding(.top, 26)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(colors.win)
        }
        .frame(width: 880, height: 620)
        .environment(\.kingColors, colors)
        .tint(colors.accent)
    }

    private var nav: some View {
        VStack(spacing: 2) {
            ForEach(SettingsPane.allCases) { p in
                NavRow(pane: p, selected: pane == p) { pane = p }
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 40)
    }

    @ViewBuilder private var content: some View {
        switch pane {
        case .general: GeneralPane(settings: settings)
        case .appearance: AppearancePane(settings: settings, theme: theme)
        case .library: LibraryPane(settings: settings)
        case .projects: ProjectsPane(settings: settings, workspace: Workspace.shared)
        case .reading: ReadingPane(settings: settings)
        case .board: BoardPane(settings: settings)
        case .ai: AIPane()
        case .keys: KeysPane()
        case .about: AboutPane(settings: settings)
        }
    }
}

private struct NavRow: View {
    let pane: SettingsPane
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.kingColors) private var colors

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: pane.symbol)
                    .font(.ui(size: 13))
                    .frame(width: 18)
                    .foregroundStyle(selected ? colors.accent : .secondary)
                Text(pane.title).font(.ui(size: 13))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 9)
            .frame(height: 30)
            .background(selected ? colors.selection : (hovering ? Color.hoverFill : .clear),
                        in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
    }
}

// MARK: - Building blocks

/// Pane title (system 22 pt) and subtitle.
struct PaneHeader: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.ui(size: 22, weight: .semibold))
            Text(subtitle).font(.ui(size: 12.5)).foregroundStyle(.secondary)
        }
        .padding(.bottom, 8)
    }
}

/// A titled group of rows on a card.
struct SettingsGroup<Content: View>: View {
    var title: String?
    @ViewBuilder var content: Content
    @Environment(\.kingColors) private var colors

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title).font(.ui(size: 11.5, weight: .semibold)).foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(spacing: 0) {
                Group(subviews: content) { rows in
                    ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                        if i > 0 { Rectangle().fill(Color.chromeLine).frame(height: 1).padding(.leading, 14) }
                        row
                    }
                }
            }
            .background(colors.card, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.chromeLine))
        }
        .padding(.top, 16)
    }
}

/// Name and optional explanation on the left, control on the right.
struct SettingRow<Control: View>: View {
    let title: String
    var detail: String?
    var monoDetail = false
    @ViewBuilder var control: Control

    var body: some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                if !title.isEmpty { Text(title).font(.ui(size: 13)) }
                if let detail {
                    Text(detail)
                        .font(monoDetail ? .ui(size: 11.5, design: .monospaced) : .ui(size: 11.5))
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            control
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .frame(minHeight: 44)
    }
}

extension SettingRow where Control == EmptyView {
    init(_ title: String, detail: String? = nil) {
        self.init(title: title, detail: detail) { EmptyView() }
    }
}

/// Pop-up menu for a `SettingOption`.
struct OptionPopup<T: SettingOption>: View {
    @Binding var value: T
    var body: some View {
        Picker("", selection: $value) {
            ForEach(T.allCases) { Text($0.title).tag($0) }
        }
        .labelsHidden()
        .fixedSize()
    }
}

/// Segmented control for a `SettingOption`.
struct OptionSegments<T: SettingOption>: View {
    @Binding var value: T
    var body: some View {
        Picker("", selection: $value) {
            ForEach(T.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
    }
}

struct SettingSwitch: View {
    @Binding var isOn: Bool
    var body: some View {
        Toggle("", isOn: $isOn).toggleStyle(.switch).controlSize(.small).labelsHidden()
    }
}
