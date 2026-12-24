import AuthenticationServices
#if canImport(_AuthenticationServices_SwiftUI)
import _AuthenticationServices_SwiftUI
#endif
import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// Profile (V4): who you are and your training so far on the hero card, then
/// one list of settings, with Delete Account by itself at the very end.
struct ProfileView: View {
    @Environment(AppModel.self) private var app
    /// Off sends RootView back to Welcome (for guests and after Sign Out).
    @AppStorage("hasSeenWelcome") private var hasSeenWelcome = false
    @AppStorage(Appearance.storageKey) private var appearance = Appearance.system
    @State private var editing = false
    @Environment(\.authorizationController) private var authorizationController
    @State private var confirmDelete = false
    @State private var confirmSignOut = false
    /// Apple's sheet was closed while deleting: ask before going on without it.
    @State private var confirmWithoutApple = false
    @State private var confirmUnsent = false
    @State private var privacy = false
    @State private var remindersOpen = false
    @State private var fiveKOpen = false

    var body: some View {
        Screen(title: "Profile") {
            EmptyView()
        } content: {
            hero.riseIn()
            account.riseIn(delay: 0.16)
            if let problem = app.configProblem {
                Card(background: Palette.dangerTint) {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(Typo.caption).foregroundStyle(Palette.danger)
                }
            }
            Text("Version \(Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")")
                .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
            // Away from Sign Out, so one is never tapped for the other. Guests
            // have it too: their plan and workouts are on the server.
            if app.auth.state.user != nil {
                VStack(spacing: Metrics.space1) { deleteButton(isGuest ? "Delete My Data" : "Delete Account") }
                    .padding(.top, Metrics.space8)
            }
        }
        .sheet(isPresented: $editing) { EditProfileSheet() }
        .sheet(isPresented: $privacy) { PrivacySheet() }
        .sheet(isPresented: $remindersOpen) { RemindersSheet() }
        .sheet(isPresented: $fiveKOpen) { FiveKSheet(current: app.plans.activePlan?.benchmarks?.fiveKmS) }
        .task(id: app.auth.state.user?.id) {
            if case .signedIn = app.auth.state, app.profile.me == nil { await app.profile.load() }
        }
    }

    // MARK: Hero

