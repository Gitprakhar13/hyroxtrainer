import DesignSystem
import SwiftUI

struct MainTabView: View {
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
    }
}

/// Slim bar on every sample screen leading to "Make it mine".
struct SampleBanner: View {
    @Environment(AppModel.self) private var app
    @State private var showNextStep = false

    var body: some View {
        let isSignedIn: Bool = {
            if case .signedIn = app.auth.state { return true }
            return false
        }()
        HStack(spacing: 10) {
            Image(systemName: "sparkles").foregroundStyle(Palette.orange)
            Text("Sample plan").font(.system(size: 14, weight: .bold))
            Spacer()
            Button(isSignedIn ? "Build my plan" : "Make it mine") {
                if isSignedIn { showNextStep = true } else { app.showSignIn = true }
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
        .alert("Your own plan is next", isPresented: $showNextStep) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("The three quick steps that build your plan arrive in the next build.")
        }
    }
}

/// Shared screen frame: light ground, sample bar on top, scrolling cards.
struct Screen<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                SampleBanner()
                content
            }
            .padding(.horizontal, Metrics.gutter)
            .padding(.bottom, 24)
        }
        .background(Palette.groundLight.ignoresSafeArea())
        .navigationTitle(title)
    }
}
