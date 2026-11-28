import DesignSystem
import HyroxCore
import SwiftUI

struct WelcomeView: View {
    var onExplore: () -> Void
    var onSignIn: () -> Void

    private let stations: [(String, String, TrainingKind)] = [
        ("SkiErg", "figure.skiing.crosscountry", .run),
        ("Sled push", "arrow.right.to.line", .strength),
        ("Sled pull", "arrow.left.to.line", .strength),
        ("Burpees", "figure.cross.training", .stations),
        ("Row", "figure.rower", .run),
        ("Farmers", "scalemass.fill", .strength),
        ("Lunges", "figure.walk", .stations),
        ("Wall balls", "circle.circle.fill", .stations),
    ]

    var body: some View {
        ZStack(alignment: .bottom) {
            Palette.ink.ignoresSafeArea()
            Circle().fill(Palette.orange.opacity(0.18)).frame(width: 380).offset(x: 140, y: -420)
            Circle().fill(Palette.blueBright.opacity(0.14)).frame(width: 300).offset(x: -160, y: -200)

            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 10) {
                    Image(systemName: "chevron.right.2")
                        .font(.system(size: 18, weight: .black))
                        .foregroundStyle(Palette.ink)
                        .frame(width: 36, height: 36)
                        .background(Palette.orange, in: RoundedRectangle(cornerRadius: 10))
                    Text("HyroxTrainer").font(.system(size: 19, weight: .heavy))
                }
                .padding(.top, 16)

                Text("Train smarter for race day.")
                    .font(.system(size: 42, weight: .black))
                    .lineSpacing(-4)

                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
                    ForEach(stations, id: \.0) { name, symbol, kind in
                        VStack(spacing: 6) {
                            Image(systemName: symbol).font(.system(size: 22, weight: .semibold))
                                .foregroundStyle(kind.color.opacity(0.95))
                            Text(name).font(.system(size: 10, weight: .bold)).lineLimit(1).minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)
                        .aspectRatio(1, contentMode: .fit)
                        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .accessibilityElement(children: .combine)
                    }
                }

                Spacer(minLength: 0)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

            VStack(alignment: .leading, spacing: 14) {
                perk("A plan built around you", "Every session says why it is there", "calendar", .strength)
                perk("Adapts as you train", "Your watch data shapes each week", "waveform.path.ecg", .recovery)
                perk("Train with friends", "Shared goals, kudos, doubles teams", "person.2.fill", .run)

                Button(action: onExplore) {
                    Label("Explore a sample plan", systemImage: "arrow.right")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .buttonStyle(.primary)
                .padding(.top, 4)

                HStack(spacing: 4) {
                    Text("No sign-up needed.").foregroundStyle(Palette.textSecondary)
                    Button("I have an account", action: onSignIn)
                        .fontWeight(.bold)
                        .foregroundStyle(Palette.orangeDeep)
                }
                .font(Typo.caption)
                .frame(maxWidth: .infinity)
            }
            .foregroundStyle(Palette.ink)
            .padding(20)
            .background(.white, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(12)
        }
    }

    private func perk(_ title: String, _ subtitle: String, _ symbol: String, _ kind: TrainingKind) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(kind.color)
                .frame(width: 40, height: 40)
                .background(kind.tint, in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 16, weight: .bold))
                Text(subtitle).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.title
            configuration.icon
        }
    }
}

#Preview {
    WelcomeView(onExplore: {}, onSignIn: {})
}
