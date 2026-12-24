import DesignSystem
import HyroxCore
import SwiftUI

/// The one-line AI agreement, seen once: the last part of signing up, or a
/// small sheet for people who already have an account. Closing it counts as
/// no answer, and nothing is sent.
struct AIAgreementView: View {
    @Environment(AppModel.self) private var app
    @State private var showTerms = false
    let onAnswer: () -> Void

    init(onAnswer: @escaping () -> Void) {
        self.onAnswer = onAnswer
    }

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
            if let message = app.ai.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
            }
            Button {
                Task { if await app.ai.allow() { onAnswer() } }
            } label: {
                if app.ai.isWorking { ProgressView() } else { Text("Agree and Continue") }
            }
            .buttonStyle(.primary)
            Button("Continue Without AI") {
                Task {
                    await app.ai.decline()
                    onAnswer()
                }
            }
            .font(Typo.subheadStrong).foregroundStyle(Palette.accentText)
            .frame(minHeight: 44)
        }
        .disabled(app.ai.isWorking)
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

/// The same agreement as a sheet, for people who are already signed in.
struct AIConsentSheet: View {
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
        .presentationDetents([.fraction(0.65), .large])
        .presentationBackground(Palette.background)
        .presentationDragIndicator(.visible)
    }
}
