import Foundation

/// Workout reminders (Prakhar 2026-11-29): reminders and notes that get the
/// athlete moving toward their goal. The phone schedules them itself as
/// local notifications, so they work without the server's push key:
/// - Plan for today: on each planned training day, at the time the athlete
///   picks (the morning by default). Long sessions add "even 30 minutes counts".
/// - Check-in: the day after a session that wasn't logged. Folded into that
///   day's plan note when there is one.
/// - Weekly note: Sunday evening, sessions done, the goal and race countdown.
///
/// Limits: at most one reminder from the phone a day. The time is the
/// athlete's own pick, any time of day (Prakhar 2026-11-29: a 6 AM gym
/// session needs a reminder before 8), so the coach's 9 PM to 8 AM quiet
/// hours (engine notify.py) apply only to the server's automatic pushes.
/// The app reschedules the next 7 days on every launch, log and plan
/// change, so a logged session cancels its check-in.
public struct ReminderSettings: Codable, Equatable, Sendable {
    public var isOn: Bool
    public var hour: Int
    public var minute: Int
    public var planForToday: Bool
    public var missedCheckIn: Bool
    public var weeklyNote: Bool

    public init(isOn: Bool = true, hour: Int = 8, minute: Int = 0, planForToday: Bool = true,
                missedCheckIn: Bool = true, weeklyNote: Bool = true) {
        self.isOn = isOn
        self.hour = hour
        self.minute = minute
        self.planForToday = planForToday
        self.missedCheckIn = missedCheckIn
        self.weeklyNote = weeklyNote
    }

    /// Any time of day the athlete picks.
    public static let earliest = (hour: 0, minute: 0)
    public static let latest = (hour: 23, minute: 59)
    /// The weekly note goes out Sunday at 6 PM.
    public static let weeklyHour = 18

    /// The picked time as a valid time of day (12:00 AM to 11:59 PM).
    public var clamped: ReminderSettings {
        var s = self
        let total = min(max(hour * 60 + minute, Self.earliest.hour * 60 + Self.earliest.minute),
                        Self.latest.hour * 60 + Self.latest.minute)
        s.hour = total / 60
        s.minute = total % 60
        return s
    }
}

/// One planned session, as the reminders see it.
public struct ReminderSession: Equatable, Sendable {
    public var day: LocalDay
    public var kind: TrainingKind
    public var title: String
    public var minutes: Int
    public var isKey: Bool
    public var isDone: Bool
    public var isSkipped: Bool
    public var weekNumber: Int
    public var isLighterWeek: Bool
    /// An optional easy day before week 1's Monday: never "missed", and not
    /// counted in the week.
    public var isWarmUp: Bool

    public init(day: LocalDay, kind: TrainingKind, title: String, minutes: Int, isKey: Bool = false,
                isDone: Bool = false, isSkipped: Bool = false, weekNumber: Int = 1, isLighterWeek: Bool = false,
                isWarmUp: Bool = false) {
        self.day = day
        self.kind = kind
        self.title = title
        self.minutes = minutes
        self.isKey = isKey
        self.isDone = isDone
        self.isSkipped = isSkipped
        self.weekNumber = weekNumber
        self.isLighterWeek = isLighterWeek
        self.isWarmUp = isWarmUp
    }

    var isTraining: Bool { kind != .rest && !isSkipped }
    /// A session that counts toward the week (and can be missed).
    var counts: Bool { isTraining && !isWarmUp }
    /// "Mobility and stretching" for "Warm-up: mobility and stretching".
    var shortTitle: String {
        guard isWarmUp, let colon = title.firstIndex(of: ":") else { return title }
        let rest = title[title.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        return rest.isEmpty ? title : rest.prefix(1).uppercased() + rest.dropFirst()
    }
}

public struct ReminderInput: Equatable, Sendable {
    public var sessions: [ReminderSession]
    public var totalWeeks: Int
    public var planEnd: LocalDay
    public var raceDate: LocalDay?
    public var targetSeconds: Int?

    public init(sessions: [ReminderSession], totalWeeks: Int, planEnd: LocalDay, raceDate: LocalDay? = nil,
                targetSeconds: Int? = nil) {
        self.sessions = sessions
        self.totalWeeks = totalWeeks
        self.planEnd = planEnd
        self.raceDate = raceDate
        self.targetSeconds = targetSeconds
    }

