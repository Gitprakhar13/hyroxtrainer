import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

struct MainTabView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase
    /// Launch fires both the task and the scene turning active: refresh once.
    @State private var lastRefresh: Date?

    var body: some View {
        @Bindable var app = app
        TabView(selection: $app.tab) {
            NavigationStack { TodayView() }
                .planBuildBar()
                .screenColor(.today)
                .tabItem { Label { Text("Today") } icon: { Glyph.today.tabImage } }
                .tag(AppTab.today)
            NavigationStack { PlanView() }
                .planBuildBar()
                .screenColor(.plan)
                .tabItem { Label { Text("Plan") } icon: { Glyph.plan.tabImage } }
                .tag(AppTab.plan)
            NavigationStack { ProgressTabView() }
                .planBuildBar()
                .screenColor(.progress)
                .tabItem { Label { Text("Progress") } icon: { Glyph.progress.tabImage } }
                .tag(AppTab.progress)
            NavigationStack { FriendsView() }
                .planBuildBar()
                .screenColor(.friends)
                .tabItem { Label { Text("Friends") } icon: { Glyph.friends.tabImage } }
                .tag(AppTab.friends)
            NavigationStack { ProfileView() }
                .planBuildBar()
                .screenColor(.profile)
                .tabItem { Label { Text("Profile") } icon: { Glyph.profile.tabImage } }
                .tag(AppTab.profile)
        }
        .animation(Motion.smooth, value: app.plans.isBuildUnderWay)
        .tint(app.tab.color.text)
        // The coach's health data terms, from Today or Profile.
        .sheet(isPresented: Bindable(app.coach).showConsent) { CoachConsentSheet() }
        // Google's AI: asked once of people who already have a plan.
        .sheet(isPresented: Bindable(app.ai).showQuestion) { AIConsentSheet() }
        // Fresh plan, today and history on launch and every time the app comes back.
        .task { await refreshAll() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshAll() } }
        }
        // Workout reminders follow the plan: rescheduled whenever a session
        // is logged, moved or skipped, the plan changes, or settings change.
        .task(id: app.reminders.signature) { await app.reminders.reschedule() }
        // The Watch follows the plan too.
        .onChange(of: app.watch.schedule, initial: true) { app.watch.sendSchedule() }
    }

    private func refreshAll() async {
        // A plan that was building when the app was closed.
        app.plans.resumeBuild()
        if let lastRefresh, Date.now.timeIntervalSince(lastRefresh) < 60 { return }
        lastRefresh = .now
        await app.plans.refresh()
        await app.watch.logReceived()
        app.watch.sendSchedule()
        if app.plans.hasOwnPlan {
            await app.health.logMatchedWorkouts(app.plans)
            await app.plans.refreshHistory()
        }
        await app.health.refresh()
        await app.coach.refresh()
        await app.ai.refresh()
        if !app.coach.showConsent, !app.showIntake, app.accountSheet == nil {
            app.ai.askIfNeeded(hasPlan: app.plans.hasOwnPlan)
        }
        if case .signedIn = app.auth.state { await app.social.refresh() }
        // A new day since the last open: the next 7 days move on by one.
        await app.reminders.reschedule()
    }
}

/// "Make It Mine" on every sample screen: builds the person's own plan.
struct MakeItMineButton: View {
    @Environment(AppModel.self) private var app
    @Environment(\.screenColor) private var screen
    var compact = true

    var body: some View {
        Button("Make It Mine") {
            // Signs up first (Apple or Google) when needed, then the questions.
            app.startOwnPlan()
        }
        .font(Typo.subheadStrong)
        .padding(.horizontal, compact ? Metrics.space4 : Metrics.space2)
        .frame(minHeight: compact ? 32 : 44)
        .foregroundStyle(compact ? screen.onTopLabel : screen.text)
        .background(compact ? screen.onTop : .clear, in: Capsule())
    }
}

/// The frame of every tab: a top in the tab's colour, edge to edge, and the
/// page below it in ink and grey.
struct Screen<Top: View, Content: View, Trailing: View>: View {
    let title: String
    /// Only the line above the title, for a top that has its own headline.
    let compact: Bool
    var eyebrow: String? = nil
    @ViewBuilder var trailing: Trailing
    /// More in the colour, under the title: the week, the big number.
    @ViewBuilder var top: Top
    @ViewBuilder var content: Content
    @Environment(\.screenColor) private var screen

