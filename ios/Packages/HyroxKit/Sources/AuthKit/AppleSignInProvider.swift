#if canImport(AuthenticationServices)
import AuthenticationServices
import Foundation

/// Glue for SwiftUI's SignInWithAppleButton: puts a hashed nonce on the
/// request and turns the result into an IDTokenCredential.
@MainActor
public final class AppleSignInProvider {
    private var rawNonce: String?

    public init() {}

    public func prepare(_ request: ASAuthorizationAppleIDRequest) {
        let nonce = Nonce.random()
        rawNonce = nonce
        request.requestedScopes = [.fullName, .email]
        request.nonce = Nonce.sha256(nonce)
    }

    public func credential(from result: Result<ASAuthorization, Error>) -> Result<IDTokenCredential, AuthFailure> {
        switch result {
        case .failure(let error):
            if let error = error as? ASAuthorizationError, error.code == .canceled {
                return .failure(.cancelled)
            }
            return .failure(.other(error.localizedDescription))
        case .success(let authorization):
            guard
                let apple = authorization.credential as? ASAuthorizationAppleIDCredential,
                let tokenData = apple.identityToken,
                let token = String(data: tokenData, encoding: .utf8)
            else {
                return .failure(.other("Apple didn't return an identity token."))
            }
            let name = apple.fullName.flatMap {
                PersonNameComponentsFormatter.localizedString(from: $0, style: .default)
            }
            return .success(IDTokenCredential(
                provider: .apple,
                idToken: token,
                rawNonce: rawNonce,
                fullName: name?.isEmpty == false ? name : nil
            ))
        }
    }
}
#endif