    /// The active plan; `isDone` says whether a session is logged.
    public init(plan: PlanTree, isDone: (UUID) -> Bool) {
        let weeks = plan.weeks
        sessions = weeks.flatMap { week in
            week.sessions.filter { $0.status != .removed }.map {
                ReminderSession(day: $0.scheduledOn, kind: $0.kind, title: $0.title, minutes: $0.targetMinutes,
                                isKey: $0.isKey, isDone: isDone($0.id), isSkipped: $0.status == .skipped,
                                weekNumber: week.number, isLighterWeek: week.isDeload,
                                isWarmUp: $0.scheduledOn < week.startDate)
            }
        }
        totalWeeks = weeks.count
        planEnd = plan.endDate
        raceDate = plan.goal?.raceDate
        targetSeconds = plan.goal?.targetSeconds
    }
}

public struct ReminderNote: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case planForToday = "plan_for_today", checkIn = "check_in", weekly, raceDay = "race_day" }
    /// "reminder.<day>": one per day, so the daily limit holds.
    public var id: String
    public var kind: Kind
    public var fireAt: Date
    public var title: String
    public var body: String
}

public enum Reminders {
    public static let idPrefix = "reminder."
    /// Longer than this, the plan note says even 30 minutes counts.
    static let squeezeAfterMinutes = 40

    /// The reminders for today and the next `days - 1` days, in order. Each
    /// day gets the one note that fits it; a note whose time has passed is
    /// left out (it went out already), so a day never gets a second one.
    public static func plan(_ input: ReminderInput, settings raw: ReminderSettings, now: Date = .now,
                            calendar: Calendar = .current, days: Int = 7) -> [ReminderNote] {
        let settings = raw.clamped
        guard settings.isOn else { return [] }
        let today = LocalDay(now, calendar: calendar)
        let byDay = Dictionary(grouping: input.sessions, by: \.day)
        guard let firstDay = input.sessions.map(\.day).min() else { return [] }
        let lastDay = min(input.planEnd, input.raceDate ?? input.planEnd)
        var notes: [ReminderNote] = []
        for offset in 0..<days {
            let day = today.adding(days: offset, calendar: calendar)
            guard day <= lastDay else { break }
            // Before the plan's first session (warm-ups count) there's nothing to remind about.
            guard day >= firstDay else { continue }
            guard let note = note(for: day, byDay: byDay, firstDay: firstDay, input: input, settings: settings,
                                  calendar: calendar), note.fireAt > now else { continue }
            notes.append(note)
        }
        return notes
    }

