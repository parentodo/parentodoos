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

    // MARK: - Call tracking

    var signOutCalled = false
    var sendSignInLinkEmail: String?

    // MARK: - Nonce

    private var nonce: String?

    // MARK: - Protocol

    func currentAuthResult() -> AuthResult? {
        stubbedCurrentAuthResult
    }

    func validateCurrentSession() async throws -> AuthResult? {
        if let error = stubbedSessionValidationError ?? stubbedError {
            throw error
        }
        return stubbedCurrentAuthResult
    }

    func signInWithGoogle(presenting window: Any) async throws -> AuthResult {
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func signInWithApple(idToken: Data, nonce: String) async throws -> AuthResult {
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func signInWithEmail(email: String, password: String) async throws -> AuthResult {
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func createAccountWithEmail(email: String, password: String) async throws -> AuthResult {
        if let error = stubbedError { throw error }
        return stubbedSignInResult!
    }

    func sendSignInLink(toEmail email: String) async throws {
        sendSignInLinkEmail = email
        if let error = stubbedError { throw error }
    }

    func signInWithEmailLink(email: String, link: String) async throws -> AuthResult {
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

    private(set) var disconnectProviderCalled = false
    private(set) var signedOutHandler: (@MainActor () async -> Void)?

    func disconnectProvider() async {
        disconnectProviderCalled = true
    }

    func observeSignedOut(_ handler: @escaping @MainActor () async -> Void) {
        signedOutHandler = handler
    }
}
