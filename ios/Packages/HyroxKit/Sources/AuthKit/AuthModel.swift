import Foundation
import Observation

/// Where the person is in the sign-in journey.
public enum AuthState: Equatable, Sendable {
    /// Restoring a stored session.
    case starting
    /// No account yet (first launch offline, or after sign-out). The sample
    /// plan still works; a guest account is created once we're online.
    case noAccount
    /// Anonymous account on the server (ACC-3).
    case guest(AuthUser)
    /// Apple or Google linked (ACC-1, ACC-2, ACC-4).
    case signedIn(AuthUser)

    public var user: AuthUser? {
        switch self {
        case .guest(let user), .signedIn(let user): user
        case .starting, .noAccount: nil
        }
    }
}

/// Drives guest, Apple and Google sign-in. One user record from first
/// launch: a guest is linked to Apple or Google, never replaced, unless the
/// person chooses to switch to an account that already exists.
@MainActor
@Observable
public final class AuthModel {
    public private(set) var state: AuthState = .starting
    public private(set) var isWorking = false
    public var errorMessage: String?
    /// Set when the Apple or Google account already has a HyroxTrainer
    /// account. The UI asks whether to switch to it.
    public var pendingSwitch: IDTokenCredential?

    private let backend: any AuthBackend
    private let onChange: @MainActor (AuthUser?) -> Void
    private let leaveGuest: @MainActor () async -> Void

    /// `leaveGuest` tells the server that the current guest is being left
    /// behind. It runs while the guest is still signed in.
    public init(backend: any AuthBackend, onChange: @escaping @MainActor (AuthUser?) -> Void = { _ in },
                leaveGuest: @escaping @MainActor () async -> Void = {}) {
        self.backend = backend
        self.leaveGuest = leaveGuest
        self.onChange = onChange
    }

    /// Restore the stored session, or create a guest silently so the person
    /// can explore without a sign-in screen.
    public func start() async {
        if let user = await backend.restore() {
            apply(user)
            return
        }
        await ensureGuest()
    }

    /// Create the anonymous account if there isn't one yet.
    public func ensureGuest() async {
        guard state.user == nil else { return }
        do {
            apply(try await backend.signInAnonymously())
        } catch {
            // Offline or guests disabled: keep exploring the sample, retry later.
            state = .noAccount
        }
    }

    /// Handle an Apple or Google credential from the sign-in sheet.
    ///
    /// A guest is linked to the account. If that Apple or Google account
    /// already has a HyroxTrainer account, the person is asked before
    /// switching only when the guest has something to lose
    /// (`guestHasWork`). The silent guest made on first launch usually has
    /// nothing, so a returning person on a new phone just signs in.
    public func complete(with credential: IDTokenCredential, guestHasWork: Bool = true) async {
        await perform {
            if let user = self.state.user, user.isGuest {
                do {
                    self.apply(try await self.backend.link(credential))
                } catch AuthFailure.identityAlreadyLinked {
                    if guestHasWork {
                        self.pendingSwitch = credential
                    } else {
                        await self.leaveGuest()
                        self.apply(try await self.backend.signIn(credential))
                    }
                }
            } else {
                self.apply(try await self.backend.signIn(credential))
            }
        }
    }

    /// The person chose to sign in to their existing account instead of
    /// keeping the guest. The server deletes the guest after 30 days.
    /// The sheet passes the credential it showed, because closing the alert
    /// can clear `pendingSwitch` before this runs.
    public func confirmSwitch(_ credential: IDTokenCredential? = nil) async {
        guard let credential = credential ?? pendingSwitch else { return }
        pendingSwitch = nil
        await perform {
            if self.state.user?.isGuest == true { await self.leaveGuest() }
            self.apply(try await self.backend.signIn(credential))
        }
    }

    public func cancelSwitch() {
        pendingSwitch = nil
    }

    public func signOut() async {
        await perform {
            try await self.backend.signOut()
            self.state = .noAccount
            self.onChange(nil)
        }
    }

    /// The account was deleted on the server: forget the session on this
    /// phone. Signing out on the server can fail now that the user is gone,
    /// which is fine.
    public func accountDeleted() async {
        try? await backend.signOut()
        pendingSwitch = nil
        errorMessage = nil
        state = .noAccount
        onChange(nil)
    }

    public func report(_ failure: AuthFailure) {
        guard failure != .cancelled else { return }
        errorMessage = failure.message
    }

    /// Google Sign-In finishes in a redirect back to the app.
    public func handle(url: URL) {
        GoogleSignInProvider.handle(url: url)
    }

    // MARK: - Private

    private func apply(_ user: AuthUser) {
        state = user.isGuest ? .guest(user) : .signedIn(user)
        onChange(user)
    }

    private func perform(_ body: @MainActor () async throws -> Void) async {
        isWorking = true
        errorMessage = nil
        defer { isWorking = false }
        do {
            try await body()
        } catch let failure as AuthFailure {
            report(failure)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
