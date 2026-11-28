import AuthKit
import DesignSystem
import SwiftUI

struct ProfileView: View {
    @Environment(AppModel.self) private var app

    var body: some View {
        List {
            Section("Account") {
                switch app.auth.state {
                case .starting:
                    HStack(spacing: 8) {
                        ProgressView()
                        Text("Loading")
                    }
                case .noAccount:
                    Text("Not signed in")
                    signInButton
                case .guest:
                    LabeledContent("Status", value: "Guest")
                    Text("Your guest plan is saved to this device. Sign in to keep it everywhere and add friends.")
                        .font(Typo.caption).foregroundStyle(Palette.textSecondary)
                    signInButton
                case .signedIn(let user):
                    LabeledContent("Signed in with", value: user.providers.map(\.label).joined(separator: ", "))
                    if let email = user.email {
                        LabeledContent {
                            Label(email, systemImage: "lock.fill").labelStyle(TrailingIconLabelStyle())
                        } label: {
                            Text("Email")
                        }
                        .accessibilityHint("Email comes from your sign-in provider and can't be changed")
                    }
                    Button("Sign out", role: .destructive) {
                        Task { await app.auth.signOut() }
                    }
                }
            }

            if let problem = app.configProblem {
                Section("Developer") {
                    Label(problem, systemImage: "exclamationmark.triangle.fill")
                        .font(Typo.caption)
                }
            }

            Section {
                LabeledContent("Version", value: Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "dev")
            }
        }
        .navigationTitle("Profile")
    }

    private var signInButton: some View {
        Button("Sign in with Apple or Google") { app.showSignIn = true }
            .fontWeight(.bold)
    }
}