    private var hero: some View {
        let user = app.auth.state.user
        let plan = app.plans.activePlan
        let sample = app.sample
        // Without a plan of their own, show the sample's numbers like the other tabs.
        let weeksIn = plan.map { $0.week(for: .today)?.number.description ?? "–" } ?? "\(sample.currentWeek)"
        let done = plan == nil ? sample.thisWeek.filter(\.done).count + (sample.currentWeek - 1) * 5
                               : app.plans.history.filter { $0.status != .skipped }.count
        let predicted = plan == nil ? RaceTime.format(sample.predictedSeconds) : plan?.prediction.map { RaceTime.format($0.totalSeconds) } ?? "–"
        return HeroCard {
            VStack(alignment: .leading, spacing: Metrics.space4) {
                HStack(spacing: Metrics.space4) {
                    UserAvatar(user: user, size: 62, onGradient: true, photo: app.profile.photo, seed: app.profile.me?.avatarSeed)
                        .popIn(delay: 0.08)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(displayName(user)).font(Typo.title)
                        Text(statusLine(user, plan: plan)).font(Typo.subhead).foregroundStyle(Palette.onHeroSecondary)
                    }
                    Spacer(minLength: 0)
                }
                HStack(spacing: Metrics.space2) {
                    stat(weeksIn, weeksIn == "1" ? "week in" : "weeks in", delay: 0.2)
                    stat("\(done)", done == 1 ? "session" : "sessions", delay: 0.26)
                    stat(predicted, "predicted", delay: 0.32)
                }
            }
        }
    }

    private func stat(_ value: String, _ label: String, delay: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(value).font(Typo.headline).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
            Text(label).font(Typo.caption).lineLimit(1).minimumScaleFactor(0.8).foregroundStyle(Palette.onHeroSecondary)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(Metrics.space3)
        .background(Palette.onHeroFill, in: RoundedRectangle(cornerRadius: Metrics.tileRadius, style: .continuous))
        .popIn(delay: delay)
    }

    // MARK: 5 km time

    /// Sets the paces and the race prediction, so only with a plan.
    @ViewBuilder
    private var fiveKRow: some View {
        if let plan = app.plans.activePlan {
            Button { fiveKOpen = true } label: {
                row("Recent 5 km time", value: plan.benchmarks?.fiveKmS.map { Pace.format($0) } ?? "Add",
                    symbol: "stopwatch", color: Palette.teal, chevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Sets the 5 km time your race prediction uses")
        }
    }

    // MARK: Apple Health

    @ViewBuilder
    private var healthRow: some View {
        switch app.health.state {
        case .unavailable:
            EmptyView()
        case .notConnected:
            Button { Task { await app.health.connect() } } label: {
                row("Connect Apple Health", value: nil, symbol: "heart.fill", color: Palette.health, chevron: true)
            }
            .buttonStyle(.plain)
        default:
            row("Apple Health", value: "Connected", symbol: "heart.fill", color: Palette.health)
                .accessibilityHint("Change what HyroxTrainer reads in the Health app, under Sharing")
        }
    }

    // MARK: Coach

    /// On: the daily health summary goes to the coach. Off revokes it.
    @ViewBuilder
    private var coachRow: some View {
        if app.plans.isAvailable, app.health.isConnected || app.coach.isSharing || app.coach.isStopping || app.coach.termsChanged {
            Toggle(isOn: Binding(
                get: { app.coach.isSharing },
                set: { on in
                    if on { app.coach.showConsent = true } else { Task { await app.coach.stopSharing() } }
                }
            )) {
                HStack(spacing: Metrics.space3) {
                    Image(systemName: "figure.run.circle.fill").font(Typo.subheadStrong).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Palette.accent, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Coach data sharing").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                        Text(coachCaption)
                            .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            .tint(Palette.accent)
            .padding(.horizontal, Metrics.space3)
            .frame(minHeight: 52)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        }
    }

    private var coachCaption: String {
        if app.coach.isStopping { return "Stopped. Sent summaries are deleted once you're online." }
        if app.coach.termsChanged { return "Paused: the terms changed. Turn on to read them." }
        return "Daily summary from Apple Health"
    }

    // MARK: AI

    /// On: Google Gemini writes and reviews the plan. Off: our own rules do.
    @ViewBuilder
    private var aiRow: some View {
        if app.plans.isAvailable, app.auth.state.user != nil {
            Toggle(isOn: Binding(
                get: { app.ai.isAllowed == true },
                set: { on in
                    if on { app.ai.showQuestion = true } else { Task { await app.ai.decline() } }
                }
            )) {
                HStack(spacing: Metrics.space3) {
                    Image(systemName: "sparkles").font(Typo.subheadStrong).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Palette.teal, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AI coach").font(Typo.headline).foregroundStyle(Palette.textPrimary)
                        Text(aiCaption).font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
            }
            .tint(Palette.accent)
            .padding(.horizontal, Metrics.space3)
            .frame(minHeight: 52)
            .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
            .accessibilityIdentifier("aiRow")
        }
    }

    private var aiCaption: String {
        if app.ai.isTurningOff { return "Turns off as soon as you're online." }
        return app.ai.isAllowed == true ? "Google Gemini writes and reviews your plan" : "Off. Our training rules build your plan"
    }

    // MARK: Reminders

    /// Workout reminders: the plan for today, check-ins and the weekly note.
    @ViewBuilder
    private var remindersRow: some View {
        if app.reminders.isAvailable, app.plans.hasOwnPlan {
            let r = app.reminders
            let value = r.isAllowed == false ? "Off in Settings" : r.settings.isOn ? r.settings.timeLabel : "Off"
            Button { remindersOpen = true } label: {
                row("Reminders", value: value, symbol: "bell.badge.fill", color: Palette.teal, chevron: true)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("remindersRow")
        }
    }

    // MARK: Appearance

    private var appearanceRow: some View {
        HStack(spacing: Metrics.space3) {
            Image(systemName: "circle.lefthalf.filled").font(Typo.subheadStrong).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(Palette.sim, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
            Text("Appearance").font(Typo.headline).foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { Text($0.label).tag($0) }
            }
            .pickerStyle(.menu)
            .labelsHidden()
            .fixedSize()
        }
        .padding(.horizontal, Metrics.space3)
        .frame(minHeight: 52)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
    }

    // MARK: Account

    @ViewBuilder
    private var account: some View {
        VStack(spacing: Metrics.rowSpacing) {
            fiveKRow
            healthRow
            coachRow
            aiRow
            remindersRow
            appearanceRow
            switch app.auth.state {
            case .starting:
                row("Account", value: "Loading", symbol: "person.fill", color: Palette.rest)
            case .noAccount, .guest:
                row("Account", value: "Guest on this phone", symbol: "person.fill", color: Palette.rest)
                Button("Sign Up") { app.startOwnPlan() }
                    .buttonStyle(.primary)
                Button { app.accountSheet = .signIn } label: {
                    row("I already have an account", value: "Sign In", symbol: "person.badge.key.fill", color: Palette.accent, chevron: true)
                }
                .buttonStyle(.plain)
                Button { hasSeenWelcome = false } label: {
                    Text("Back to Welcome").font(Typo.headline).foregroundStyle(Palette.accentText).frame(maxWidth: .infinity, minHeight: 44)
                }
            case .signedIn(let user):
                if app.profile.isAvailable {
                    Button { editing = true } label: {
                        row("Edit Profile", value: app.profile.me?.username.map { "@\($0)" }, symbol: "person.crop.circle",
                            color: Palette.teal, chevron: true)
                    }
                    .buttonStyle(.plain)
                    Button { privacy = true } label: {
                        row("Privacy", value: app.profile.isPrivate ? "Private" : "Public", symbol: "lock.shield.fill",
                            color: Palette.stationsKind, chevron: true)
                    }
                    .buttonStyle(.plain)
                }
                row("Signed in with", value: user.providers.map(\.label).joined(separator: ", "), symbol: "person.fill", color: Palette.accent)
                if let email = user.email {
                    row("Email", value: email, symbol: "lock.fill", color: Palette.rest)
                        .accessibilityHint("Email comes from your sign-in provider and can't be changed")
                }
                Button("Sign Out") { confirmSignOut = true }
                    .buttonStyle(.outline)
                    .padding(.top, Metrics.space2)
            }
            YourDataRows()
        }
        .confirmationDialog("Sign out of HyroxTrainer?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign Out") {
                Task {
                    if await app.signOut() { hasSeenWelcome = false } else { confirmUnsent = true }
                }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your plans and workouts stay in your account for when you sign in again.")
        }
        .confirmationDialog(unsentTitle, isPresented: $confirmUnsent, titleVisibility: .visible) {
            Button("Sign Out and Lose Them", role: .destructive) {
                Task {
                    await app.signOut(discardingUnsent: true)
                    hasSeenWelcome = false
                }
            }
            Button("Stay Signed In", role: .cancel) {}
        } message: {
            Text("They're saved only on this phone. Connect to the internet and try again to keep them.")
        }
        .confirmationDialog(isGuest ? "Delete your data?" : "Delete your account?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(isGuest ? "Delete My Data" : "Delete Account", role: .destructive) { Task { await deleteEverything() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text(deleteMessage)
        }
        .confirmationDialog("Delete without Apple?", isPresented: $confirmWithoutApple, titleVisibility: .visible) {
            Button("Delete Account", role: .destructive) { Task { await delete(appleCode: nil) } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Your account and data are deleted, but HyroxTrainer stays in your Apple Account's list of apps. You can remove it there yourself, in Settings.")
        }
    }

    // MARK: Delete

    private var isGuest: Bool { app.auth.state.user?.isGuest == true }

    @ViewBuilder
    private func deleteButton(_ title: String) -> some View {
        if app.profile.isAvailable {
            Button(role: .destructive) { confirmDelete = true } label: {
                Label(title, systemImage: "trash").font(Typo.subheadStrong).foregroundStyle(Palette.danger)
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(app.profile.isWorking)
            .overlay { if app.profile.isWorking && !editing { ProgressView() } }
            if let message = app.profile.errorMessage, !editing {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(Typo.caption).foregroundStyle(Palette.danger)
            }
        }
    }

    /// Apple asks apps to end Sign in with Apple when an account is deleted.
    private var disconnectsApple: Bool {
        app.profile.me?.appleRevocation == true && app.auth.state.user?.providers.contains(.apple) == true
    }

    private var deleteMessage: String {
        if isGuest {
            return "This deletes your plans, workouts and answers from HyroxTrainer right away. It can't be undone. Data in Apple Health stays on your phone."
        }
        let apple = disconnectsApple ? " Apple will ask you to sign in once more to disconnect it." : ""
        return "This deletes your account, plans, workouts, health answers, photo, follows and reactions from HyroxTrainer right away. It can't be undone.\(apple) Data in Apple Health stays on your phone."
    }

    private func deleteEverything() async {
        guard disconnectsApple else { return await delete(appleCode: nil) }
        do {
            let result = try await authorizationController.performRequest(ASAuthorizationAppleIDProvider().createRequest())
            var code: String?
            if case .appleID(let credential) = result {
                code = credential.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }
            }
            await delete(appleCode: code)
        } catch let error as ASAuthorizationError where error.code == .canceled {
            confirmWithoutApple = true
        } catch {
            // Apple's sheet isn't working: that must not block the deletion.
            await delete(appleCode: nil)
        }
    }

    private func delete(appleCode: String?) async {
        if await app.deleteAccount(appleCode: appleCode) { hasSeenWelcome = false }
    }

    private var unsentTitle: String {
        let n = app.plans.pendingLogs.count
        return n == 1 ? "1 workout hasn't synced yet" : "\(n) workouts haven't synced yet"
    }

    private func row(_ title: String, value: String?, symbol: String, color: Color, chevron: Bool = false) -> some View {
        HStack(spacing: Metrics.space3) {
            Image(systemName: symbol).font(Typo.subheadStrong).foregroundStyle(.white)
                .frame(width: 34, height: 34).background(color, in: RoundedRectangle(cornerRadius: Metrics.iconRadius, style: .continuous))
            Text(title).font(Typo.headline).foregroundStyle(Palette.textPrimary)
            Spacer(minLength: 8)
            if let value {
                Text(value).font(Typo.subhead).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
            }
            if chevron {
                Image(systemName: "chevron.right").font(Typo.caption).foregroundStyle(Palette.separator)
            }
        }
        .padding(.horizontal, Metrics.space3)
        .frame(minHeight: 52)
        .background(Palette.card, in: RoundedRectangle(cornerRadius: Metrics.rowRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Helpers

    private func displayName(_ user: AuthUser?) -> String {
        guard let user, !user.isGuest else { return "Guest athlete" }
        if let name = app.profile.displayName { return name }
        if let name = user.name { return name }
        return user.email.map { String($0.split(separator: "@").first ?? "") } ?? "Athlete"
    }

    private func statusLine(_ user: AuthUser?, plan: PlanTree?) -> String {
        let tier = plan.map { $0.tier == "finisher" ? "Finisher" : "Racer" } ?? "Sample plan"
        let who = (user?.isGuest ?? true) ? "Guest" : user?.providers.first?.label ?? "Signed in"
        return "\(who) · \(tier)"
    }
}
