import SwiftUI

/// The toolbar's ✦ AI capsule (spec/v7/13-ai.md §2): a slowly turning gradient outline with a soft glow;
/// filled while the assistant is open. Static when Reduce Motion is on.
struct AIToolbarButton: View {
    let assistant: AIAssistant
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovering = false

    static let gradientColors: [Color] = [
        Color(red: 0.42, green: 0.36, blue: 1.0), Color(red: 0.78, green: 0.35, blue: 0.98),
        Color(red: 1.0, green: 0.45, blue: 0.62), Color(red: 0.31, green: 0.62, blue: 1.0),
        Color(red: 0.42, green: 0.36, blue: 1.0),
    ]

    var body: some View {
        let on = assistant.isOpen
        Button { assistant.toggle() } label: {
            TimelineView(.animation(minimumInterval: 1.0 / 20, paused: reduceMotion || !(hovering || assistant.isBusy))) { tl in
                let angle = reduceMotion ? 0 : tl.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 6) / 6 * 360
                let gradient = AngularGradient(colors: Self.gradientColors, center: .center, angle: .degrees(angle))
                HStack(spacing: 4) {
                    Image(systemName: "sparkle")
                        .font(.system(size: 11, weight: .semibold))
                    Text("AI").font(.ui(size: 12.5, weight: .semibold))
                }
                .foregroundStyle(on ? AnyShapeStyle(Color.white)
                                    : AnyShapeStyle(LinearGradient(colors: [Self.gradientColors[0], Self.gradientColors[1]],
                                                                   startPoint: .leading, endPoint: .trailing)))
                .padding(.horizontal, 11)
                .frame(height: 26)
                .background {
                    Capsule().fill(on ? AnyShapeStyle(LinearGradient(colors: [Self.gradientColors[0], Self.gradientColors[1]],
                                                                    startPoint: .leading, endPoint: .trailing))
                                      : AnyShapeStyle(Color.primary.opacity(hovering ? 0.07 : 0.035)))
                }
                .overlay { Capsule().strokeBorder(gradient, lineWidth: on ? 0 : 1.2) }
                .shadow(color: Self.gradientColors[1].opacity(on ? 0.45 : (hovering ? 0.35 : 0.18)), radius: on ? 6 : 4)
                .overlay(alignment: .topTrailing) {
                    // Tasks running in the background (spec 14 §4.1): a small dot, no number.
                    if assistant.isBusy {
                        Circle().fill(Self.gradientColors[1])
                            .frame(width: 8, height: 8)
                            .overlay(Circle().strokeBorder(Color(nsColor: .windowBackgroundColor), lineWidth: 2).padding(-2))
                            .offset(x: 2, y: -2)
                    }
                }
            }
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .hoverTip(on ? "收起 AI ⌘J" : assistant.isBusy ? "AI 任务执行中 ⌘J" : "AI 助手 ⌘J")
        .accessibilityLabel("AI 助手")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
