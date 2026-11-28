import DesignSystem
import SwiftUI

struct MainTabView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "clock.fill") }
            NavigationStack { PlanView() }
                .tabItem { Label("Plan", systemImage: "calendar") }
            NavigationStack { ProgressTabView() }
                .tabItem { Label("Progress", systemImage: "chart.bar.fill") }
            NavigationStack { FriendsView() }
                .tabItem { Label("Friends", systemImage: "person.2.fill") }
            NavigationStack { ProfileView() }
                .tabItem { Label("Profile", systemImage: "person.crop.circle.fill") }
        }
        .tint(Palette.accent)
        // Fresh plan, today and history on launch and every time the app comes back.
        .task { await refreshAll() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await refreshAll() } }
        }
    }

    private func refreshAll() async {
        await app.plans.refresh()
        if app.plans.hasOwnPlan { await app.plans.refreshHistory() }
    }
}

/// "Make It Mine" on every sample screen: builds the person's own plan.
struct MakeItMineButton: View {
    @Environment(AppModel.self) private var app
    var compact = true

    var body: some View {
        Button("Make It Mine") {
            // A guest account is enough to build a plan; sign-in stays optional.
            if app.plans.isAvailable { app.startOwnPlan() } else { app.showSignIn = true }
        }
        .font(compact ? .system(.subheadline, weight: .semibold) : .system(.subheadline, weight: .semibold))
        .padding(.horizontal, compact ? 14 : 8)
        .frame(minHeight: compact ? 32 : 44)
        .foregroundStyle(compact ? Palette.onAccent : Palette.accentText)
        .background(compact ? Palette.accent : .clear, in: Capsule())
    }
}

/// Shared screen frame (V4): large title with a line above it, a light
/// ground, and content cards that rise in.
struct Screen<Content: View, Trailing: View>: View {
    let title: String
    var eyebrow: String? = nil
    @ViewBuilder var trailing: Trailing
    @ViewBuilder var content: Content

    init(title: String, eyebrow: String? = nil,
         @ViewBuilder trailing: () -> Trailing = { EmptyView() },
         @ViewBuilder content: () -> Content) {
        self.title = title
        self.eyebrow = eyebrow
        self.trailing = trailing()
        self.content = content()
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                ScreenHeader(title, eyebrow: eyebrow) { trailing }
                content
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
        }
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
        .toolbarHiddenIfAvailable()
    }
}

extension View {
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
            Text(title).font(Typo.title3).accessibilityAddTraits(.isHeader)
            Spacer()
            if let detail { Text(detail).font(Typo.subhead).foregroundStyle(Palette.textSecondary) }
        }
        .padding(.horizontal, 4)
        .padding(.top, 4)
    }
}
