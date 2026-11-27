import Foundation
@testable import Parentodo

@MainActor
final class MockAuthRepository: AuthRepositoryProtocol {

    // MARK: - Stubbed return values

    var stubbedCurrentAuthResult: AuthResult?
    var stubbedSignInResult: AuthResult?
    var stubbedError: Error?
    var stubbedSessionValidationError: Error?
    var stubbedIsSignInLink = false
    var stubbedSignInWithEmailError: Error?

    // MARK: - Call tracking

    var signOutCalled = false
    var sendSignInLinkEmail: String?
    private(set) var signInCalls: [String] = []

    // MARK: - Nonce

    private var nonce: String?

    // MARK: - Protocol

    func currentAuthResult() -> AuthResult? {
        stubbedCurrentAuthResult
    }

    func validateCurrentSession() async throws -> AuthResult? {
        sessionValidationCount += 1
        if let error = stubbedSessionValidationError ?? stubbedError {
            // Firebase Auth signs the user out (currentUser = nil) before it throws one of the codes that
            // end a session (User.signOutIfTokenIsInvalid), so a SessionEnded leaves no current user behind.
            if error is SessionEnded { stubbedCurrentAuthResult = nil }
            throw error
        }
        return stubbedCurrentAuthResult
    }

    func signInWithGoogle(presenting window: Any) async throws -> AuthResult {
        signInCalls.append("google")
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult {
        signInCalls.append("apple:\(nonce)")
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthResult {
        signInCalls.append("email:\(email)")
        if let error = stubbedSignInWithEmailError ?? stubbedError { throw error }
        return stubbedSignInResult!
    }

    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult {
        signInCalls.append("createAccount:\(email)")
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func sendSignInLink(toEmail email: String) async throws {
        sendSignInLinkEmail = email
        if let error = stubbedError { throw error }
    }

    func signInWithEmailLink(email: String, link: String) async throws -> AuthResult {
        signInCalls.append("emailLink:\(email)")
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func isSignInWithEmailLink(_ url: String) -> Bool {
        stubbedIsSignInLink
    }

    func generateNonce() -> String {
        nonce = "test-nonce"
        return "hashed-test-nonce"
    }

    func currentRawNonce() -> String? { nonce }

    func clearNonce() { nonce = nil }

    func signOut() throws {
        signOutCalled = true
        if let error = stubbedError { throw error }
    }

    // MARK: - Re-authentication

    var stubbedSignInProvider: AccountSignInProvider = .emailPassword
    var stubbedReauthenticationError: Error?
    /// One entry per revokeAppleToken call; a missing entry succeeds.
    var appleRevocationErrors: [Error?] = []
    private(set) var reauthentications: [String] = []
    private(set) var appleRevocationAttempts = 0
    private(set) var sessionValidationCount = 0
    private(set) var reauthenticationLinkSent = false

    func signInProvider() async throws -> AccountSignInProvider { stubbedSignInProvider }

    private func recordReauthentication(_ kind: String) throws {
        if let error = stubbedReauthenticationError { throw error }
        reauthentications.append(kind)
    }

    func reauthenticateWithApple(idToken: Data, nonce: String) async throws { try recordReauthentication("apple") }

    func reauthenticateWithGoogle(presenting window: Any) async throws { try recordReauthentication("google") }

    func reauthenticateWithPassword(_ password: String) async throws { try recordReauthentication("password") }

    func reauthenticateWithEmailLink(_ link: String) async throws { try recordReauthentication("emailLink") }

    func sendReauthenticationLink() async throws {
        if let error = stubbedReauthenticationError { throw error }
        reauthenticationLinkSent = true
    }

    func revokeAppleToken(authorizationCode: String) async throws {
        let attempt = appleRevocationAttempts
        appleRevocationAttempts += 1
        if attempt < appleRevocationErrors.count, let error = appleRevocationErrors[attempt] { throw error }
    }

    private(set) var disconnectProviderCalled = false
    private(set) var signedOutHandler: (@MainActor () async -> Void)?

    func disconnectProvider() async {
        disconnectProviderCalled = true
    }

    func observeSignedOut(_ handler: @escaping @MainActor () async -> Void) {
        signedOutHandler = handler
    }
}
