import Foundation
import FirebaseAuth
import GoogleSignIn
import AuthenticationServices
import CryptoKit

// MARK: - Protocol (Foundation-only types in signatures)

@MainActor
protocol AuthRepositoryProtocol: Sendable {
    /// Check if user has persisted session. Returns AuthResult if signed in.
    func currentAuthResult() -> AuthResult?

    /// Sign in with Google. Requires a presenting window for the Google Sign-In UI.
    func signInWithGoogle(presenting window: Any) async throws -> AuthResult

    /// Sign in with Apple. Accepts raw token data (View extracts from ASAuthorizationAppleIDCredential).
    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult

    /// Sign in with email/password.
    func signInWithEmail(email: String, password: String) async throws -> AuthResult

    /// Create account with email/password.
    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult

    /// Send magic link sign-in email.
    func sendSignInLink(toEmail email: String) async throws

    /// Complete sign-in using email link.
    func signInWithEmailLink(email: String, link: String) async throws -> AuthResult

    /// Check if a URL is a valid email sign-in link.
    func isSignInWithEmailLink(_ url: String) -> Bool

    /// Sign out current user.
    func signOut() throws
}

// MARK: - Implementation

@MainActor
final class AuthRepository: AuthRepositoryProtocol {

    private var currentNonce: String?

    func currentAuthResult() -> AuthResult? {
        guard let user = Auth.auth().currentUser else { return nil }
        return mapUser(user, providerID: user.providerData.first?.providerID ?? "unknown")
    }

    func signInWithGoogle(presenting window: Any) async throws -> AuthResult {
        // Window is passed as Any to avoid UIKit import; cast to UIViewController at call site
        guard let rootVC = window as? UIViewController else {
            throw AuthError.noRootViewController
        }
        let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: rootVC)
        guard let idToken = result.user.idToken?.tokenString else {
            throw AuthError.missingGoogleToken
        }
        let credential = GoogleAuthProvider.credential(
            withIDToken: idToken,
            accessToken: result.user.accessToken.tokenString
        )
        let authResult = try await Auth.auth().signIn(with: credential)
        return mapUser(authResult.user, providerID: "google.com")
    }

    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult {
        guard let idTokenString = String(data: idToken, encoding: .utf8) else {
            throw AuthError.missingAppleToken
        }
        let credential = OAuthProvider.appleCredential(
            withIDToken: idTokenString,
            rawNonce: nonce,
            fullName: nil
        )
        let authResult = try await Auth.auth().signIn(with: credential)
        return mapUser(authResult.user, providerID: "apple.com")
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthResult {
        let authResult = try await Auth.auth().signIn(withEmail: email, password: password)
        return mapUser(authResult.user, providerID: "password")
    }

    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult {
        let authResult = try await Auth.auth().createUser(withEmail: email, password: password)
        return mapUser(authResult.user, providerID: "password")
    }

    func sendSignInLink(toEmail email: String) async throws {
        let settings = ActionCodeSettings()
        settings.handleCodeInApp = true
        settings.url = URL(string: "https://parentodo-4e4c6.firebaseapp.com/auth/action")
        settings.setIOSBundleID(Bundle.main.bundleIdentifier ?? "com.2pac.parentodo.dev")
        try await Auth.auth().sendSignInLink(toEmail: email, actionCodeSettings: settings)
    }

    func signInWithEmailLink(email: String, link: String) async throws -> AuthResult {
        let authResult = try await Auth.auth().signIn(withEmail: email, link: link)
        return mapUser(authResult.user, providerID: "emailLink")
    }

    func isSignInWithEmailLink(_ url: String) -> Bool {
        Auth.auth().isSignIn(withEmailLink: url)
    }

    func signOut() throws {
        try Auth.auth().signOut()
        // Clear cached provider sessions (best-effort, non-throwing)
        GIDSignIn.sharedInstance.signOut()
        // Future: Apple token revocation, LINE signOut, OIDC provider signOut
    }

    // MARK: - Nonce (Apple Sign-In)

    func generateNonce() -> String {
        let nonce = randomNonceString()
        currentNonce = nonce
        return sha256(nonce)
    }

    func currentRawNonce() -> String? { currentNonce }

    // MARK: - Private

    private func mapUser(_ user: FirebaseAuth.User, providerID: String) -> AuthResult {
        AuthResult(
            uid: user.uid,
            email: user.email,
            displayName: user.displayName,
            photoURL: user.photoURL,
            providerID: providerID
        )
    }

    private func randomNonceString(length: Int = 32) -> String {
        var randomBytes = [UInt8](repeating: 0, count: length)
        let errorCode = SecRandomCopyBytes(kSecRandomDefault, randomBytes.count, &randomBytes)
        precondition(errorCode == errSecSuccess, "Unable to generate nonce. SecRandomCopyBytes failed.")
        let charset = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVXYZabcdefghijklmnopqrstuvwxyz-._")
        return String(randomBytes.map { charset[Int($0) % charset.count] })
    }

    private func sha256(_ input: String) -> String {
        let data = Data(input.utf8)
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }
}

// MARK: - Auth Errors

enum AuthError: LocalizedError {
    case noRootViewController
    case missingGoogleToken
    case missingAppleToken
    case pendingEmailMissing
    case invalidEmail

    var errorDescription: String? {
        switch self {
        case .noRootViewController: return "Unable to present sign-in"
        case .missingGoogleToken: return "Google sign-in failed"
        case .missingAppleToken: return "Apple sign-in failed"
        case .pendingEmailMissing: return "サインインリンクの有効期限が切れました。もう一度お試しください。"
        case .invalidEmail: return "正しいメールアドレスを入力してください。"
        }
    }
}
