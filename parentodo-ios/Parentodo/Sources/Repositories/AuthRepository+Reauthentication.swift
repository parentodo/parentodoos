import Foundation
import FirebaseAuth
import GoogleSignIn

/// Signing in again before an account deletion. Every method needs the user present: none may be
/// satisfied from a cached provider session.
@MainActor
protocol AccountReauthenticating: Sendable {
    func signInProvider() async throws -> AccountSignInProvider
    func reauthenticateWithApple(idToken: Data, nonce: String) async throws
    func reauthenticateWithGoogle(presenting window: Any) async throws
    func reauthenticateWithPassword(_ password: String) async throws
    /// Emails a sign-in link to the signed-in user's address.
    func sendReauthenticationLink() async throws
    func reauthenticateWithEmailLink(_ link: String) async throws
    /// Revokes the Sign in with Apple token. Needs the signed-in Firebase user, so it runs before the deletion.
    func revokeAppleToken(authorizationCode: String) async throws
}

extension AuthRepository {
    func signInProvider() async throws -> AccountSignInProvider {
        switch try await Self.signedInUser().getIDTokenResult().signInProvider {
        case "apple.com": .apple
        case "google.com": .google
        case "password": .emailPassword
        case let other: .other(other)
        }
    }

    func reauthenticateWithApple(idToken: Data, nonce: String) async throws {
        guard let token = String(data: idToken, encoding: .utf8) else {
            throw AuthError.missingAppleToken
        }
        let credential = OAuthProvider.appleCredential(withIDToken: token, rawNonce: nonce, fullName: nil)
        _ = try await Self.signedInUser().reauthenticate(with: credential)
    }

    func reauthenticateWithGoogle(presenting window: Any) async throws {
        guard let presenter = window as? UIViewController else {
            throw AuthError.noRootViewController
        }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: presenter)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AuthError.missingGoogleToken
        }
        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken, accessToken: result.user.accessToken.tokenString
        )
        _ = try await Self.signedInUser().reauthenticate(with: credential)
    }

    func reauthenticateWithPassword(_ password: String) async throws {
        let user = try Self.signedInUser()
        let credential = EmailAuthProvider.credential(withEmail: try Self.email(of: user), password: password)
        _ = try await user.reauthenticate(with: credential)
    }

    func sendReauthenticationLink() async throws {
        try await sendSignInLink(toEmail: try Self.email(of: try Self.signedInUser()))
    }

    func reauthenticateWithEmailLink(_ link: String) async throws {
        let user = try Self.signedInUser()
        let credential = EmailAuthProvider.credential(withEmail: try Self.email(of: user), link: link)
        _ = try await user.reauthenticate(with: credential)
    }

    func revokeAppleToken(authorizationCode: String) async throws {
        try await Auth.auth().revokeToken(withAuthorizationCode: authorizationCode)
    }

    /// Nonisolated so the returned user is not tied to the main actor and can be awaited on.
    nonisolated private static func signedInUser() throws -> User {
        guard let user = Auth.auth().currentUser else {
            throw URLError(.userAuthenticationRequired)
        }
        return user
    }

    nonisolated private static func email(of user: User) throws -> String {
        guard let email = user.email else {
            throw URLError(.userAuthenticationRequired)
        }
        return email
    }
}
