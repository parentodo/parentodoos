import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests


@Suite("AuthRepository Protocol")
struct AuthRepositoryProtocolTests {

    @Test("MockAuthRepository conforms to AuthRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockAuthRepository()
        let _: any AuthRepositoryProtocol = mock
        #expect(mock.stubbedCurrentAuthResult == nil)
    }

    @Test("currentAuthResult returns nil by default")
    @MainActor func defaultNilSession() {
        let mock = MockAuthRepository()
        #expect(mock.currentAuthResult() == nil)
    }

    @Test("currentAuthResult returns stubbed result")
    @MainActor func stubbedSession() {
        let mock = MockAuthRepository()
        let result = AuthResult(uid: "uid", email: "e@e.com", displayName: "T", photoURL: nil, providerID: "test")
        mock.stubbedCurrentAuthResult = result
        let returned = mock.currentAuthResult()
        #expect(returned?.uid == "uid")
        #expect(returned?.email == "e@e.com")
    }

    @Test("signInWithGoogle throws stubbed error")
    @MainActor func googleThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.missingGoogleToken
        do {
            _ = try await mock.signInWithGoogle(presenting: NSObject())
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithGoogle returns stubbed result")
    @MainActor func googleReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "g-uid", email: nil, displayName: nil, photoURL: nil, providerID: "google.com")
        let result = try await mock.signInWithGoogle(presenting: NSObject())
        #expect(result.uid == "g-uid")
        #expect(result.providerID == "google.com")
    }

    @Test("signInWithApple throws stubbed error")
    @MainActor func appleThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.missingAppleToken
        do {
            _ = try await mock.signInWithApple(idToken: Data(), nonce: "nonce")
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithEmail returns stubbed result")
    @MainActor func emailReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "e-uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "password")
        let result = try await mock.signInWithEmail(email: "a@b.com", password: "pass")
        #expect(result.uid == "e-uid")
    }

    @Test("createAccountWithEmail returns stubbed result")
    @MainActor func createAccountReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "new-uid", email: "new@b.com", displayName: nil, photoURL: nil, providerID: "password")
        let result = try await mock.createAccountWithEmail(email: "new@b.com", password: "pass")
        #expect(result.uid == "new-uid")
    }

    @Test("sendSignInLink records email")
    @MainActor func sendLink() async throws {
        let mock = MockAuthRepository()
        try await mock.sendSignInLink(toEmail: "user@example.com")
        #expect(mock.sendSignInLinkEmail == "user@example.com")
    }

    @Test("sendSignInLink throws stubbed error")
    @MainActor func sendLinkThrows() async {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.noRootViewController
        do {
            try await mock.sendSignInLink(toEmail: "user@example.com")
            Issue.record("Expected error")
        } catch {
            #expect(error is AuthError)
        }
    }

    @Test("signInWithEmailLink returns stubbed result")
    @MainActor func emailLinkReturns() async throws {
        let mock = MockAuthRepository()
        mock.stubbedSignInResult = AuthResult(uid: "link-uid", email: "a@b.com", displayName: nil, photoURL: nil, providerID: "emailLink")
        let result = try await mock.signInWithEmailLink(email: "a@b.com", link: "https://example.com")
        #expect(result.uid == "link-uid")
    }

    @Test("isSignInWithEmailLink returns stubbed value")
    @MainActor func isSignInLink() {
        let mock = MockAuthRepository()
        #expect(mock.isSignInWithEmailLink("any") == false)
        mock.stubbedIsSignInLink = true
        #expect(mock.isSignInWithEmailLink("any") == true)
    }

    @Test("generateNonce returns hashed nonce string")
    @MainActor func generateNonce() {
        let mock = MockAuthRepository()
        let hashed = mock.generateNonce()
        #expect(hashed == "hashed-test-nonce")
    }

    @Test("currentRawNonce returns nonce after generate")
    @MainActor func rawNonce() {
        let mock = MockAuthRepository()
        _ = mock.generateNonce()
        #expect(mock.currentRawNonce() == "test-nonce")
    }

    @Test("clearNonce sets nonce to nil")
    @MainActor func clearNonce() {
        let mock = MockAuthRepository()
        _ = mock.generateNonce()
        mock.clearNonce()
        #expect(mock.currentRawNonce() == nil)
    }

    @Test("signOut tracks call")
    @MainActor func signOutTracking() throws {
        let mock = MockAuthRepository()
        try mock.signOut()
        #expect(mock.signOutCalled == true)
    }

    @Test("signOut throws stubbed error")
    @MainActor func signOutThrows() {
        let mock = MockAuthRepository()
        mock.stubbedError = AuthError.noRootViewController
        do {
            try mock.signOut()
            Issue.record("Expected error")
        } catch {
            #expect(mock.signOutCalled == true)
        }
    }
}

// MARK: - MockUserRepository Protocol Conformance Tests
