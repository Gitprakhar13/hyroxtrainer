import AppIntents
import WorkoutActivity

// The lock screen and Dynamic Island buttons. This file is built into both
// the app and the widget extension: the widget needs the types to draw the
// buttons, and iOS runs `perform()` in the app (launching it in the
// background if needed), where WorkoutCommandCenter reaches the workout.

struct ToggleWorkoutPauseIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Pause or resume workout"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Step")
    var step: Int

    init() {}

    init(step: Int) {
        self.step = step
    }

    func perform() async throws -> some IntentResult {
        await WorkoutCommandCenter.send(.togglePause(step: step))
        return .result()
    }
}

struct NextWorkoutStepIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Next workout step"
    static var isDiscoverable: Bool = false

    @Parameter(title: "Step")
    var step: Int

    init() {}

    init(step: Int) {
        self.step = step
    }

    func perform() async throws -> some IntentResult {
        await WorkoutCommandCenter.send(.next(step: step))
        return .result()
    }
}
