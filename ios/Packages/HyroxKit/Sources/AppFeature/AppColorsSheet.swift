import DesignSystem
import SwiftUI

/// Profile > App Colors: the colours the app, the live workout, the lock
/// screen and the Watch use, and light or dark. A tap changes everything
/// straight away, also what is behind the sheet.
struct AppColorsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.sectionSpacing) {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: Metrics.space3), count: 2),
                              spacing: Metrics.space4) {
                        ForEach(ColorTheme.allCases) { ThemeSwatch(theme: $0, isOn: $0 == .current) }
                    }
                    Segmented(title: "Appearance", options: Appearance.allCases.map { ($0.label, $0) }, selection: $appearance)
                    Text("Your workouts, lock screen and Apple Watch use these colors too.")
                        .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space4)
            }
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("App Colors")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .closeButton { dismiss() }
        }
        .presentationDetents([.large])
        .sensoryFeedback(.selection, trigger: ColorTheme.current)
    }
}

/// One theme: its Today blend, with the other tabs' blends as dots.
private struct ThemeSwatch: View {
    let theme: ColorTheme
    let isOn: Bool

    var body: some View {
        let colors = theme.colors
        Button {
            withAnimation(Motion.smooth) { ColorTheme.choose(theme) }
        } label: {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous)
                    .fill(colors.today.top)
                    .frame(height: Metrics.figureLarge)
                    .overlay(alignment: .topTrailing) {
                        if isOn {
                            Image(systemName: "checkmark.circle.fill").font(Typo.title)
                                .foregroundStyle(colors.today.onTop)
                                .padding(Metrics.space3)
                                .popIn()
                        }
                    }
                    .padding(Metrics.space1)
                    .overlay {
                        RoundedRectangle(cornerRadius: Metrics.rowRadius + Metrics.space1, style: .continuous)
                            .strokeBorder(isOn ? Palette.textPrimary : .clear, lineWidth: 2)
                    }
                HStack(spacing: Metrics.space1) {
                    Text(theme.name).font(Typo.headline).foregroundStyle(Palette.textPrimary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    ForEach(Array([colors.plan, colors.progress, colors.friends].enumerated()), id: \.offset) { _, color in
                        Circle().fill(color.top).frame(width: Metrics.space4, height: Metrics.space4)
                    }
                }
                .padding(.horizontal, Metrics.space1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(theme.name)
        .accessibilityAddTraits(isOn ? [.isButton, .isSelected] : .isButton)
        .accessibilityIdentifier("theme-\(theme.rawValue)")
    }
}

#Preview { AppColorsSheet() }
