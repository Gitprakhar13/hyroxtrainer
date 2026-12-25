import AuthenticationServices
#if canImport(_AuthenticationServices_SwiftUI)
import _AuthenticationServices_SwiftUI
#endif
import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// Which way the account sheet opens.
public enum AccountSheetMode: String, Identifiable, Sendable {
    case signUp, signIn
    public var id: String { rawValue }
}

/// Sign Up or Sign In (V4): Apple and Google, and a switch to the other
/// mode. Sign Up comes before the plan questions, so the plan is saved to
/// the account from the start.
struct SignInSheet: View {
    @Environment(AppModel.self) private var app
    @State var mode: AccountSheetMode
    /// Signed in, and the AI agreement hasn't been answered on any phone.
    @State private var askAI = false
    var onDone: () -> Void

    init(mode: AccountSheetMode, onDone: @escaping () -> Void) {
        _mode = State(initialValue: mode)
        self.onDone = onDone
    }

    var body: some View {
        if askAI {
            AIAgreementView(onAnswer: onDone).transition(.opacity)
        } else {
            accountForm
        }
    }

    /// Someone who already answered goes straight on.
    private func signedIn() {
        Task {
            await app.ai.refresh()
            await app.profile.load()
            if app.ai.isAllowed == nil { withAnimation(Motion.smooth) { askAI = true } } else { onDone() }
        }
    }

    private var accountForm: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button(action: onDone) {
                    Image(systemName: "xmark").font(Typo.subheadStrong)
                        .frame(width: 36, height: 36)
                        .background(Palette.fill, in: Circle())
                }
                .foregroundStyle(Palette.textPrimary)
                .accessibilityLabel("Close")
            }
            Spacer()
            VStack(spacing: Metrics.space4) {
                LogoTile(size: 72).popIn()
                Text(mode == .signIn ? "Welcome back" : "Create your account")
                    .font(Typo.largeTitle)
                    .contentTransition(.opacity)
                    .riseIn(delay: 0.1)
                Text(mode == .signIn
                     ? "Sign in to pick up your plan, your progress and your friends."
                     : "Then a few quick questions, and we build a plan around you.")
                    .font(Typo.body).foregroundStyle(Palette.textSecondary)
                    .multilineTextAlignment(.center)
                    .riseIn(delay: 0.16)
            }
            Spacer()
            AccountButtons(intent: mode == .signIn ? .signIn : .signUp, onDone: signedIn)
                .id(mode)
                .riseIn(delay: 0.22)
            Button {
                withAnimation(Motion.smooth) { mode = mode == .signIn ? .signUp : .signIn }
            } label: {
                Text(mode == .signIn ? "New here? " : "Already have an account? ").foregroundStyle(Palette.textSecondary)
                    + Text(mode == .signIn ? "Sign Up" : "Sign In").fontWeight(.semibold)
            }
            .font(Typo.body)
            .foregroundStyle(Palette.accentText)
            .frame(minHeight: 44)
            .padding(.top, Metrics.space2)
            PolicyLinks()
        }
        .padding(Metrics.space5)
        .foregroundStyle(Palette.textPrimary)
        .background(Palette.background.ignoresSafeArea())
    }
}

/// Apple and Google buttons, errors, and the "account already exists" switch.
/// Used by Sign Up, Sign In and "Save your plan".
struct AccountButtons: View {
    enum Intent { case signIn, signUp, save }

    @Environment(AppModel.self) private var app
    @State private var apple = AppleSignInProvider()
    let intent: Intent
    var onDone: () -> Void

    var body: some View {
        @Bindable var auth = app.auth
        VStack(spacing: Metrics.space3) {
            SignInWithAppleButton(intent == .signIn ? .signIn : intent == .signUp ? .signUp : .continue) { request in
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
                HStack(spacing: Metrics.space3) {
                    Text("G").font(Typo.title).foregroundStyle(Palette.accent)
                    Text(intent == .signIn ? "Sign In with Google" : intent == .signUp ? "Sign Up with Google" : "Continue with Google")
                }
            }
            .buttonStyle(.outline)

            if let message = auth.errorMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.danger)
            }
        }
        .disabled(auth.isWorking)
        .overlay { if auth.isWorking { ProgressView() } }
        .alert(
            "You already have an account",
            // The buttons decide; closing the alert alone must not cancel,
            // or "Switch to It" loses the credential before it runs.
            isPresented: Binding(get: { auth.pendingSwitch != nil }, set: { _ in })
        ) {
            Button("Switch to It") {
                let credential = auth.pendingSwitch
                Task { await switchAccount(credential) }
            }
            Button("Stay as Guest", role: .cancel) { auth.cancelSwitch() }
        } message: {
            Text("That \(auth.pendingSwitch?.provider.label ?? "") account already has a HyroxTrainer account. Switch to it? Your guest plan and workouts don't move over, and they're deleted after 30 days.")
        }
    }

    private func finish(_ credential: IDTokenCredential) async {
        // Coming from Sign In, or a guest with no plan: nothing to keep, so
        // an existing account is signed in to without the switch prompt.
        let guestHasWork = intent != .signIn && app.plans.activePlan != nil
        await app.auth.complete(with: credential, guestHasWork: guestHasWork)
        if case .signedIn = app.auth.state, app.auth.pendingSwitch == nil {
            onDone()
        }
    }

    private func switchAccount(_ credential: IDTokenCredential?) async {
        await app.auth.confirmSwitch(credential)
        if case .signedIn = app.auth.state { onDone() }
    }
}
