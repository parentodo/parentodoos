import Foundation
import FirebaseCore
import FirebaseAuth
import GoogleSignIn
import AuthenticationServices
import CryptoKit

// MARK: - Protocol (Foundation-only types in signatures)

@MainActor
protocol AuthRepositoryProtocol: AccountReauthenticating {
    /// Check if user has persisted session. Returns AuthResult if signed in.
    func currentAuthResult() -> AuthResult?

    /// Verify the persisted session can still refresh a Firebase token.
    /// Returns nil when there is no persisted user.
    func validateCurrentSession() async throws -> AuthResult?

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

    /// Generate a nonce for Apple Sign-In and return the SHA256 hash.
    func generateNonce() -> String

    /// Return the raw (unhashed) nonce for the current Apple Sign-In flow.
    func currentRawNonce() -> String?

    /// Clear the stored nonce after consumption.
    func clearNonce()

    /// Sign out current user.
    func signOut() throws

    /// Withdraw the access the user granted through a sign-in provider (Google). Best effort.
    func disconnectProvider() async

    /// Calls the handler whenever Firebase Auth has no user, including a sign-out the SDK forces.
    func observeSignedOut(_ handler: @escaping @MainActor () async -> Void)
}

// MARK: - Implementation

/// The launch check's definitive answer that the persisted session is over: the account is gone or
/// disabled, or its refresh token was revoked (review r1 B1). Any other failure, a network error included,
/// is not an answer, and the launch keeps the session and the offline queue.
struct SessionEnded: Error, Equatable {
    /// The server said the account no longer exists (userNotFound), as opposed to a session that ended on an
    /// account that may be live (revoked, expired or disabled). Only a gone account erases the device (r2 B3).
    var accountGone = false
}

@MainActor
final class AuthRepository: AuthRepositoryProtocol {

    private var currentNonce: String?
    private var signedOutListener: AuthStateDidChangeListenerHandle?

    func currentAuthResult() -> AuthResult? {
        guard let user = Auth.auth().currentUser else { return nil }
        return mapUser(user, providerID: user.providerData.first?.providerID ?? "unknown")
    }

    func validateCurrentSession() async throws -> AuthResult? {
        guard let user = Auth.auth().currentUser else { return nil }
        do {
            _ = try await user.getIDTokenResult(forcingRefresh: true)
        } catch where Self.endsSession(error) {
            throw SessionEnded(accountGone: Self.isAccountGone(error))
        }
        return mapUser(user, providerID: user.providerData.first?.providerID ?? "unknown")
    }

    nonisolated static func isAccountGone(_ error: Error) -> Bool {
        let nsError = error as NSError
        return nsError.domain == AuthErrorDomain && AuthErrorCode(rawValue: nsError.code) == .userNotFound
    }

    nonisolated static func endsSession(_ error: Error) -> Bool {
        let nsError = error as NSError
        guard nsError.domain == AuthErrorDomain, let code = AuthErrorCode(rawValue: nsError.code) else { return false }
        switch code {
        case .userNotFound, .userDisabled, .invalidUserToken, .userTokenExpired:
            return true
        default:
            return false
        }
    }

