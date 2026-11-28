import AuthenticationServices
#if canImport(_AuthenticationServices_SwiftUI)
import _AuthenticationServices_SwiftUI
#endif
import AuthKit
import DesignSystem
import HyroxCore
import SwiftUI

/// "Make this plan yours": Apple, Google or guest (screens V2, sign-in).
struct SignInSheet: View {
    @Environment(AppModel.self) private var app
    @State private var apple = AppleSignInProvider()
    var onDone: () -> Void

    var body: some View {
        @Bindable var auth = app.auth
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                Image(systemName: "flag.fill")
                    .font(.system(size: 26, weight: .bold))
                    .foregroundStyle(Palette.ink)
                    .frame(width: 56, height: 56)
                    .background(Palette.orange, in: RoundedRectangle(cornerRadius: 18))
                Spacer()
                Button(action: onDone) {
                    Image(systemName: "xmark").font(.system(size: 15, weight: .bold))
                        .frame(width: 36, height: 36)
                        .background(Palette.surfaceMuted, in: Circle())
                }
                .foregroundStyle(Palette.ink)
                .accessibilityLabel("Close")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("Make this plan yours").font(Typo.title)
                Text("Sign in to keep your plan on every device and train with friends. We tune the sessions, paces and weights to you.")
                    .font(Typo.body).foregroundStyle(Palette.textSecondary)
            }

            Spacer(minLength: 0)

            VStack(spacing: 10) {
                SignInWithAppleButton(.continue) { request in
                    apple.prepare(request)
                } onCompletion: { result in
                    switch apple.credential(from: result) {
                    case .success(let credential): Task { await finish(credential) }
                    case .failure(let failure): app.auth.report(failure)
                    }
                }
                .signInWithAppleButtonStyle(.black)
                .frame(height: Metrics.buttonHeight)
                .clipShape(RoundedRectangle(cornerRadius: Metrics.buttonRadius, style: .continuous))

                Button {
                    Task {
                        switch await GoogleSignInProvider.signIn(clientID: app.config?.googleClientID) {
                        case .success(let credential): await finish(credential)
                        case .failure(let failure): app.auth.report(failure)
                        }
                    }
                } label: {
                    HStack(spacing: 10) {
                        Text("G").font(.system(size: 20, weight: .black)).foregroundStyle(Palette.blue)
                        Text("Continue with Google")
                    }
                }
                .buttonStyle(.outline)

                Button("Try as a guest") {
                    Task {
                        await app.auth.ensureGuest()
                        onDone()
                    }
                }
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(Palette.ink)
                .frame(maxWidth: .infinity, minHeight: 44)
            }
            .disabled(auth.isWorking)
            .overlay { if auth.isWorking { ProgressView() } }

            if let message = auth.errorMessage {
                Label(message, systemImage: "exclamationmark.circle.fill")
                    .font(Typo.caption)
                    .foregroundStyle(Palette.orangeDeep)
            }

            Text("Guest plans stay on this phone. Sign in any time to keep them and add friends.")
                .font(.system(size: 12))
                .foregroundStyle(Palette.textSecondary)
                .frame(maxWidth: .infinity)
                .multilineTextAlignment(.center)
        }
        .padding(20)
        .alert(
            "You already have an account",
            isPresented: Binding(get: { auth.pendingSwitch != nil }, set: { if !$0 { auth.cancelSwitch() } })
        ) {
            Button("Switch to it") { Task { await switchAccount() } }
            Button("Stay as guest", role: .cancel) { auth.cancelSwitch() }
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
