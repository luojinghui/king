import SwiftUI
import FileOneCore

/// Floating find bar (spec 05 §1.1): ⌕, field, 「i / n」, scope, previous, next, close.
/// ↩ / ⇧↩ step through matches, esc closes (also handled window-wide by the shell).
struct FindBar: View {
    @Bindable var find: FindController

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass")
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
            KeyCommandField(text: $find.query, placeholder: L("Find in \(find.scope)", zh: "在\(find.scope)中查找"), focusRequest: find.focusRequest,
                            onChange: { find.queryDidChange() },
                            onSubmit: { shift in if shift { find.previous() } else { find.next() } },
                            onCancel: { find.close() })
                .frame(width: 210, height: 22)
                .padding(.leading, 6)
            Text(find.statusText)
                .font(.ui(size: 11.5).monospacedDigit())
                .foregroundStyle(.tertiary)
                .frame(minWidth: 62, alignment: .trailing)
                .padding(.trailing, 4)
                .accessibilityLabel(find.statusText.isEmpty ? "" : L("Matches \(find.statusText)", zh: "匹配 \(find.statusText)"))
            Text(find.scope)
                .font(.ui(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
            button("chevron.up", help: L("Previous ⇧↩", zh: "上一个 ⇧↩")) { find.previous() }
            button("chevron.down", help: L("Next ↩", zh: "下一个 ↩")) { find.next() }
            button("xmark", help: L("Close esc", zh: "关闭 esc")) { find.close() }
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(height: 38)
        .floatingSurface(RoundedRectangle(cornerRadius: 11, style: .continuous), stroke: 0.15, shadow: 0.15, radius: 15, y: 10)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L("Find", zh: "查找"))
    }

    private func button(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.ui(size: 11, weight: .semibold))
                .frame(width: 26, height: 26)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .hoverTip(help)
        .accessibilityLabel(help)
    }
}
