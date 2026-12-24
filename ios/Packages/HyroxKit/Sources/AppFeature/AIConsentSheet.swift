import DesignSystem
import HyroxCore
import SwiftUI

/// The one-line AI agreement and, for a new member, whether the profile is
/// public. Seen once: the last part of signing up, or a small sheet for
/// people who already have an account. Closing it counts as no answer, and
/// nothing is sent.
struct AIAgreementView: View {
    @Environment(AppModel.self) private var app
    @State private var showTerms = false
    /// What the person picked here. Until then the switch shows the profile
    /// as it is, so a private one never turns public by itself.
    @State private var pickedPublic: Bool?
    let onAnswer: () -> Void

    init(onAnswer: @escaping () -> Void) {
        self.onAnswer = onAnswer
    }

    private var isPublic: Bool { pickedPublic ?? !app.profile.isPrivate }

    var body: some View {
        VStack(spacing: Metrics.space4) {
            Spacer(minLength: 0)
            IconTile("sparkles", color: .white, tint: Palette.accent, size: 56)
            Text("Meet your AI coach").font(Typo.title)
            Text(AITerms.line)
                .font(Typo.body).foregroundStyle(Palette.textSecondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button("See exactly what's sent") { showTerms = true }
                .font(Typo.subheadStrong).foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
            Spacer(minLength: 0)
            if app.profile.needsVisibilityChoice {
                Toggle(isOn: Binding(get: { isPublic }, set: { pickedPublic = $0 })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Public profile").font(Typo.headline)
                        Text(isPublic ? "Anyone signed in can follow you and see your workouts and race goal."
                                      : "You approve each follower first.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .tint(Palette.accent)
                .padding(Metrics.space4)
                .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            }
            if let message = app.ai.errorMessage ?? app.profile.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
            Button {
                Task { if await saveVisibility(), await app.ai.allow() { onAnswer() } }
            } label: {
                if app.ai.isWorking { ProgressView() } else { Text("Agree and Continue") }
            }
            .buttonStyle(.primary)
            Button("Continue Without AI") {
                Task {
                    guard await saveVisibility() else { return }
                    await app.ai.decline()
                    onAnswer()
                }
            }
            .font(Typo.subheadStrong).foregroundStyle(Palette.accentText)
            .frame(minHeight: 44)
        }
        .disabled(app.ai.isWorking || app.profile.isWorking)
        .padding(Metrics.space5)
        .foregroundStyle(Palette.textPrimary)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Palette.background.ignoresSafeArea())
        .sheet(isPresented: $showTerms) {
            NavigationStack {
                ScrollView {
                    Text(AITerms.full).font(Typo.subhead).padding(Metrics.space5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .navigationTitle("AI Terms")
                .navigationBarTitleDisplayModeInlineIfAvailable()
                .closeButton { showTerms = false }
            }
        }
    }
}

extension AIAgreementView {
    /// Saved with either answer. Nothing goes on until a "private" is stored.
    private func saveVisibility() async -> Bool {
        guard app.profile.needsVisibilityChoice else { return true }
        return await app.profile.savePrivacy(isPrivate: !isPublic)
    }
}

/// The same agreement as a sheet, for people who are already signed in.
struct AIConsentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let onAnswer: () -> Void

    init(onAnswer: @escaping () -> Void = {}) {
        self.onAnswer = onAnswer
    }

    var body: some View {
        AIAgreementView {
            dismiss()
            onAnswer()
        }
        // Room for the grab handle above the icon.
        .padding(.top, Metrics.space4)
        .presentationDetents(app.profile.needsVisibilityChoice ? [.large] : [.fraction(0.65), .large])
        .presentationBackground(Palette.background)
        .presentationDragIndicator(.visible)
    }
}
