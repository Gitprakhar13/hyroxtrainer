import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// Where runs happen, as last picked. It changes how the Watch measures distance.
enum RunPlace {
    static let key = "runsOutdoors"
    static var isOutdoors: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The first screen: today's session with one Start button, then the other
/// days' workouts.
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
                    Message(glyph: .rest, title: "Rest day", detail: Self.line(next))
                }
                OtherDays(title: "More Workouts", sessions: model.others.upcoming)
                OtherDays(title: "Earlier", sessions: model.others.earlier)
                if !model.unsent.isEmpty {
                    Label("Saved here. It goes to your iPhone when it's nearby.", systemImage: "arrow.triangle.2.circlepath")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            .id(day)
            .padding(.horizontal, Metrics.space2)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .environment(\.screenColor, .today)
        .onChange(of: scenePhase) { day = .today }
    }

    /// "Next: Easy run, Friday".
    private static func line(_ next: PlannedSession?) -> String {
        guard let next else { return "Nothing more planned this week." }
        let tomorrow = next.scheduledOn == LocalDay.today.adding(days: 1)
        return "Next: \(next.title), \(tomorrow ? "tomorrow" : next.scheduledOn.date().formatted(.dateTime.weekday(.wide)))"
    }
}

/// Other days' workouts, a row each. A tap opens one, with its own Start.
private struct OtherDays: View {
    let title: String
    let sessions: [PlannedSession]
    @Environment(WatchModel.self) private var model

    var body: some View {
        if !sessions.isEmpty {
            Text(title).font(Typo.headline).padding(.top, Metrics.space2)
            ForEach(sessions) { session in
                NavigationLink {
                    ScrollView {
                        VStack(alignment: .leading, spacing: Metrics.space3) { SessionCard(session: session) }
                            .padding(.horizontal, Metrics.space2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } label: {
                    HStack(spacing: Metrics.space2) {
                        IconTile(session.kind.glyph, size: Metrics.chipHeight)
                        VStack(alignment: .leading, spacing: 0) {
                            Text(session.title).font(Typo.subheadStrong)
                            Text(detail(session)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                        Spacer(minLength: 0)
                    }
                    .multilineTextAlignment(.leading)
                }
            }
        }
    }

    /// "Wed, Dec 23 · done", "Today · skipped".
    private func detail(_ session: PlannedSession) -> String {
        let day = session.scheduledOn == .today ? "Today"
            : session.scheduledOn.date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        if model.isDone(session) { return "\(day) · done" }
        return session.status == .skipped ? "\(day) · skipped" : day
    }
}

private struct SessionCard: View {
    let session: PlannedSession
    @Environment(WatchModel.self) private var model
    @Environment(\.screenColor) private var screen
    @AppStorage(RunPlace.key) private var outdoors = true

    var body: some View {
        HStack(spacing: Metrics.space2) {
            IconTile(session.kind.glyph, on: screen)
            VStack(alignment: .leading, spacing: 0) {
                Text(session.title).font(Typo.headline).fixedSize(horizontal: false, vertical: true)
                Text("\(session.targetMinutes) \(session.targetMinutes == 1 ? "minute" : "minutes")")
                    .font(Typo.subhead).foregroundStyle(Palette.textSecondary)
            }
        }
        Button {
            Task { await model.start(session, outdoors: session.kind == .run && outdoors) }
        } label: {
            if model.isStarting { ProgressView() } else { Label(model.isDone(session) ? "Do It Again" : "Start Workout", systemImage: "play.fill") }
        }
        .buttonStyle(.primary)
        .handGestureShortcut(.primaryAction)
        .disabled(model.isStarting)

        if session.kind == .run {
            Toggle("Outdoors", isOn: $outdoors).font(Typo.subhead)
        }
        ForEach(session.blocks.sorted { $0.position < $1.position }) { block in
            HStack(alignment: .top, spacing: Metrics.space2) {
                IconTile(Glyph(exerciseID: block.exerciseId) ?? session.kind.glyph, size: Metrics.chipHeight)
                VStack(alignment: .leading, spacing: 0) {
                    Text(block.label).font(Typo.subheadStrong)
                    if !block.detail.isEmpty {
                        Text(PlainWords.clean(block.detail)).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
        }
    }
}

private struct Message: View {
    var symbol: String?
    var glyph: Glyph?
    var color = Palette.accentText
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: Metrics.space2) {
            if let symbol { IconTile(symbol: symbol, color: color) }
            if let glyph { IconTile(glyph, quiet: glyph == .rest) }
            Text(title).font(Typo.title)
            Text(detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
