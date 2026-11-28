import AuthenticationServices
#if canImport(_AuthenticationServices_SwiftUI)
import _AuthenticationServices_SwiftUI
#endif
import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// Sign In from Welcome or Profile (V4): "Welcome back", Apple, Google,
/// and a way to sign up instead.
struct SignInSheet: View {
    @Environment(AppModel.self) private var app
    var onDone: () -> Void
    var onSignUp: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: onDone) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(Palette.fill, in: Circle())
                }
                .foregroundStyle(Palette.textPrimary)
                .accessibilityLabel("Close")
            }
            Spacer()
            VStack(spacing: 14) {
                LogoTile(size: 72).popIn()
                Text("Welcome back").font(Typo.title).riseIn(delay: 0.1)
                Text("Sign in to pick up your plan, your progress and your friends.")
                    .font(Typo.body).foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .riseIn(delay: 0.16)
            }
            Spacer()
            AccountButtons(intent: .signIn, onDone: onDone).riseIn(delay: 0.22)
            if let onSignUp {
                Button(action: onSignUp) {
                    Text("New here? ").foregroundStyle(Palette.textSecondary) + Text("Sign Up").fontWeight(.semibold)
                }
                .font(Typo.body)
                .foregroundStyle(Palette.accentText)
                .frame(minHeight: 44)
                .padding(.top, 6)
            }
        }
        .padding(20)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
    }
}

/// Apple and Google buttons, errors, and the "account already exists" switch.
/// Used by Sign In and by "Save your plan" after Sign Up.
struct AccountButtons: View {
    enum Intent { case signIn, save }

    @Environment(AppModel.self) private var app
    @State private var apple = AppleSignInProvider()
    let intent: Intent
    var onDone: () -> Void

    var body: some View {
        @Bindable var auth = app.auth
        VStack(spacing: 10) {
            SignInWithAppleButton(intent == .signIn ? .signIn : .continue) { request in
                apple.prepare(request)
            } onCompletion: { result in
                switch apple.credential(from: result) {
                case .success(let credential): Task { await finish(credential) }
                case .failure(let failure): app.auth.report(failure)
                }
            }
            .signInWithAppleButtonStyle(.black)
            .frame(height: Metrics.buttonHeight)
            .clipShape(Capsule())

            Button {
                Task {
                    switch await GoogleSignInProvider.signIn(clientID: app.config?.googleClientID) {
                    case .success(let credential): await finish(credential)
                    case .failure(let failure): app.auth.report(failure)
                    }
                }
            } label: {
                HStack(spacing: 10) {
                    Text("G").font(.system(size: 20, weight: .black)).foregroundStyle(Palette.accent)
                    Text(intent == .signIn ? "Sign In with Google" : "Continue with Google")
                }
            }
            .buttonStyle(.outline)

            if let message = auth.errorMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.warning)
            }
        }
        .disabled(auth.isWorking)
        .overlay { if auth.isWorking { ProgressView() } }
        .alert(
            "You already have an account",
            isPresented: Binding(get: { auth.pendingSwitch != nil }, set: { if !$0 { auth.cancelSwitch() } })
        ) {
            Button("Switch to It") { Task { await switchAccount() } }
            Button("Stay as Guest", role: .cancel) { auth.cancelSwitch() }
        } message: {
            Text("That \(auth.pendingSwitch?.provider.label ?? "") account already has a HyroxTrainer account. Switch to it? Your guest plan is kept for 30 days in case you change your mind.")
        }
    }

    private func finish(_ credential: IDTokenCredential) async {
        await app.auth.complete(with: credential)
        if case .signedIn = app.auth.state, app.auth.pendingSwitch == nil {
            onDone()
        }
    }

    private func switchAccount() async {
        await app.auth.confirmSwitch()
        if case .signedIn = app.auth.state { onDone() }
    }
}