    func signInWithGoogle(presenting window: Any) async throws -> AuthResult {
        guard let rootVC = window as? UIViewController else {
            throw AuthError.noRootViewController
        }
        do {
            let result = try await GIDSignIn.sharedInstance.signIn(withPresenting: rootVC)
            guard let idToken = result.user.idToken?.tokenString else {
                throw AuthError.missingGoogleToken
            }
            let credential = GoogleAuthProvider.credential(
                withIDToken: idToken,
                accessToken: result.user.accessToken.tokenString
            )
            let authResult = try await Auth.auth().signIn(with: credential)
            CrashLogger.log("Auth: Google sign-in succeeded")
            return mapUser(authResult.user, providerID: "google.com")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "google"]))
            throw error
        }
    }

    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult {
        guard let idTokenString = String(data: idToken, encoding: .utf8) else {
            throw AuthError.missingAppleToken
        }
        do {
            let credential = OAuthProvider.appleCredential(
                withIDToken: idTokenString,
                rawNonce: nonce,
                fullName: nil
            )
            let authResult = try await Auth.auth().signIn(with: credential)
            CrashLogger.log("Auth: Apple sign-in succeeded")
            return mapUser(authResult.user, providerID: "apple.com")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "apple"]))
            throw error
        }
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthResult {
        do {
            let authResult = try await Auth.auth().signIn(withEmail: email, password: password)
            CrashLogger.log("Auth: Email sign-in succeeded")
            return mapUser(authResult.user, providerID: "password")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "email"]))
            throw error
        }
    }

    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult {
        do {
            let authResult = try await Auth.auth().createUser(withEmail: email, password: password)
            CrashLogger.log("Auth: Email account created")
            return mapUser(authResult.user, providerID: "password")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "email", "action": "create"]))
            throw error
        }
    }

    func sendSignInLink(toEmail email: String) async throws {
        let settings = ActionCodeSettings()
        settings.handleCodeInApp = true
        let projectID = FirebaseApp.app()?.options.projectID ?? "parentodo-4e4c6"
        settings.url = Endpoint.hosting(path: "/auth/action").url
        settings.setIOSBundleID(Bundle.main.bundleIdentifier ?? "")
        do {
            try await Auth.auth().sendSignInLink(toEmail: email, actionCodeSettings: settings)
            CrashLogger.log("Auth: Magic link sent")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "emailLink", "action": "sendLink"]))
            throw error
        }
    }

    func signInWithEmailLink(email: String, link: String) async throws -> AuthResult {
        do {
            let authResult = try await Auth.auth().signIn(withEmail: email, link: link)
            CrashLogger.log("Auth: Magic link sign-in succeeded")
            return mapUser(authResult.user, providerID: "emailLink")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["provider": "emailLink"]))
            throw error
        }
    }

    func isSignInWithEmailLink(_ url: String) -> Bool {
        Auth.auth().isSignIn(withEmailLink: url)
    }

    func signOut() throws {
        do {
            try Auth.auth().signOut()
            // Clear cached provider sessions (best-effort, non-throwing)
            GIDSignIn.sharedInstance.signOut()
            CrashLogger.setUserID(nil)
            CrashLogger.log("Auth: Sign-out succeeded")
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "signOut"]))
            throw error
        }
    }

    func disconnectProvider() async {
        guard GIDSignIn.sharedInstance.currentUser != nil else { return }
        do {
            try await GIDSignIn.sharedInstance.disconnect()
        } catch {
            CrashLogger.record(DiagnosticEvent(error: error, context: ["action": "disconnectProvider"]))
        }
    }

    func observeSignedOut(_ handler: @escaping @MainActor () async -> Void) {
        signedOutListener = Auth.auth().addStateDidChangeListener { _, user in
            guard user == nil else { return }
            Task { @MainActor in await handler() }
        }
    }

    // MARK: - Nonce (Apple Sign-In)

    func generateNonce() -> String {
        let nonce = randomNonceString()
        currentNonce = nonce
        return nonce.sha256HexDigest()
    }

    func currentRawNonce() -> String? { currentNonce }

    func clearNonce() { currentNonce = nil }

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

}

// MARK: - Auth Errors

enum AuthError: LocalizedError {
    case noRootViewController
    case missingGoogleToken
    case missingAppleToken
    var errorDescription: String? {
        switch self {
        case .noRootViewController:
            return String(
                localized: "auth.error.present_sign_in",
                defaultValue: "Unable to present sign-in",
                table: "Auth"
            )
        case .missingGoogleToken:
            return String(
                localized: "auth.error.google_sign_in_failed",
                defaultValue: "Google sign-in failed",
                table: "Auth"
            )
        case .missingAppleToken:
            return String(
                localized: "auth.error.apple_sign_in_failed",
                defaultValue: "Apple sign-in failed",
                table: "Auth"
            )
        }
    }
}
