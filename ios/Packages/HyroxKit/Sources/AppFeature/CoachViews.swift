import DesignSystem
import HyroxCore
import SwiftUI

/// Today's coach card: readiness, then the newest suggestion (Accept, or
/// swipe right to dismiss), or an offer to share health data with the coach.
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
                    .id(suggestion.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.92).combined(with: .opacity), removal: .opacity))
            } else if coach.canOffer {
                offer
            }
            if let message = coach.errorMessage {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(Typo.caption).foregroundStyle(Palette.warning)
            }
        }
        .animation(.spring(response: 0.4, dampingFraction: 0.75), value: coach.pending.first?.id)
    }

    private var offer: some View {
        Button { app.coach.showConsent = true } label: {
            HStack(spacing: 12) {
                IconTile("figure.run.circle.fill", color: Palette.accent, tint: Palette.blueTint)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Let your coach adapt your plan").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                    Text("Share a daily summary of sleep, heart rate variability and resting heart rate.")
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
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let suggestion: Suggestion
    var more: Int

    /// How far the card is dragged to the right.
    @State private var offset: CGFloat = 0
    /// Decided on the first move of a drag, so scrolling up and down the
    /// page never drags the card sideways.
    @State private var horizontal: Bool?
    @State private var dismissed = false
    @AppStorage("coachSwipeHintShown") private var hintShown = false

    /// Past this, or flicked fast enough, letting go dismisses.
    private let threshold: CGFloat = 110

    var body: some View {
        let busy = app.coach.working == suggestion.id
        let progress = min(1, max(0, offset / threshold))
        Card {
            VStack(alignment: .leading, spacing: 10) {
                // One VoiceOver element for the suggestion, carrying Dismiss.
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: symbol).foregroundStyle(tint)
                        Text("Coach suggests").font(.system(.footnote, weight: .bold)).foregroundStyle(tint)
                        Spacer(minLength: 0)
                        if more > 0 {
                            Text("+\(more) more").font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Text(PlainWords.clean(suggestion.title)).font(.system(.headline, weight: .heavy))
                    Text(PlainWords.clean(suggestion.reason)).font(Typo.subhead).foregroundStyle(Palette.textSecondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let line = suggestion.affectsLine {
                        Label(line, systemImage: "calendar").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .accessibilityElement(children: .combine)
                .accessibilityAction(named: "Dismiss") { dismiss() }
                Button("Accept") { Task { await app.coach.accept(suggestion) } }
                    .buttonStyle(.primary)
                    .disabled(busy)
                    .overlay { if busy { ProgressView() } }
                HStack(spacing: 6) {
                    Image(systemName: "hand.draw")
                    Text("Swipe right to dismiss. Nothing changes unless you accept.")
                }
                .font(Typo.caption2).foregroundStyle(Palette.textSecondary)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Nothing changes unless you accept. Dismiss is in actions.")
            }
        }
        .offset(x: offset)
        .rotationEffect(.degrees(reduceMotion ? 0 : Double(offset) / 40), anchor: .bottom)
        .opacity(dismissed ? 0 : 1 - Double(max(0, offset - threshold)) / 300)
        // Laid out in the card's resting place, so it shows as the card moves away.
        .background { dismissBadge(progress: progress) }
        .contentShape(Rectangle())
        .simultaneousGesture(drag(busy: busy))
        .sensoryFeedback(.impact(weight: .light), trigger: offset >= threshold) { _, crossed in crossed }
        .sensoryFeedback(.success, trigger: dismissed) { _, now in now }
        .popIn()
        .task { await nudgeOnce() }
    }

    /// Shows behind the card as it moves right.
    private func dismissBadge(progress: CGFloat) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "xmark.circle.fill").font(.system(size: 20, weight: .bold))
                .scaleEffect(0.7 + 0.3 * progress)
            Text("Not now").font(.system(.subheadline, weight: .bold))
        }
        .foregroundStyle(Palette.tealText)
        .padding(.leading, 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background(Palette.tealTint, in: RoundedRectangle(cornerRadius: Metrics.cardRadius, style: .continuous))
        .opacity(Double(progress))
        .accessibilityHidden(true)
    }

    private func drag(busy: Bool) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !busy, !dismissed else { return }
                if horizontal == nil {
                    horizontal = abs(value.translation.width) > abs(value.translation.height) * 1.2
                }
                guard horizontal == true else { return }
                let x = value.translation.width
                // Rubber band to the left: the card only goes right.
                offset = x > 0 ? x : x / 5
            }
            .onEnded { value in
                defer { horizontal = nil }
                guard horizontal == true, !busy, !dismissed else { return }
                if offset > threshold || value.predictedEndTranslation.width > threshold * 2.2 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) { offset = 0 }
                }
            }
    }

    /// Fly off to the right with a bounce, then decline (what Not Now did).
    private func dismiss() {
        guard !dismissed else { return }
        hintShown = true
        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
            offset = 520
            dismissed = true
        }
        Task {
            try? await Task.sleep(for: .milliseconds(220))
            await app.coach.decline(suggestion)
            // Couldn't reach the server: the card stays, so bounce it back.
            if app.coach.pending.contains(where: { $0.id == suggestion.id }) {
                withAnimation(.spring(response: 0.4, dampingFraction: 0.6)) {
                    offset = 0
                    dismissed = false
                }
            }
        }
    }

    /// The first card ever shown peeks right and bounces back, once.
    private func nudgeOnce() async {
        guard !hintShown, !reduceMotion else { return }
        try? await Task.sleep(for: .seconds(1.2))
        guard !hintShown, offset == 0, horizontal == nil else { return }
        hintShown = true
        withAnimation(.easeOut(duration: 0.25)) { offset = 44 }
        try? await Task.sleep(for: .milliseconds(300))
        guard horizontal == nil, !dismissed else { return }
        withAnimation(.spring(response: 0.4, dampingFraction: 0.5)) { offset = 0 }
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
