import DesignSystem
import SwiftUI

struct MainTabView: View {
    @Environment(AppModel.self) private var app
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        TabView {
            NavigationStack { TodayView() }
                .tabItem { Label("Today", systemImage: "sun.max.fill") }
            NavigationStack { PlanView() }
                .tabItem { Label("Plan", systemImage: "calendar") }
            NavigationStack { ProgressTabView() }
                .tabItem { Label("Progress", systemImage: "chart.line.uptrend.xyaxis") }
            NavigationStack { FriendsView() }
                .tabItem { Label("Friends", systemImage: "person.2.fill") }
            NavigationStack { ProfileView() }
                .tabItem { Label("Profile", systemImage: "person.crop.circle") }
        }
        .task { await app.plans.refresh() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { Task { await app.plans.refresh() } }
        }
    }
}

/// Slim bar on every sample screen leading to "Make it mine".
struct SampleBanner: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Palette.orange)
            Text("Sample plan").font(.system(size: 14, weight: .bold))
            Spacer()
            Button("Make it mine") {
                // A guest account is enough to build a plan; sign-in stays optional.
                if app.plans.isAvailable { app.startOwnPlan() } else { app.showSignIn = true }
            }
            .font(.system(size: 14, weight: .heavy))
            .padding(.horizontal, 14)
            .frame(minHeight: 36)
            .background(Palette.orange, in: Capsule())
            .foregroundStyle(Palette.ink)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .foregroundStyle(.white)
        .background(Palette.ink, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Shared screen frame: light ground, sample bar on top, scrolling cards.
struct Screen<Content: View>: View {
    let title: String
    var showsSampleBanner = true
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if showsSampleBanner { SampleBanner() }
                content
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
        }
        .background(Palette.groundLight.ignoresSafeArea())
        .navigationTitle(title)
    }
}