    init(title: String, compact: Bool = false, eyebrow: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder top: () -> Top = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.compact = compact
        self.eyebrow = eyebrow
        self.trailing = trailing()
        self.top = top()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                VStack(alignment: .leading, spacing: Metrics.space2) {
                    if compact {
                        HStack(spacing: Metrics.space2) {
                            Text(eyebrow ?? title).font(Typo.subhead).monospacedDigit()
                                .lineLimit(1).minimumScaleFactor(0.8)
                                .accessibilityLabel([title, eyebrow].compactMap { $0 }.joined(separator: ". "))
                                .accessibilityAddTraits(.isHeader)
                            Spacer(minLength: 0)
                            trailing
                        }
                        .frame(minHeight: Metrics.space8)
                    } else {
                        ScreenHeader(title, eyebrow: eyebrow) { trailing }
                    }
                    top
                }
                .colorTop(screen)
                VStack(alignment: .leading, spacing: Metrics.cardSpacing) {
                    content
                }
                .padding(.horizontal, Metrics.gutter)
                .padding(.top, Metrics.space4)
                .padding(.bottom, Metrics.space8)
            }
        }
        // Scrolled content passes under the colour, not the clock.
        .safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(screen.top, ignoresSafeAreaEdges: .top)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .toolbarHiddenIfAvailable()
    }
}

/// A round button: see-through at the end of a tab's title, tinted on the page.
struct HeaderIcon: View {
    let symbol: String
    var onTop = true
    @Environment(\.screenColor) private var screen

    init(_ symbol: String, onTop: Bool = true) {
        self.symbol = symbol
        self.onTop = onTop
    }

    var body: some View {
        Image(systemName: symbol)
            .font(Typo.subheadStrong)
            .frame(width: 32, height: 32)
            .foregroundStyle(onTop ? screen.onTop : screen.text)
            .background(onTop ? screen.onTopFill : screen.tint, in: Circle())
            .frame(width: Metrics.hitTarget, height: Metrics.hitTarget)
            .contentShape(Rectangle())
    }
}

extension View {
    /// The bar of a page pushed from a tab: the tab's blend runs behind it, so
    /// it joins the top below without a seam.
    @ViewBuilder
    func colorBar(_ color: ScreenColor, title: String) -> some View {
        #if os(iOS)
        safeAreaInset(edge: .top, spacing: 0) {
            Color.clear.frame(height: 0).background(color.top, ignoresSafeAreaEdges: .top)
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(title).font(Typo.headline).foregroundStyle(color.onTop).lineLimit(1)
            }
        }
        .toolbarBackground(Color.clear, for: .navigationBar)
        .toolbarBackground(.visible, for: .navigationBar)
        .toolbarColorScheme(color.isDeep ? .dark : .light, for: .navigationBar)
        #else
        self
        #endif
    }

    /// The large titles live in the content (V4), so the bar stays out of the way.
    @ViewBuilder
    func toolbarHiddenIfAvailable() -> some View {
        #if os(iOS)
        toolbar(.hidden, for: .navigationBar)
        #else
        self
        #endif
    }
}

/// Section title with a quiet detail on the right ("This week · 2 of 5 done").
struct SectionTitle: View {
    let title: String
    var detail: String? = nil

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(Typo.title).accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail { Text(detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary) }
        }
        .padding(.top, Metrics.space1)
    }
}

public enum AppTab: Hashable, Sendable {
    case today, plan, progress, friends, profile

    /// Dark on the light blends, white on blue and violet.
    var clock: ClockStyle { self == .plan || self == .profile ? .white : .ink }

    var color: ScreenColor {
        switch self {
        case .today: .today
        case .plan: .plan
        case .progress: .progress
        case .friends: .friends
        case .profile: .profile
        }
    }
}

/// The person's own avatar: the account photo they picked or made, else
/// their playful drawn avatar (what friends see), else the Google photo,
/// else initials on a tinted circle.
struct UserAvatar: View {
    let user: AuthUser?
    var size: CGFloat = 36
    var onGradient = false
    /// The account photo the person picked; wins over everything else.
    var photo: Data? = nil
    /// Their avatar seed from the server (AvatarArt).
    var seed: Int? = nil

    var body: some View {
        ZStack {
            Circle().fill(onGradient ? Color.white : Palette.blueTint)
            Text(user?.initials ?? "G")
                .font(.system(size: size * 0.36, weight: .bold)) // fixed art: scales with the avatar
                .foregroundStyle(Palette.accentText)
            if let photo, let image = Image(photoData: photo) {
                image.resizable().scaledToFill().transition(.opacity)
            } else if let seed {
                PlayfulAvatar(art: AvatarArt(seed: seed), size: size)
                    .id(seed)
                    .transition(.scale(scale: 0.6).combined(with: .opacity))
            } else if let url = user?.avatarURL {
                AsyncImage(url: url) { phase in
                    if case .success(let image) = phase {
                        image.resizable().scaledToFill().transition(.opacity)
                    }
                }
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().stroke(onGradient ? Color.white.opacity(0.6) : Palette.separator.opacity(0.6), lineWidth: 1))
        .animation(Motion.snappy, value: seed)
        .accessibilityHidden(true)
    }
}

/// Top-right avatar on Today: opens Profile.
struct ProfileAvatarButton: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        Button { app.tab = .profile } label: { UserAvatar(user: app.auth.state.user, size: 32, photo: app.profile.photo, seed: app.profile.me?.avatarSeed) }
            .buttonStyle(.plain)
            .frame(minWidth: 44, minHeight: 44)
            .accessibilityLabel("Profile")
    }
}
