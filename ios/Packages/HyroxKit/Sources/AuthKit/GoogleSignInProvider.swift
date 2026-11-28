import Foundation
#if canImport(GoogleSignIn) && canImport(UIKit)
import GoogleSignIn
import UIKit
#endif

/// Native Google Sign-In. The SDK reads GIDClientID from Info.plist.
@MainActor
public enum GoogleSignInProvider {
    public static func signIn(clientID: String?) async -> Result<IDTokenCredential, AuthFailure> {
        #if canImport(GoogleSignIn) && canImport(UIKit)
        guard let clientID, !clientID.isEmpty else {
            return .failure(.notConfigured("Google sign-in isn't set up yet (GOOGLE_IOS_CLIENT_ID)."))
        }
        guard let presenter = topViewController() else {
            return .failure(.other("Couldn't show Google sign-in."))
        }
        GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        let rawNonce = Nonce.random()
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(
                withPresenting: presenter,
                hint: nil,
                additionalScopes: nil,
                nonce: Nonce.sha256(rawNonce)
            )
            guard let idToken = result.user.idToken?.tokenString else {
                return .failure(.other("Google didn't return an ID token."))
            }
            return .success(IDTokenCredential(
                provider: .google,
                idToken: idToken,
                rawNonce: rawNonce,
                accessToken: result.user.accessToken.tokenString,
                fullName: result.user.profile?.name,
                avatarURL: result.user.profile?.hasImage == true ? result.user.profile?.imageURL(withDimension: 240) : nil
            ))
        } catch let error as GIDSignInError where error.code == .canceled {
            return .failure(.cancelled)
        } catch {
            return .failure(.other(error.localizedDescription))
        }
        #else
        return .failure(.notConfigured("Google sign-in is only available on iOS."))
        #endif
    }

    public static func handle(url: URL) {
        #if canImport(GoogleSignIn) && canImport(UIKit)
        _ = GIDSignIn.sharedInstance.handle(url)
        #endif
    }

    #if canImport(UIKit)
    private static func topViewController() -> UIViewController? {
        let scene = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
    #endif
}
