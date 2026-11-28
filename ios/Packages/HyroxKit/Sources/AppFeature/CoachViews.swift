import DesignSystem
import HyroxCore
import SwiftUI

/// Today's coach card: readiness, then the newest suggestion with Accept
/// and Not Now, or an offer to share health data with the coach.
struct CoachCard: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        let coach = app.coach
        VStack(spacing: Metrics.rowSpacing) {
            if let readiness = coach.readiness {
                ReadinessRow(readiness: readiness, estimated: app.plans.today?.readiness == nil)
            }
            if let suggestion = coach.pending.first {
                SuggestionCard(suggestion: suggestion, more: coach.pending.count - 1)
            } else if coach.canOffer {
                offer
            }
            if let message = coach.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
    }

    private var offer: some View {
        Button { app.coach.showConsent = true } label: {
            HStack(spacing: 12) {
                IconTile("figure.run.circle.fill", color: Palette.accent, tint: Palette.blueTint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let your coach adapt your plan").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                    Text("Share a daily summary of sleep, HRV and resting heart rate.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Palette.separator)
            }
            .padding(14)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct ReadinessRow: View {
    let readiness: Readiness
    /// Worked out on the phone, before the coach has a baseline.
    var estimated: Bool

    var body: some View {
        HStack(spacing: 12) {
            Circle().fill(color).frame(width: 14, height: 14)
                .overlay(Circle().stroke(color.opacity(0.3), lineWidth: 6))
                .padding(.horizontal, 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(readiness.line).font(.system(.subheadline, weight: .bold))
                if let detail = readiness.detail {
                    Text(estimated ? "\(detail) · estimate" : detail)
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 12).padding(.trailing, 12)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Readiness \(readiness.status.rawValue). \(readiness.line)")
    }

    private var color: Color {
        switch readiness.status {
        case .green: Palette.green
        case .amber: Color(hex: 0xF5A623)
        case .red: Palette.warning
        }
    }
}

struct SuggestionCard: View {
    @Environment(AppModel.self) private var app
    let suggestion: Suggestion
    var more: Int

    var body: some View {
        let busy = app.coach.working == suggestion.id
        Card {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: symbol).foregroundStyle(tint)
                    Text("Coach suggests").font(.system(.footnote, weight: .bold)).foregroundStyle(tint)
                    Spacer(minLength: 0)
                    if more > 0 {
                        Text("+\(more) more").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                    }
                }
                Text(suggestion.title).font(.system(.headline, weight: .heavy))
                Text(suggestion.reason).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let line = suggestion.affectsLine {
                    Label(line, systemImage: "calendar").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                HStack(spacing: 10) {
                    Button("Not Now") { Task { await app.coach.decline(suggestion) } }
                        .buttonStyle(.outline)
                    Button("Accept") { Task { await app.coach.accept(suggestion) } }
                        .buttonStyle(.primary)
                }
                .disabled(busy)
                .overlay { if busy { ProgressView() } }
                Text("Nothing changes unless you accept.").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
            }
        }
        .popIn()
    }

    private var symbol: String {
        switch suggestion.group {
        case .safety: "cross.case.fill"
        case .goal: "flag.checkered"
        case .adherence: "calendar.badge.clock"
        case .progress: "chart.line.uptrend.xyaxis"
        }
    }

    private var tint: Color {
        switch suggestion.group {
        case .safety: Palette.warning
        case .goal, .adherence: Palette.accentText
        case .progress: Palette.greenText
        }
    }
}

/// The health data terms, agreed before the daily summary is uploaded.
struct CoachConsentSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    @State private var agreed = false
    @State private var showFull = false
    @State private var working = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    IconTile("heart.text.square.fill", color: .white, tint: Palette.accent, size: 56)
                    Text("Share health data with your coach").font(.system(size: 26, weight: .heavy))
                    Text("Your coach reads recovery from your Watch and suggests changes to your plan. You decide on every change.")
                        .font(Typo.body).foregroundStyle(Palette.textSecondary)
                    VStack(alignment: .leading, spacing: 10) {
                        ForEach(CoachTerms.summary, id: \.self) { line in
                            Label(line, systemImage: "checkmark.circle.fill")
                                .labelStyle(CueLabelStyle(color: Palette.green))
                                .font(Typo.subhead)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Button("Read the full Health Data Terms") { showFull = true }
                        .font(.system(.subheadline, weight: .semibold)).foregroundStyle(Palette.accentText)
                    Toggle(isOn: $agreed) {
                        Text("I agree to the Health Data Terms").font(.system(.subheadline, weight: .semibold))
                    }
                    .tint(Palette.accent)
                    .padding(14)
                    .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                    if let message = app.coach.errorMessage {
                        Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
                    }
                    Button {
                        working = true
                        Task {
                            await app.coach.agree()
                            working = false
                            if app.coach.isSharing { dismiss() }
                        }
                    } label: {
                        if working { ProgressView() } else { Text("Start Sharing") }
                    }
                    .buttonStyle(.primary)
                    .disabled(!agreed || working)
                    Button("Not Now") { dismiss() }
                        .buttonStyle(.outline)
                }
                .padding(20)
            }
            .background(Palette.background.ignoresSafeArea())
            .sheet(isPresented: $showFull) {
                NavigationStack {
                    ScrollView {
                        Text(CoachTerms.full).font(Typo.subhead).padding(20)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .navigationTitle("Health Data Terms")
                    .navigationBarTitleDisplayModeInlineIfAvailable()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { showFull = false } } }
                }
            }
        }
    }
}
