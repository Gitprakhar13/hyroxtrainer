import DesignSystem
import HyroxCore
import SwiftUI

/// Asks before any answers go to Google's AI. Both answers lead to a plan,
/// and closing the sheet counts as no answer: nothing is sent.
struct AIConsentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var showFull = false
    /// Runs after either answer.
    let onAnswer: () -> Void

    init(onAnswer: @escaping () -> Void = {}) {
        self.onAnswer = onAnswer
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    IconTile("sparkles", color: .white, tint: Palette.accent, size: 56)
                    Text("Use AI for your training plan?").font(Typo.title)
                    VStack(alignment: .leading, spacing: Metrics.space3) {
                        ForEach(AITerms.summary, id: \.self) { line in
                            Label(line, systemImage: "checkmark.circle.fill")
                                .labelStyle(CueLabelStyle(color: Palette.accent))
                                .font(Typo.subhead)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Read the full AI Terms") { showFull = true }
                        .font(Typo.subheadStrong).foregroundStyle(Palette.accentText)
                    if let message = app.ai.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                    }
                    Button {
                        Task { if await app.ai.allow() { finish() } }
                    } label: {
                        if app.ai.isWorking { ProgressView() } else { Text("Agree and Use AI") }
                    }
                    .buttonStyle(.primary)
                    Button("Continue Without AI") {
                        Task {
                            await app.ai.decline()
                            finish()
                        }
                    }
                    .buttonStyle(.outline)
                }
                .disabled(app.ai.isWorking)
                .padding(Metrics.space5)
            }
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.background.ignoresSafeArea())
            .sheet(isPresented: $showFull) {
                NavigationStack {
                    ScrollView {
                        Text(AITerms.full).font(Typo.subhead).padding(Metrics.space5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle("AI Terms")
                    .navigationBarTitleDisplayModeInlineIfAvailable()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showFull = false } } }
                }
            }
        }
    }

    private func finish() {
        dismiss()
        onAnswer()
    }
}
