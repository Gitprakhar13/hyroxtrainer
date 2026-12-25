import Foundation

/// One picture on the page people wait on while their plan is built: what
/// goes into the plan, from their own answers. They say what the plan is made
/// of, never how far along it is, because the server doesn't report that.
public struct BuildScene: Identifiable, Equatable, Sendable {
    public enum Art: Equatable, Sendable {
        /// One bar per week.
        case weeks(Int)
        /// The race: eight runs and eight stations.
        case race
        /// Moving figures, by exercise id.
        case moves([String])
    }

    public var id: String
    public var title: String
    public var detail: String
    public var art: Art

    /// `answers` is nil when they are no longer on this phone.
    public static func scenes(for answers: IntakeAnswers?, today: LocalDay = .today) -> [BuildScene] {
        var scenes: [BuildScene] = []
        if let answers {
            if let race = answers.raceDate {
                let weeks = max(1, today.days(until: LocalDay(race)) / 7)
                scenes.append(BuildScene(id: "weeks", title: weeks == 1 ? "1 week to race day" : "\(weeks) weeks to race day",
                                         detail: "Your training builds up, then eases off so you start the race fresh.",
                                         art: .weeks(weeks)))
            } else {
                scenes.append(BuildScene(id: "weeks", title: "12 weeks of training",
                                         detail: "Your training builds up step by step, with lighter weeks to recover.",
                                         art: .weeks(12)))
            }
            if case .target(let seconds) = answers.goal {
                scenes.append(BuildScene(id: "race", title: "A \(RaceTime.format(seconds)) finish",
                                         detail: "Your goal gets split into a target for every run and every station.",
                                         art: .race))
            } else {
                scenes.append(BuildScene(id: "race", title: "8 runs, 8 stations",
                                         detail: "Your plan gets you ready for every part of the race.", art: .race))
            }
            scenes.append(BuildScene(id: "days", title: "\(answers.daysPerWeek) days a week",
                                     detail: "Running, strength and stations, in sessions of up to \(answers.maxSessionMinutes) minutes.",
                                     art: .moves(["run", "goblet_squat", "sled_push"])))
            if answers.constraints?.avoidBodyAreas != nil {
                let areas = answers.injuries.map(\.rawValue).sorted().formatted(.list(type: .and).locale(Locale(identifier: "en_US")))
                scenes.append(BuildScene(id: "care", title: "Easy on your \(areas)",
                                         detail: "Moves that load them too much are left out.",
                                         art: .moves(["cat_cow", "plank"])))
            }
        }
        scenes.append(BuildScene(id: "steps", title: "Every session, step by step",
                                 detail: "What to do, how hard it should feel and how long to rest.",
                                 art: .moves(["wall_balls", "row", "farmers_carry"])))
        scenes.append(BuildScene(id: "check", title: "Checked before you see it",
                                 detail: "Every week is checked so your training doesn't get too hard too soon.",
                                 art: .moves(["walking_lunge", "skierg"])))
        return scenes
    }
}
