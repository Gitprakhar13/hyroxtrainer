import AppIntents

// The Action button on Apple Watch Ultra: the first press starts today's
// session, each press after that is Next. With the side button it pauses
// and resumes. Apple needs these in the app itself, not in a package.

enum WorkoutChoice: String, AppEnum {
    case today

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Workout"
    static var caseDisplayRepresentations: [WorkoutChoice: DisplayRepresentation] = [
        .today: DisplayRepresentation(title: "Today's Session", subtitle: "From your plan"),
    ]
}

struct StartTodayIntent: StartWorkoutIntent {
    static var title: LocalizedStringResource = "Start Today's Session"
    static var suggestedWorkouts: [StartTodayIntent] = [StartTodayIntent()]

    @Parameter(title: "Workout")
    var workoutStyle: WorkoutChoice

    init() {
        workoutStyle = .today
    }

    var displayRepresentation: DisplayRepresentation {
        WorkoutChoice.caseDisplayRepresentations[workoutStyle] ?? "Today's Session"
    }

    /// With nothing to do today, this just opens the app, which says so.
    @MainActor
    func perform() async throws -> some IntentResult {
        WatchModel.shared.launch()
        await WatchModel.shared.startToday(outdoors: RunPlace.isOutdoors)
        return .result()
    }
}

struct NextStepIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Step"
    static var isDiscoverable = false

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchModel.shared.live?.next()
        return .result()
    }

    /// Makes Next what the Action button does during the workout.
    static func offer() {
        Task { _ = try? await StartTodayIntent().donate(result: .result(actionButtonIntent: NextStepIntent())) }
    }
}

struct PauseTimerIntent: PauseWorkoutIntent {
    static var title: LocalizedStringResource = "Pause Workout"

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchModel.shared.live?.setPaused(true)
        return .result()
    }
}

struct ResumeTimerIntent: ResumeWorkoutIntent {
    static var title: LocalizedStringResource = "Resume Workout"

    @MainActor
    func perform() async throws -> some IntentResult {
        WatchModel.shared.live?.setPaused(false)
        return .result()
    }
}
