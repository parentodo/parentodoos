import Testing
import Foundation
import FirebaseAuth
@testable import Parentodo

// MARK: - AuthRepository Integration Tests (Firebase Emulator)

@Suite("AuthRepository Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct AuthRepositoryIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
        // No clearAuth — tests use unique UUID email prefixes
    }

    // MARK: - currentAuthResult

    @Test("currentAuthResult returns nil when not signed in")
    @MainActor func currentAuthResultNil() async throws {
        // Sign out first to ensure clean state
        try? Auth.auth().signOut()
        let repo = AuthRepository()
        let result = repo.currentAuthResult()
        #expect(result == nil)
    }

    // MARK: - signOut

    @Test("signOut completes without error when not signed in")
    @MainActor func signOutWhenNotSignedIn() throws {
        let repo = AuthRepository()
        // Should not throw even when no user is signed in
        try repo.signOut()
    }

    @Test("signOut clears current user after email sign-in")
    @MainActor func signOutAfterSignIn() async throws {
        let repo = AuthRepository()
        let email = "signout-\(UUID().uuidString.prefix(6))@test.com"
        let password = "TestPass123!"

        // Create account and sign in
        _ = try await repo.createAccountWithEmail(email: email, password: password)
        #expect(repo.currentAuthResult() != nil)

        // Sign out
        try repo.signOut()
        #expect(repo.currentAuthResult() == nil)
    }

    // MARK: - isSignInWithEmailLink

    @Test("isSignInWithEmailLink returns false for regular URL")
    @MainActor func isSignInLinkFalse() {
        let repo = AuthRepository()
        let result = repo.isSignInWithEmailLink("https://example.com/not-a-link")
        #expect(result == false)
    }

    @Test("isSignInWithEmailLink returns false for empty string")
    @MainActor func isSignInLinkEmpty() {
        let repo = AuthRepository()
        let result = repo.isSignInWithEmailLink("")
        #expect(result == false)
    }

    // MARK: - Nonce (Apple Sign-In helpers)

    @Test("generateNonce returns a non-empty hashed string")
    @MainActor func generateNonce() {
        let repo = AuthRepository()
        let hashed = repo.generateNonce()
        #expect(!hashed.isEmpty)
        // SHA256 hex digest is 64 characters
        #expect(hashed.count == 64)
    }

    @Test("currentRawNonce returns nonce after generate")
    @MainActor func currentRawNonce() {
        let repo = AuthRepository()
        _ = repo.generateNonce()
        let raw = repo.currentRawNonce()
        #expect(raw != nil)
        #expect(!raw!.isEmpty)
        // Default nonce length is 32
        #expect(raw!.count == 32)
    }

    @Test("clearNonce sets nonce to nil")
    @MainActor func clearNonce() {
        let repo = AuthRepository()
        _ = repo.generateNonce()
        #expect(repo.currentRawNonce() != nil)
        repo.clearNonce()
        #expect(repo.currentRawNonce() == nil)
    }

    @Test("generateNonce produces different values each call")
    @MainActor func nonceUniqueness() {
        let repo = AuthRepository()
        let hash1 = repo.generateNonce()
        let raw1 = repo.currentRawNonce()
        let hash2 = repo.generateNonce()
        let raw2 = repo.currentRawNonce()
        #expect(hash1 != hash2)
        #expect(raw1 != raw2)
    }

    // MARK: - Email/Password (emulator allows direct creation)

    @Test("createAccountWithEmail creates account and returns AuthResult")
    @MainActor func createAccount() async throws {
        let repo = AuthRepository()
        let email = "create-\(UUID().uuidString.prefix(6))@test.com".lowercased()
        let password = "TestPass123!"

        let result = try await repo.createAccountWithEmail(email: email, password: password)
        #expect(!result.uid.isEmpty)
        #expect(result.email == email)
        #expect(result.providerID == "password")

        // Clean up
        try repo.signOut()
    }

    @Test("signInWithEmail succeeds with valid credentials")
    @MainActor func signInWithEmail() async throws {
        let repo = AuthRepository()
        let email = "signin-\(UUID().uuidString.prefix(6))@test.com".lowercased()
        let password = "TestPass123!"

        // Create first
        let created = try await repo.createAccountWithEmail(email: email, password: password)
        try repo.signOut()

        // Sign in
        let result = try await repo.signInWithEmail(email: email, password: password)
        #expect(result.uid == created.uid)
        #expect(result.email == email)
        #expect(result.providerID == "password")

        // Verify currentAuthResult
        let current = repo.currentAuthResult()
        #expect(current?.uid == result.uid)

        // Clean up
        try repo.signOut()
    }

    @Test("signInWithEmail throws for wrong password")
    @MainActor func signInWithEmailWrongPassword() async throws {
        let repo = AuthRepository()
        let email = "wrongpw-\(UUID().uuidString.prefix(6))@test.com"
        let password = "TestPass123!"

        // Create account
        _ = try await repo.createAccountWithEmail(email: email, password: password)
        try repo.signOut()

        // Try wrong password
        do {
            _ = try await repo.signInWithEmail(email: email, password: "WrongPass!")
            Issue.record("Expected auth error")
        } catch {
            // Firebase Auth should throw an error for wrong password
            #expect(error is NSError)
        }
    }

    @Test("createAccountWithEmail throws for duplicate email")
    @MainActor func createDuplicateAccount() async throws {
        let repo = AuthRepository()
        let email = "dupe-\(UUID().uuidString.prefix(6))@test.com"
        let password = "TestPass123!"

        _ = try await repo.createAccountWithEmail(email: email, password: password)
        try repo.signOut()

        do {
            _ = try await repo.createAccountWithEmail(email: email, password: password)
            Issue.record("Expected auth error for duplicate email")
        } catch {
            #expect(error is NSError)
        }
    }
}

// MARK: - Skip helper

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
