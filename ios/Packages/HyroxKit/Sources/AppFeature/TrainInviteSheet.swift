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
                VStack(alignment: .leading, spacing: 14) {
                    header
                    if sent {
                        sentCard.popIn()
                    } else {
                        if partner == nil { partnerPicker }
                        Card {
                            VStack(alignment: .leading, spacing: 12) {
                                DatePicker("When", selection: $startsAt, in: Date()...Date().addingTimeInterval(120 * 86_400))
                                    .font(.system(.callout, weight: .semibold))
                                Divider()
                                TextField("Where (gym or meeting spot)", text: $place)
                                    .font(.system(.callout, weight: .semibold))
                                    .onChange(of: place) { _, v in if v.count > 80 { place = String(v.prefix(80)) } }
                                Divider()
                                TextField("Note (optional)", text: $note, axis: .vertical)
                                    .lineLimit(1...3)
                                    .font(.system(.callout))
                                    .onChange(of: note) { _, v in if v.count > 200 { note = String(v.prefix(200)) } }
                            }
                        }
                        Text("They get a notification and answer in the Friends tab. Your plans stay as they are.")
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                        if let message = app.social.errorMessage {
                            Label(message, systemImage: "exclamationmark.triangle.fill").font(Typo.caption).foregroundStyle(Palette.warning)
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
                .padding(.vertical, 16)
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
        HStack(spacing: 12) {
            if let who {
                PersonAvatar(person: who, size: 48)
            } else {
                IconTile("figure.2.arms.open", color: Palette.tealText, tint: Palette.tealTint, size: 48)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(who.map { "With \($0.name)" } ?? "Pick a partner").font(.system(.footnote, weight: .semibold))
                    .foregroundStyle(Palette.tealText)
                Text(title).font(.system(size: 22, weight: .heavy)).lineLimit(2)
                if let session, session.targetMinutes > 0 {
                    Text("\(session.targetMinutes) min · from your plan").font(Typo.caption).foregroundStyle(Palette.textSecondary)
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
                HStack(spacing: 8) {
                    ForEach(app.social.partners) { p in
                        let on = chosen?.id == p.id
                        Button { chosen = p } label: {
                            VStack(spacing: 6) {
                                PersonAvatar(person: p, size: 48)
                                    .overlay(Circle().stroke(on ? Palette.accent : .clear, lineWidth: 3))
                                Text(p.displayName?.split(separator: " ").first.map(String.init) ?? p.name)
                                    .font(.system(.footnote, weight: .bold)).lineLimit(1)
                            }
                            .frame(width: 80)
                            .padding(.vertical, 10)
                            .background(on ? Palette.blueTint : Palette.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(p.name)
                        .accessibilityAddTraits(on ? .isSelected : [])
                        .animation(Motion.pop, value: on)
                    }
                }
            }
            .scrollClipDisabled()
        }
    }

    private var sentCard: some View {
        GradientCard {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: "paperplane.fill").font(.system(size: 26, weight: .bold))
                Text("Invite sent").font(.system(.title3, weight: .heavy))
                Text("You'll see \(who?.name ?? "their") answer in the Friends tab, and on Today once it's on.")
                    .font(Typo.subhead).foregroundStyle(Palette.onGradientSecondary)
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
        if await app.social.send(invite) { withAnimation(Motion.pop) { sent = true } }
    }

    /// 6 PM on the session's day (or tomorrow), never in the past.
    static func defaultStart(for day: LocalDay?, now: Date = Date(), calendar: Calendar = .current) -> Date {
        let base = day?.date(calendar: calendar) ?? calendar.date(byAdding: .day, value: 1, to: now) ?? now
        let evening = calendar.date(bySettingHour: 18, minute: 0, second: 0, of: base) ?? base
        return evening > now ? evening : calendar.date(byAdding: .hour, value: 1, to: now) ?? now
    }
}
