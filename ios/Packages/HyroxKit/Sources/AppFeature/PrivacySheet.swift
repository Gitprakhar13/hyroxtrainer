import DesignSystem
import HyroxCore
import SwiftUI

/// Who sees your training. Profiles are public by default: anyone signed
/// in can follow right away. Private makes you approve each follower. Health data, heart rate, effort, pain and notes are never
/// shared, so they have no switch here.
struct PrivacySheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let profile = app.profile
        NavigationStack {
            Form {
                Section {
                    Toggle(isOn: binding(get: { profile.isPrivate }, set: { on in
                        Task { await profile.savePrivacy(isPrivate: on) }
                    })) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Private account")
                            Text(profile.isPrivate ? "You approve each new follower." : "Anyone signed in can follow you right away.")
                                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                } footer: {
                    Text("People can always find you by name or @username and see your photo.")
                }
                Section {
                    share("Race goal", \.goal, set: { PrivacySettings(goal: $0) })
                    share("Sessions done this week", \.adherence, set: { PrivacySettings(adherence: $0) })
                    share("Finished workouts", \.workouts, set: { PrivacySettings(workouts: $0) })
                    Toggle("Workouts from Apple Health", isOn: binding(
                        get: { profile.sharesImports && profile.shares(\.workouts) },
                        set: { on in Task { await profile.savePrivacy(privacy: PrivacySettings(imports: PrivacySettings.value(on))) } }
                    ))
                    .disabled(!profile.shares(\.workouts))
                } header: {
                    Text("Followers see")
                } footer: {
                    Text("Workouts show the type, time and distance. You can hide or show a single workout from your history in Progress. Heart rate, effort, pain, notes and health data are never shared.")
                }
                if let message = profile.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                }
            }
            .tint(Palette.accent)
            .disabled(profile.isWorking)
            .navigationTitle("Privacy")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .closeButton { dismiss() }
        }
        .presentationDetents([.medium, .large])
        .task { if profile.me == nil { await profile.load() } }
    }

    private func share(_ title: String, _ field: KeyPath<PrivacySettings, String?>, set: @escaping (String) -> PrivacySettings) -> some View {
        Toggle(title, isOn: binding(get: { app.profile.shares(field) }, set: { on in
            Task { await app.profile.savePrivacy(privacy: set(PrivacySettings.value(on))) }
        }))
    }

    private func binding(get: @escaping () -> Bool, set: @escaping (Bool) -> Void) -> Binding<Bool> {
        Binding(get: get, set: set)
    }
}
