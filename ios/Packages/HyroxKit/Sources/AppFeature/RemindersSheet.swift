import DesignSystem
import HyroxCore
import SwiftUI
#if os(iOS)
import UIKit
#endif

/// Profile > Reminders: when the plan-for-today note comes, and which
/// reminders the phone sends. Nothing goes out between 9 PM and 8 AM, and
/// never more than one a day.
struct RemindersSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL

    var body: some View {
        let reminders = app.reminders
        let s = reminders.settings
        NavigationStack {
            Form {
                if reminders.isAllowed == false {
                    Section {
                        Label("Notifications are off for HyroxTrainer in iPhone Settings.", systemImage: "bell.slash.fill")
                            .font(Typo.subhead).foregroundStyle(Palette.warning)
                        #if os(iOS)
                        Button("Open iPhone Settings") {
                            if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                        }
                        #endif
                    }
                }
                if reminders.isAllowed == nil && s.isOn {
                    Section {
                        Button("Allow notifications") { Task { await reminders.enable() } }
                            .font(.headline)
                    } footer: {
                        Text("iPhone asks once. Reminders start as soon as you allow them.")
                    }
                }
                Section {
                    Toggle("Workout reminders", isOn: bind(\.isOn, s))
                    if s.isOn {
                        DatePicker("Time", selection: timeBinding(s), in: allowedTimes(), displayedComponents: .hourAndMinute)
                    }
                } footer: {
                    Text("Quiet hours are 9 PM to 8 AM, and you'll get at most one reminder a day.")
                }
                if s.isOn {
                    Section {
                        toggle("Plan for today", "On training days: the session, and a nudge to fit in even 30 minutes.", \.planForToday, s)
                        toggle("Missed session check-in", "The day after a session that wasn't logged. Kind, never nagging.", \.missedCheckIn, s)
                        toggle("Weekly progress", "Sunday at 6 PM: sessions done and the countdown to race day.", \.weeklyNote, s)
                    } header: {
                        Text("Send me")
                    }
                    if let next = reminders.scheduled.first {
                        Section {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(next.title).font(.system(.subheadline, weight: .semibold))
                                Text(next.body).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                                Text(next.fireAt.formatted(.dateTime.weekday(.wide).hour().minute()))
                                    .font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                            }
                            .accessibilityElement(children: .combine)
                        } header: {
                            Text("Next reminder")
                        }
                    }
                }
            }
            .tint(Palette.accent)
            .navigationTitle("Reminders")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationDetents([.large])
        .task { await reminders.reschedule(force: true) }
    }

    private func toggle(_ title: String, _ detail: String, _ field: WritableKeyPath<ReminderSettings, Bool>,
                        _ s: ReminderSettings) -> some View {
        Toggle(isOn: bind(field, s)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(detail).font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    private func bind(_ field: WritableKeyPath<ReminderSettings, Bool>, _ s: ReminderSettings) -> Binding<Bool> {
        Binding(get: { app.reminders.settings[keyPath: field] }, set: { on in
            var new = app.reminders.settings
            new[keyPath: field] = on
            Task { await app.reminders.update(new) }
        })
    }

    private func timeBinding(_ s: ReminderSettings) -> Binding<Date> {
        Binding(get: {
            let s = app.reminders.settings
            return Calendar.current.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: .now) ?? .now
        }, set: { date in
            var new = app.reminders.settings
            let c = Calendar.current.dateComponents([.hour, .minute], from: date)
            new.hour = c.hour ?? new.hour
            new.minute = c.minute ?? new.minute
            Task { await app.reminders.update(new) }
        })
    }

    /// 8:00 AM to 8:45 PM today, so the picker can't land in quiet hours.
    private func allowedTimes() -> ClosedRange<Date> {
        let cal = Calendar.current
        let start = cal.date(bySettingHour: ReminderSettings.earliest.hour, minute: ReminderSettings.earliest.minute, second: 0, of: .now) ?? .now
        let end = cal.date(bySettingHour: ReminderSettings.latest.hour, minute: ReminderSettings.latest.minute, second: 0, of: .now) ?? .now
        return start...end
    }
}

extension ReminderSettings {
    /// "8:00 AM" for the Profile row.
    var timeLabel: String {
        let date = Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: .now) ?? .now
        return date.formatted(date: .omitted, time: .shortened)
    }
}

/// On Today, once: offers the morning plan-for-the-day reminder.
struct ReminderOfferCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                IconTile("bell.badge.fill", color: Palette.tealText, tint: Palette.tealTint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Get your plan each morning").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                    Text("A reminder on training days at 8 AM, a kind check-in if one slips, and a Sunday progress note.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Button("Turn On") { Task { await app.reminders.enable() } }
                    .buttonStyle(.primary)
                    .accessibilityIdentifier("turnOnReminders")
                Button("Not Now") { withAnimation { app.reminders.dismissOffer() } }
                    .font(.system(.subheadline, weight: .semibold))
                    .foregroundStyle(Palette.textSecondary)
                    .frame(minWidth: 88, minHeight: 44)
            }
        }
        .padding(14)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
    }
}
