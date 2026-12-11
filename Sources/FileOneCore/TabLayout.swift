import Foundation

/// Computes which tabs fit on one row. Order always follows the original open order.
public enum TabLayout {
    /// - Parameters:
    ///   - widths: width of each tab in open order.
    ///   - activeIndex: index of the active tab, kept visible when possible.
    ///   - available: width available for tabs.
    ///   - spacing: gap between tabs.
    ///   - overflowButtonWidth: width reserved when at least one tab is hidden.
    /// - Returns: indices of visible tabs (ascending) and hidden tabs (ascending).
    public static func visibleTabs(widths: [Double], activeIndex: Int?, available: Double,
                                   spacing: Double, overflowButtonWidth: Double) -> (visible: [Int], hidden: [Int]) {
        guard !widths.isEmpty else { return ([], []) }
        let total = widths.reduce(0, +) + spacing * Double(widths.count - 1)
        if total <= available { return (Array(widths.indices), []) }

        let budget = available - overflowButtonWidth - spacing
        var visible: [Int] = []
        var used = 0.0
        for i in widths.indices {
            let add = widths[i] + (visible.isEmpty ? 0 : spacing)
            if used + add > budget { break }
            visible.append(i)
            used += add
        }
        if let active = activeIndex, widths.indices.contains(active), !visible.contains(active) {
            // Drop trailing tabs until the active one fits, then insert it in order.
            let activeCost = widths[active] + (visible.isEmpty ? 0 : spacing)
            while !visible.isEmpty, used + activeCost > budget {
                let last = visible.removeLast()
                used -= widths[last] + (visible.isEmpty ? 0 : spacing)
            }
            visible.append(active)
            visible.sort()
        }
        let visibleSet = Set(visible)
        let hidden = widths.indices.filter { !visibleSet.contains($0) }
        return (visible, hidden)
    }
}
