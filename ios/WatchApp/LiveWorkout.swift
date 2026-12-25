import Foundation
import HyroxCore
import Observation
import WatchKit
import WorkoutCore

/// The workout on the wrist: the shared clock, a tap when a step changes,
/// and Apple Health recording alongside. The clock never waits for Health,
/// so times are right even when Health is off or has no heart rate.
@MainActor
@Observable
final class LiveWorkout {
    /// What's kept on the Watch, so a closed app reopens on the same step.
    private struct Saved: Codable {
        var id: UUID
        var accountId: UUID
        var outdoors: Bool
        var clock: WorkoutClock
        var recording: HealthRecorder.Recording?
    }

    private(set) var clock: WorkoutClock
    let recorder: HealthRecorder
    let accountId: UUID
    private let id: UUID
    private let outdoors: Bool
    private var recording: HealthRecorder.Recording?
    /// Whether saving to Apple Health is over. It starts as soon as the clock stops.
    @ObservationIgnored private var healthDone = false
    @ObservationIgnored private var stepTimer: Task<Void, Never>?
    @ObservationIgnored private var movedAt = Date.distantPast
    private static let key = "liveWorkout"

    init(session: PlannedSession, accountId: UUID, outdoors: Bool) {
        id = UUID()
        self.accountId = accountId
        self.outdoors = outdoors
        clock = WorkoutClock(plan: WorkoutPlan(session: session))
        recorder = HealthRecorder(kind: session.kind, outdoors: outdoors)
        connect()
        recorder.start(at: clock.startedAt)
        tap(.start)
        changed()
    }

    private init(_ saved: Saved) {
        id = saved.id
        accountId = saved.accountId
        outdoors = saved.outdoors
        clock = saved.clock
        recording = saved.recording
        recorder = HealthRecorder(kind: saved.clock.plan.kind, outdoors: saved.outdoors)
        connect()
        clock.closeIfAbandoned(now: .now)
        clock.catchUp(to: .now)
        changed()
        if !clock.isFinished {
            Task {
                await recorder.recover(startedAt: clock.startedAt)
                recorder.setPaused(clock.isPaused)
            }
        } else if recording != nil {
            healthDone = true
        } else {
            // Closed after the clock stopped and before Health had it.
            Task {
                await recorder.recover(startedAt: nil)
                await saveToHealth()
            }
        }
    }

    #if DEBUG
    /// A workout for screenshots: no Health, no Action button.
    init(demo clock: WorkoutClock) {
        id = UUID()
        accountId = UUID()
        outdoors = false
        self.clock = clock
        recorder = HealthRecorder(kind: clock.plan.kind, outdoors: false)
        recorder.showDemo(heartRate: 150)
        healthDone = true
    }
    #endif

    /// The workout the app was closed in, if there is one.
    static func restore() -> LiveWorkout? {
        UserDefaults.standard.value(Saved.self, key).map(LiveWorkout.init)
    }

    static func forget() {
        UserDefaults.standard.removeObject(forKey: key)
    }

    private func connect() {
        // Both side buttons pressed together, the Watch's own pause.
        recorder.onPauseRequest = { [weak self] in self?.togglePause() }
        NextStepIntent.offer()
    }

    // MARK: Moving on

    /// Next, from the screen, a double tap or the Action button. A second
    /// press within a second of any change is taken as the same one, so it
    /// can't skip a step that just began by itself.
    func next(now: Date = .now) {
        guard !clock.isFinished, now.timeIntervalSince(movedAt) > 1 else { return }
        // If the step had just run out, moving on was all the press meant.
        if !clock.catchUp(to: now), clock.advance(now: now) { finish(now: now); return }
        movedAt = now
        recorder.setPaused(false)
        tap(clock.step.isBreak ? .stop : .start)
        changed()
    }

    /// Back to the step before, for a Next pressed by mistake.
    func goBack(now: Date = .now) {
        guard clock.canGoBack else { return }
        clock.goBack(now: now)
        movedAt = now
        recorder.setPaused(false)
        tap(.click)
        changed()
    }

    func togglePause() {
        setPaused(!clock.isPaused)
    }

    func setPaused(_ paused: Bool, now: Date = .now) {
        guard !clock.isFinished, clock.isPaused != paused else { return }
        clock.catchUp(to: now)
        clock.togglePause(now: now)
        recorder.setPaused(paused)
        tap(paused ? .stop : .start)
        changed()
    }

    /// Stops the clock. `completed` is false when it was ended partway.
    func finish(now: Date = .now, completed: Bool = true) {
        guard !clock.isFinished else { return }
        clock.catchUp(to: now)
        clock.finish(now: now, completed: completed)
        tap(.success)
        changed()
        Task { await saveToHealth() }
    }

    func discard() {
        stepTimer?.cancel()
        recorder.discard()
        WatchModel.shared.close()
    }

    private func saveToHealth() async {
        recording = await recorder.finish(at: clock.pausedAt ?? .now)
        healthDone = true
        // Save may have been pressed meanwhile.
        if WatchModel.shared.live === self { persist() }
    }

    /// Logs the workout: to the iPhone now or when it's back in reach.
    func save(rpe: Int, hurt: Bool) async {
        // Apple Health normally takes a moment. If it hangs, the log still goes.
        for _ in 0..<100 where !healthDone { try? await Task.sleep(for: .milliseconds(100)) }
        WatchModel.shared.save(WatchWorkout(
            id: recording?.id ?? id, accountId: accountId, clock: clock, rpe: rpe, hurt: hurt,
            averageHeartRate: recording?.averageHeartRate, distanceMeters: recording?.distanceMeters))
    }

    // MARK: Keeping time

    private func changed() {
        persist()
        stepTimer?.cancel()
        let cues = clock.cues
        guard !cues.isEmpty else { return }
        stepTimer = Task { [weak self] in
            for (cue, date) in cues {
                let onTime = await Self.wait(until: date)
                if Task.isCancelled { return }
                switch cue {
                case .restEnding: if onTime { self?.tap(.notification) }
                case .countdown: if onTime { self?.tap(.directionDown) }
                case .stepEnd: self?.stepRanOut(at: date, onTime: onTime)
                }
            }
        }
    }

    /// False if the time had passed already.
    private static func wait(until date: Date) async -> Bool {
        let left = date.timeIntervalSinceNow
        guard left > 0 else { return false }
        try? await Task.sleep(for: .seconds(left), tolerance: .milliseconds(20))
        return true
    }

    private func stepRanOut(at end: Date, onTime: Bool) {
        // Finishing stays the person's call. Reopening the app later
        // doesn't tap for it again.
        guard !clock.isLast else { if onTime { tap(.notification) }; return }
        // A sleep can end a hair early.
        guard clock.catchUp(to: max(.now, end)) else { return }
        movedAt = .now
        tap(clock.step.isBreak ? .stop : .start)
        changed()
    }

    /// Felt with the wrist down too, as long as the Health workout is running:
    /// watchOS ignores taps from any other app in the background.
    private func tap(_ type: WKHapticType) {
        WKInterfaceDevice.current().play(type)
    }

    private func persist() {
        UserDefaults.standard.save(Saved(id: id, accountId: accountId, outdoors: outdoors, clock: clock, recording: recording),
                                   Self.key)
    }
}
