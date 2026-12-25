import DesignSystem
import SwiftUI

/// How a workout felt. The one way to say it, after a live workout and when
/// logging by hand.
enum Feel: CaseIterable {
    case easy, justRight, hard

    var label: String {
        switch self {
        case .easy: "Easy"
        case .justRight: "Just right"
        case .hard: "Hard"
        }
    }

    /// What's saved, on the 1 to 10 effort scale.
    var effort: Int {
        switch self {
        case .easy: 4
        case .justRight: 6
        case .hard: 8
        }
    }
}

struct FeelPicker: View {
    @Binding var feel: Feel

    var body: some View {
        HStack(spacing: Metrics.space2) {
            ForEach(Feel.allCases, id: \.self) { option in
                Button(option.label) { withAnimation(Motion.snappy) { feel = option } }
                    .buttonStyle(.plain)
                    .font(Typo.subheadStrong)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: Metrics.hitTarget)
                    .foregroundStyle(feel == option ? Palette.accentText : Palette.textPrimary)
                    .background(feel == option ? Palette.blueTint : Palette.surface2, in: Capsule())
                    .overlay(Capsule().stroke(feel == option ? Palette.accent : Palette.fill, lineWidth: 2))
                    .contentShape(Capsule())
                    .accessibilityAddTraits(feel == option ? .isSelected : [])
            }
        }
    }
}
