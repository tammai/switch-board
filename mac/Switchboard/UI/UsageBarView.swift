import SwiftUI
import SwitchboardShared

/// One usage bar with its text always shown (DESIGN.md §3, §4, §6).
struct UsageBarView: View {
    let title: String
    let bar: UsageBar
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                Spacer()
                Text(bar.text).monospacedDigit()
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(nsColor: .quaternaryLabelColor))
                    Capsule()
                        .fill(colour)
                        .frame(width: proxy.size.width * (bar.fraction ?? 0))
                }
                .overlay {
                    if contrast == .increased { Capsule().strokeBorder(Color(nsColor: .separatorColor)) }
                }
            }
            .frame(height: 4)
            .opacity(bar.isStale ? 0.6 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.25), value: bar.fraction)
            .accessibilityHidden(true)
        }
        .accessibilityElement(children: .combine)
    }

    private var colour: Color {
        switch bar.level {
        case .normal: Color(nsColor: .systemGreen)
        case .warning: Color(nsColor: .systemOrange)
        case .critical: Color(nsColor: .systemRed)
        case nil: .clear
        }
    }
}

extension AccountTint {
    /// The system colour for an identity tint (DESIGN.md §4).
    var colour: Color {
        switch self {
        case .orange: Color(nsColor: .systemOrange)
        case .blue: Color(nsColor: .systemBlue)
        case .purple: Color(nsColor: .systemPurple)
        case .teal: Color(nsColor: .systemTeal)
        case .pink: Color(nsColor: .systemPink)
        case .indigo: Color(nsColor: .systemIndigo)
        case .brown: Color(nsColor: .systemBrown)
        case .gray: Color(nsColor: .systemGray)
        }
    }
}
