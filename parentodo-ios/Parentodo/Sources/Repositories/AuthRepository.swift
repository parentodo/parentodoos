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
            CrashLogger.recordError(error, context: ["provider": "google"])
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
            CrashLogger.recordError(error, context: ["provider": "apple"])
            throw error
        }
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthResult {
        do {
            let authResult = try await Auth.auth().signIn(withEmail: email, password: password)
            CrashLogger.log("Auth: Email sign-in succeeded")
            return mapUser(authResult.user, providerID: "password")
        } catch {
            CrashLogger.recordError(error, context: ["provider": "email"])
            throw error
        }
    }

    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult {
        do {
            let authResult = try await Auth.auth().createUser(withEmail: email, password: password)
            CrashLogger.log("Auth: Email account created")
            return mapUser(authResult.user, providerID: "password")
        } catch {
            CrashLogger.recordError(error, context: ["provider": "email", "action": "create"])
            throw error
        }
    }

    func signOut() throws {
        do {
            try Auth.auth().signOut()
            CrashLogger.setUserID(nil)
            CrashLogger.log("Auth: Sign-out succeeded")
        } catch {
            CrashLogger.recordError(error, context: ["action": "signOut"])
            throw error
        }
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

    var errorDescription: String? {
        switch self {
        case .noRootViewController: return "Unable to present sign-in"
        case .missingGoogleToken: return "Google sign-in failed"
        case .missingAppleToken: return "Apple sign-in failed"
        }
    }
}
