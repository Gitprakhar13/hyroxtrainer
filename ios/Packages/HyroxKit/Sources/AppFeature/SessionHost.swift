import DesignSystem
import HyroxCore
import SwiftUI
import WorkoutCore

/// A session's sheet, opened straight to Move, Skip or the invite.
struct OpenSession: Identifiable {
    var session: PlannedSession
    var mode: SessionSheet.Mode = .actions
    var id: UUID { session.id }
}

/// A session to log, with minutes from a finished workout if there was one.
struct LogTarget: Identifiable {
    var session: PlannedSession
    var minutes: Int?
    var id: UUID { session.id }
}

/// Everything a session can do, the same on Today and Plan: its sheet, the
/// workout, logging, and Undo after a move or a skip.
private struct SessionHost: ViewModifier {
    @Environment(AppModel.self) private var app
    let plan: PlanTree
    @Binding var open: OpenSession?
    @Binding var workout: WorkoutPlan?
    @Binding var logging: LogTarget?
    @State private var banner: Banner?

    struct Banner: Equatable {
        var text: String
        var sessionID: UUID
        /// The day to move back to; nil undoes a skip.
        var undoTo: LocalDay?
    }

    func body(content: Content) -> some View {
        content
            .sheet(item: $logging) { LogSessionSheet(session: $0.session, minutes: $0.minutes) }
            .sheet(item: $open) { sheet(for: $0) }
            .workoutCover(item: $workout) { running in
                WorkoutView(plan: running) { workout = nil }
            }
            .overlay(alignment: .top) {
                if let banner {
                    UndoBanner(text: banner.text) { undo(banner) }
                        .padding(.horizontal, Metrics.gutter)
                        .padding(.top, Metrics.space2)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            .animation(Motion.smooth, value: banner)
    }

    @ViewBuilder
    private func sheet(for opened: OpenSession) -> some View {
        let session = opened.session
        if let week = plan.weeks.first(where: { $0.sessions.contains { $0.id == session.id } }) {
            SessionSheet(
                model: SessionSheetModel(session: session, week: week, plan: plan, isDone: app.plans.isLogged(session.id)),
                onStart: {
                    open = nil
                    workout = WorkoutPlan(session: session)
                },
                onMove: { day in
                    let from = session.scheduledOn
                    open = nil
                    Task {
                        guard await app.plans.move(session, to: day) else { return }
                        show(Banner(text: "Moved to \(day.date().formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated)))",
                                    sessionID: session.id, undoTo: from))
                    }
                },
                onSkip: { reason in
                    open = nil
                    Task {
                        guard await app.plans.skip(session, reason: reason.rawValue) else { return }
                        show(Banner(text: "Skipped \(session.title)", sessionID: session.id, undoTo: nil))
                    }
                },
                onClose: { open = nil },
                trainTogether: app.social.canInvite(to: session) ? session : nil,
                initialMode: opened.mode)
        }
    }

    private func show(_ b: Banner) {
        banner = b
        Task {
            try? await Task.sleep(for: .seconds(5))
            if banner == b { banner = nil }
        }
    }

    private func undo(_ b: Banner) {
        banner = nil
        // Act on the session as it is now (after the move or skip).
        guard let current = plan.weeks.flatMap(\.sessions).first(where: { $0.id == b.sessionID }) else { return }
        Task {
            if let day = b.undoTo { await app.plans.move(current, to: day) } else { await app.plans.skip(current) }
        }
    }
}

extension View {
    func sessionHost(plan: PlanTree, open: Binding<OpenSession?>, workout: Binding<WorkoutPlan?>,
                     logging: Binding<LogTarget?>) -> some View {
        modifier(SessionHost(plan: plan, open: open, workout: workout, logging: logging))
    }
}