    private static func note(for day: LocalDay, byDay: [LocalDay: [ReminderSession]], firstDay: LocalDay,
                             input: ReminderInput, settings: ReminderSettings, calendar: Calendar) -> ReminderNote? {
        let picked = at(day, hour: settings.hour, minute: settings.minute, calendar: calendar)
        let id = idPrefix + day.iso
        if day == input.raceDate {
            return ReminderNote(id: id, kind: .raceDay, fireAt: picked, title: "Race day",
                                body: "You've done the work. Trust your training and go enjoy it.")
        }
        let todays = (byDay[day] ?? []).filter(\.isTraining)
        let pending = todays.filter { !$0.isDone }
        let yesterday = day.adding(days: -1, calendar: calendar)
        let missed: ReminderSession? = yesterday >= firstDay
            ? (byDay[yesterday] ?? []).first(where: { $0.counts && !$0.isDone }) : nil
        let isSunday = calendar.component(.weekday, from: day.date(calendar: calendar)) == 1
        let daysToRace = input.raceDate.map { day.days(until: $0, calendar: calendar) }
        let week = weekOf(day, todays: todays, input: input, calendar: calendar)

        // Warm-up days before week 1: an easy, optional start.
        if settings.planForToday, !pending.isEmpty, pending.allSatisfy(\.isWarmUp) {
            var parts = [sessionLine(pending), "An easy start before week 1. Even a few minutes gets you moving."]
            if let line = countdown(daysToRace, target: input.targetSeconds, within: 8...) { parts.append(line) }
            return ReminderNote(id: id, kind: .planForToday, fireAt: picked, title: "Warm-up day",
                                body: parts.joined(separator: " "))
        }
        if settings.planForToday, let first = pending.first {
            var parts = [sessionLine(pending)]
            if settings.missedCheckIn, missed != nil {
                parts.append("Yesterday's session didn't get logged. No stress, today is a fresh start.")
            } else if isSunday && settings.weeklyNote, week.due > 0 {
                parts.append("Last one of the week: \(week.done) of \(week.due) done so far.")
            } else {
                parts.append(Motivation.line(Motivation.Context(
                    kind: first.kind, isKey: first.isKey, isToday: true, isPast: false, isDone: false,
                    doneThisWeek: week.done, dueThisWeek: week.due, weekNumber: first.weekNumber,
                    totalWeeks: input.totalWeeks, isLighterWeek: first.isLighterWeek, daysToRace: daysToRace,
                    seed: first.weekNumber + offsetInWeek(day, calendar: calendar))))
            }
            if pending.reduce(0, { $0 + $1.minutes }) > squeezeAfterMinutes {
                parts.append("Short on time? Even 30 minutes of it counts.")
            }
            if let line = countdown(daysToRace, target: input.targetSeconds, within: 8...) { parts.append(line) }
            return ReminderNote(id: id, kind: .planForToday, fireAt: picked, title: "Plan for today",
                                body: parts.joined(separator: " "))
        }
        if isSunday && settings.weeklyNote, week.due > 0 {
            var parts: [String] = []
            if week.done >= week.due {
                parts.append("All \(week.due) sessions done this week. That's how race fitness is built.")
            } else {
                parts.append("\(week.done) of \(week.due) sessions done this week. Every one adds up.")
            }
            if settings.missedCheckIn, missed != nil, todays.isEmpty {
                parts.append("If yesterday's session happened, log it so your coach knows.")
            }
            if let next = nextSession(after: day, byDay: byDay, calendar: calendar) {
                parts.append("Next up: \(next.shortTitle) on \(next.day.weekdayLong(calendar: calendar)).")
            }
            if let line = countdown(daysToRace, target: input.targetSeconds, within: 1...) { parts.append(line) }
            return ReminderNote(id: id, kind: .weekly, fireAt: at(day, hour: ReminderSettings.weeklyHour, minute: 0, calendar: calendar),
                                title: "Week \(week.number) wrap-up", body: parts.joined(separator: " "))
        }
        // A check-in only on a day with nothing else done or planned.
        if settings.missedCheckIn, let missed, todays.isEmpty {
            var body = "Yesterday's session (\(missed.shortTitle)) didn't get logged. If you did it, log it so your coach knows. "
                + "If not, no stress: squeeze in 30 easy minutes today, or pick it back up next session."
            if let line = countdown(daysToRace, target: input.targetSeconds, within: 8...) { body += " " + line }
            return ReminderNote(id: id, kind: .checkIn, fireAt: picked, title: "Quick check-in", body: body)
        }
        return nil
    }

    /// "Today: Easy run (30 min)." / "Today: Strength (45 min), then Easy run (20 min)."
    static func sessionLine(_ sessions: [ReminderSession]) -> String {
        "Today: " + sessions.prefix(2).map { "\($0.shortTitle) (\($0.minutes) minutes)" }.joined(separator: ", then ") + "."
    }

    /// "47 days to race day." with the goal time when there is one.
    static func countdown(_ days: Int?, target: Int?, within range: PartialRangeFrom<Int>) -> String? {
        guard let days, range.contains(days) else { return nil }
        let plural = days == 1 ? "day" : "days"
        if let target { return "\(days) \(plural) to race day and your \(RaceTime.format(target)) goal." }
        return "\(days) \(plural) to race day."
    }

    private static func weekOf(_ day: LocalDay, todays: [ReminderSession], input: ReminderInput,
                               calendar: Calendar) -> (number: Int, done: Int, due: Int) {
        let number = todays.first?.weekNumber
            ?? input.sessions.filter { $0.day <= day }.max { $0.day < $1.day }?.weekNumber ?? 1
        let week = input.sessions.filter { $0.weekNumber == number && $0.counts }
        return (number, week.filter(\.isDone).count, week.count)
    }

    private static func nextSession(after day: LocalDay, byDay: [LocalDay: [ReminderSession]],
                                    calendar: Calendar) -> ReminderSession? {
        for offset in 1...7 {
            if let s = byDay[day.adding(days: offset, calendar: calendar)]?.first(where: \.isTraining) { return s }
        }
        return nil
    }

    private static func offsetInWeek(_ day: LocalDay, calendar: Calendar) -> Int {
        (calendar.component(.weekday, from: day.date(calendar: calendar)) + 5) % 7
    }

    static func at(_ day: LocalDay, hour: Int, minute: Int, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day.date(calendar: calendar))
            ?? day.date(calendar: calendar)
    }
}

extension LocalDay {
    /// "Monday", "Tuesday", ...
    func weekdayLong(calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "EEEE"
        return f.string(from: date(calendar: calendar))
    }
}
