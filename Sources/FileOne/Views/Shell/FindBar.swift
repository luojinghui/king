import SwiftUI

/// Floating find bar (spec 05 §1.1): ⌕, field, 「i / n」, scope, previous, next, close.
/// ↩ / ⇧↩ step through matches, esc closes (also handled window-wide by the shell).
struct FindBar: View {
    @Bindable var find: FindController

    var body: some View {
        HStack(spacing: 2) {
            Image(systemName: "magnifyingglass")
                .font(.ui(size: 12.5))
                .foregroundStyle(.secondary)
            KeyCommandField(text: $find.query, placeholder: "在\(find.scope)中查找", focusRequest: find.focusRequest,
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
                .accessibilityLabel(find.statusText.isEmpty ? "" : "匹配 \(find.statusText)")
            Text(find.scope)
                .font(.ui(size: 10.5, weight: .medium))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.13), in: RoundedRectangle(cornerRadius: 5))
                .fixedSize()
            button("chevron.up", help: "上一个 ⇧↩") { find.previous() }
            button("chevron.down", help: "下一个 ↩") { find.next() }
            button("xmark", help: "关闭 esc") { find.close() }
        }
        .padding(.leading, 11)
        .padding(.trailing, 5)
        .frame(height: 38)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(Color.primary.opacity(0.15), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.15), radius: 15, y: 10)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel("查找")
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
