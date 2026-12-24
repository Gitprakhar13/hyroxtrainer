import DesignSystem
import HyroxCore
import SwiftUI

/// What's waiting for the person, one line each above today's workout:
/// readiness, the coach's suggestion and friends' invites. A tap opens it.
struct TodayNotices: View {
    @Environment(AppModel.self) private var app
    let invites: [TrainInvite]
    @State private var opened: Notice?

    enum Notice: Identifiable, Equatable {
        case coach
        case invite(UUID)
        var id: String {
            switch self {
            case .coach: "coach"
            case .invite(let id): id.uuidString
            }
        }
    }

    var body: some View {
        let coach = app.coach
        let suggestion = coach.pending.first
        if coach.readiness != nil || suggestion != nil || coach.canOffer || coach.errorMessage != nil || !invites.isEmpty {
            Card(padding: 0) {
                VStack(spacing: 0) {
                    if let readiness = coach.readiness {
                        row(readiness.line, symbol: "heart.fill", color: readiness.color) { opened = .coach }
                    }
                    if let suggestion {
                        if coach.readiness != nil { divider }
                        row("Coach suggests: \(PlainWords.clean(suggestion.title))", symbol: "bubble.left.fill",
                            color: Palette.accentText) { opened = .coach }
                    } else if coach.canOffer {
                        if coach.readiness != nil { divider }
                        row("Let your coach adapt your plan", symbol: "bubble.left.fill", color: Palette.accentText) {
                            app.coach.showConsent = true
                        }
                    }
                    if let message = coach.errorMessage {
                        row(message, symbol: "exclamationmark.triangle.fill", color: Palette.danger) { opened = .coach }
                    }
                    ForEach(Array(invites.enumerated()), id: \.element.id) { i, invite in
                        if i > 0 || coach.readiness != nil || suggestion != nil || coach.canOffer { divider }
                        row("\(invite.headline): \(invite.title)", symbol: "person.2.fill", color: Palette.tealText) {
                            opened = .invite(invite.id)
                        }
                    }
                }
            }
            .animation(Motion.smooth, value: suggestion?.id)
            .sheet(item: $opened) { TodayNoticeSheet(notice: $0) }
        }
    }

    private var divider: some View {
        Divider().overlay(Palette.separator).padding(.leading, Metrics.space10 + Metrics.space2)
    }

    private func row(_ text: String, symbol: String, color: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: Metrics.space3) {
                Image(systemName: symbol).font(Typo.subhead).foregroundStyle(color).frame(width: Metrics.space6)
                Text(text).font(Typo.subhead).foregroundStyle(Palette.textPrimary).lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, Metrics.space4)
            .frame(minHeight: Metrics.hitTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One notice in full: the coach's reason and Accept, or the invite with
/// its answers. Closes once there is nothing left to decide.
private struct TodayNoticeSheet: View {
    @Environment(AppModel.self) private var app
    @Environment(\.dismiss) private var dismiss
    let notice: TodayNotices.Notice

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                HStack {
                    Text(title).font(Typo.title).accessibilityAddTraits(.isHeader)
                    Spacer()
                    SheetCloseButton { dismiss() }
                }
                switch notice {
                case .coach:
                    CoachCard()
                case .invite(let id):
                    if let invite = app.social.invites.first(where: { $0.id == id }) { InviteCard(invite: invite) }
                }
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.vertical, Metrics.space5)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .onChange(of: app.coach.pending.isEmpty) { _, empty in
            if notice == .coach, empty, app.coach.errorMessage == nil { dismiss() }
        }
        // Answered, called off or gone.
        .onChange(of: inviteStatus) { dismiss() }
    }

    private var title: String {
        switch notice {
        case .coach: "Your coach"
        case .invite: "Train together"
        }
    }

    private var inviteStatus: TrainInvite.Status? {
        guard case .invite(let id) = notice else { return nil }
        return app.social.invites.first { $0.id == id }?.status
    }
}

extension View {
    /// The X on a sheet with a title bar whose changes save as you make
    /// them, or that you only read. Sheets with a Save have Cancel instead.
    func closeButton(_ action: @escaping () -> Void) -> some View {
        toolbar {
            ToolbarItem(placement: .primaryAction) {
                Button(action: action) { Image(systemName: "xmark") }
                    .accessibilityLabel("Close")
            }
        }
    }
}

/// The X on sheets you only read.
struct SheetCloseButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "xmark")
                .font(Typo.caption)
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 30, height: 30)
                .background(Palette.fill, in: Circle())
                .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Close")
    }
}
