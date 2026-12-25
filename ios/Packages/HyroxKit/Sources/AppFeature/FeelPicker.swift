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
        ChoiceCapsules(options: Feel.allCases, selected: feel, label: \.label) { feel = $0 }
    }
}

/// A row of capsules with one chosen, in the colour of the screen: how a
/// workout felt, and how you feel this morning.
struct ChoiceCapsules<Option: Hashable>: View {
    let options: [Option]
    let selected: Option?
    let label: (Option) -> String
    let onSelect: (Option) -> Void
    @Environment(\.screenColor) private var screen

    var body: some View {
        HStack(spacing: Metrics.space2) {
            ForEach(options, id: \.self) { option in
                let isOn = selected == option
                Button(label(option)) { withAnimation(Motion.snappy) { onSelect(option) } }
                    .buttonStyle(.plain)
                    .font(Typo.subheadStrong)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, minHeight: Metrics.hitTarget)
                    .foregroundStyle(isOn ? screen.text : Palette.textPrimary)
                    .background(isOn ? screen.tint : Palette.surface2, in: Capsule())
                    .overlay(Capsule().stroke(isOn ? screen.accent : Palette.fill, lineWidth: 2))
                    .contentShape(Capsule())
                    .accessibilityAddTraits(isOn ? .isSelected : [])
            }
        }
    }
}
