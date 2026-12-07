import DesignSystem
import HyroxCore
import SwiftUI

/// Invite a training partner (you follow each other) to a time and place,
/// from a session in your plan or from their profile. Neither plan changes.
struct TrainInviteSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    /// Preset from a profile; otherwise picked from your partners.
    var partner: Person? = nil
    /// Preset from the session sheet.
    var session: PlannedSession? = nil

    @State private var chosen: Person?
    @State private var startsAt = Date()
    @State private var place = ""
    @State private var note = ""
    @State private var working = false
    @State private var sent = false

    private var who: Person? { partner ?? chosen }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: Metrics.space4) {
                    header
                    if sent {
                        sentCard.popIn()
                    } else {
                        if partner == nil { partnerPicker }
                        Card {
                            VStack(alignment: .leading, spacing: Metrics.space3) {
                                DatePicker("When", selection: $startsAt, in: Date()...Date().addingTimeInterval(120 * 86_400))
                                    .font(Typo.headline)
                                Divider()
                                TextField("Where (gym or meeting spot)", text: $place)
                                    .font(Typo.headline)
                                    .onChange(of: place) { _, v in if v.count > 80 { place = String(v.prefix(80)) } }
                                Divider()
                                TextField("Note (optional)", text: $note, axis: .vertical)
                                    .lineLimit(1...3)
                                    .font(Typo.callout)
                                    .onChange(of: note) { _, v in if v.count > 200 { note = String(v.prefix(200)) } }
                            }
                        }
                        Text("They get a notification and answer in the Friends tab. Your plans stay as they are.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        if let message = app.social.errorMessage {
                            Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.danger)
                        }
                        Button {
                            Task { await send() }
                        } label: {
                            Label(who.map { "Invite \($0.name)" } ?? "Pick a Partner", systemImage: "paperplane.fill")
                        }
                        .buttonStyle(.primary)
                        .disabled(who == nil || working)
                    }
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.vertical, Metrics.space4)
            }
            .foregroundStyle(Palette.textPrimary)
            .background(Palette.background.ignoresSafeArea())
            .navigationTitle("Train Together")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(sent ? "Done" : "Cancel") { dismiss() } }
            }
        }
        .presentationDetents([.large])
        .task {
            startsAt = Self.defaultStart(for: session?.scheduledOn)
            if partner == nil, app.social.partners.isEmpty { await app.social.refresh() }
        }
    }

    private var title: String { session?.title ?? "Train together" }

    private var header: some View {
        HStack(spacing: Metrics.space3) {
            if let who {
                PersonAvatar(person: who, size: 48)
            } else {
                IconTile("figure.2.arms.open", color: Palette.tealText, tint: Palette.tealTint, size: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(who.map { "With \($0.name)" } ?? "Pick a partner").font(Typo.captionStrong)
                    .foregroundStyle(Palette.tealText)
                Text(title).font(Typo.title2).lineLimit(2)
                if let session, session.targetMinutes > 0 {
                    Text("\(session.targetMinutes) minutes · from your plan").font(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private var partnerPicker: some View {
        if app.social.partners.isEmpty {
            Card(background: Palette.blueTint) {
                Text("You can invite people who follow you and who you follow back. Find them in the Friends tab.")
                    .font(Typo.subhead)
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Metrics.space2) {
                    ForEach(app.social.partners) { p in
                        let on = chosen?.id == p.id
                        Button { chosen = p } label: {
                            VStack(spacing: Metrics.space2) {
                                PersonAvatar(person: p, size: 48)
                                    .overlay(Circle().stroke(on ? Palette.accent : .clear, lineWidth: 3))
                                Text(p.displayName?.split(separator: " ").first.map(String.init) ?? p.name)
                                    .font(Typo.captionStrong).lineLimit(1)
                            }
                            .frame(width: 80)
                            .padding(.vertical, Metrics.space3)
                            .background(on ? Palette.blueTint : Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(p.name)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .animation(Motion.snappy, value: on)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var sentCard: some View {
        HeroCard {
            VStack(alignment: .leading, spacing: Metrics.space2) {
                Image(systemName: "paperplane.fill").font(Typo.title)
                Text("Invite sent").font(Typo.title3)
                Text("You'll see \(who?.name ?? "their") answer in the Friends tab, and on Today once it's on.")
                    .font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
            }
        }
    }

    private func send() async {
        guard let who else { return }
        working = true
        defer { working = false }
        let trimmedPlace = place.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedNote = note.trimmingCharacters(in: .whitespacesAndNewlines)
        let invite = NewTrainInvite(partnerId: who.id, startsAt: startsAt, sessionId: session?.id,
                                    title: session == nil ? "Train together" : nil,
                                    place: trimmedPlace.isEmpty ? nil : trimmedPlace,
                                    note: trimmedNote.isEmpty ? nil : trimmedNote)
        if await app.social.send(invite) { withAnimation(Motion.snappy) { sent = true } }
    }

    /// 6 PM on the session's day (or tomorrow), never in the past.
    static func defaultStart(for day: LocalDay?, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let base = day?.date(calendar: calendar) ?? calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: base) ?? base
        return evening > now ? evening : calendar.date(byAdding: .hour, value: 1, to: now) ?? now
    }
}
