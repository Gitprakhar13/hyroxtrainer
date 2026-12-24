import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// Where runs happen, as last picked. It changes how the Watch measures distance.
enum RunPlace {
    static let key = "runsOutdoors"
    static var isOutdoors: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The first screen: today's session with one Start button.
struct TodayView: View {
    @Environment(WatchModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    /// Redraws when the app is opened on a new day.
    @State private var day = LocalDay.today

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space3) {
                switch model.today {
                case nil:
                    Message(symbol: "iphone", title: "Open HyroxTrainer on your iPhone",
                            detail: "Your plan comes over by itself. After that, you can leave your phone behind.")
                case .signedOut:
                    Message(symbol: "person.crop.circle", title: "Sign in on your iPhone",
                            detail: "Your plan then shows up here.")
                case .session(let session):
                    SessionCard(session: session)
                case .done(let next):
                    Message(symbol: "checkmark.circle.fill", color: Palette.success, title: "Done for today", detail: Self.line(next))
                case .rest(let next):
                    Message(symbol: TrainingKind.rest.symbol, title: "Rest day", detail: Self.line(next))
                }
                if !model.unsent.isEmpty {
                    Label("Saved here. It goes to your iPhone when it's nearby.", systemImage: "arrow.triangle.2.circlepath")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .id(day)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .onChange(of: scenePhase) { day = .today }
    }

    /// "Next: Easy run, Friday".
    private static func line(_ next: PlannedSession?) -> String {
        guard let next else { return "Nothing more planned this week." }
        let tomorrow = next.scheduledOn == LocalDay.today.adding(days: 1)
        return "Next: \(next.title), \(tomorrow ? "tomorrow" : next.scheduledOn.date().formatted(.dateTime.weekday(.wide)))"
    }
}

private struct SessionCard: View {
    let session: PlannedSession
    @Environment(WatchModel.self) private var model
    @AppStorage(RunPlace.key) private var outdoors = true

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Label("Today", systemImage: session.kind.symbol)
                .font(Typo.caption).foregroundStyle(Palette.onHeroSecondary)
            Text(session.title).font(Typo.title).fixedSize(horizontal: false, vertical: true)
            Text("\(session.targetMinutes) \(session.targetMinutes == 1 ? "minute" : "minutes")")
                .font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
            Button {
                Task { await model.startToday(outdoors: session.kind == .run && outdoors) }
            } label: {
                if model.isStarting { ProgressView() } else { Text("Start") }
            }
            .buttonStyle(.onHero)
            .handGestureShortcut(.primaryAction)
            .disabled(model.isStarting)
        }
        .padding(Metrics.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .foregroundStyle(Palette.onHero)
        .background(Palette.hero, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))

        if session.kind == .run {
            Toggle("Outdoors", isOn: $outdoors).font(Typo.subhead)
        }
        ForEach(session.blocks.sorted { $0.position < $1.position }) { block in
            VStack(alignment: .leading, spacing: 0) {
                Text(block.label).font(Typo.subheadStrong)
                if !block.detail.isEmpty {
                    Text(PlainWords.clean(block.detail)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
        }
    }
}

private struct Message: View {
    let symbol: String
    var color = Palette.accent
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            Image(systemName: symbol).font(Typo.title).foregroundStyle(color).accessibilityHidden(true)
            Text(title).font(Typo.title)
            Text(detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
