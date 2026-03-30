import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - UserRepository Integration Tests (Firebase Emulator)

@Suite("UserRepository Integration", .serialized, .tags(.integration))
struct UserRepositoryIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        // Route UserRepository to the emulator's default database
        await MainActor.run { UserRepository.useEmulators = true }
        try await EmulatorSetup.clearFirestore()
    }

    // MARK: - createOrUpdateUser

    @Test("createOrUpdateUser creates a new user document")
    @MainActor func createNewUser() async throws {
        let repo = UserRepository()
        let uid = "integ-user-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "test@example.com",
            displayName: "Test User", photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: "Seoul", loginCountry: "Korea")

        // Verify document was written
        let db = Firestore.firestore(database: UserRepository.databaseName)
        let snapshot = try await db.collection("users").document(uid).getDocument()
        #expect(snapshot.exists)
        let data = snapshot.data()
        #expect(data?["uid"] as? String == uid)
        #expect(data?["email"] as? String == "test@example.com")
        #expect(data?["onboarded"] as? Bool == false)
        #expect(data?["lastLoginCity"] as? String == "Seoul")
        #expect(data?["lastLoginCountry"] as? String == "Korea")
        #expect(data?["locale"] as? String == Locale.current.identifier)
    }

    @Test("createOrUpdateUser updates an existing user document")
    @MainActor func updateExistingUser() async throws {
        let repo = UserRepository()
        let uid = "integ-update-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "first@example.com",
            displayName: nil, photoURL: nil, providerID: "google.com"
        )

        // Create
        try await repo.createOrUpdateUser(from: authResult, loginCity: "Tokyo", loginCountry: "Japan")

        // Update (same uid, different city)
        try await repo.createOrUpdateUser(from: authResult, loginCity: "Osaka", loginCountry: "Japan")

        let db = Firestore.firestore(database: UserRepository.databaseName)
        let snapshot = try await db.collection("users").document(uid).getDocument()
        let data = snapshot.data()
        // Email should remain from creation (update only touches mutable fields)
        #expect(data?["email"] as? String == "first@example.com")
        #expect(data?["lastLoginCity"] as? String == "Osaka")
    }

    @Test("createOrUpdateUser with nil city and country omits those fields")
    @MainActor func createUserNilGeo() async throws {
        let repo = UserRepository()
        let uid = "integ-nilgeo-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "nogeo@example.com",
            displayName: nil, photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: nil, loginCountry: nil)

        let db = Firestore.firestore(database: UserRepository.databaseName)
        let snapshot = try await db.collection("users").document(uid).getDocument()
        let data = snapshot.data()
        #expect(data?["lastLoginCity"] == nil)
        #expect(data?["lastLoginCountry"] == nil)
    }

    // MARK: - fetchFamilyId

    @Test("fetchFamilyId returns nil for user with NSNull family_id")
    @MainActor func fetchFamilyIdNil() async throws {
        let repo = UserRepository()
        let uid = "integ-famnil-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "fam@example.com",
            displayName: nil, photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: nil, loginCountry: nil)
        let familyId = try await repo.fetchFamilyId(uid: uid)
        #expect(familyId == nil)
    }

    @Test("fetchFamilyId returns family ID after manual set")
    @MainActor func fetchFamilyIdSet() async throws {
        let repo = UserRepository()
        let uid = "integ-famset-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "fam2@example.com",
            displayName: nil, photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: nil, loginCountry: nil)

        // Manually set family_id
        let db = Firestore.firestore(database: UserRepository.databaseName)
        try await db.collection("users").document(uid).updateData(["family_id": "fam-ABC"])

        let familyId = try await repo.fetchFamilyId(uid: uid)
        #expect(familyId == "fam-ABC")
    }

    // MARK: - setOnboarded / checkOnboarded

    @Test("setOnboarded flips onboarded to true")
    @MainActor func setOnboarded() async throws {
        let repo = UserRepository()
        let uid = "integ-onboard-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "ob@example.com",
            displayName: nil, photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: nil, loginCountry: nil)

        // Should start as false
        let before = await repo.checkOnboarded(uid: uid)
        #expect(before == false)

        try await repo.setOnboarded(uid: uid)

        let after = await repo.checkOnboarded(uid: uid)
        #expect(after == true)
    }

    @Test("checkOnboarded returns false for nonexistent user")
    @MainActor func checkOnboardedMissing() async {
        let repo = UserRepository()
        let result = await repo.checkOnboarded(uid: "nonexistent-\(UUID().uuidString)")
        #expect(result == false)
    }

    // MARK: - updateATTStatus

    @Test("updateATTStatus writes attConsentStatus field")
    @MainActor func updateATTStatus() async throws {
        let repo = UserRepository()
        let uid = "integ-att-\(UUID().uuidString.prefix(8))"
        let authResult = AuthResult(
            uid: uid, email: "att@example.com",
            displayName: nil, photoURL: nil, providerID: "password"
        )

        try await repo.createOrUpdateUser(from: authResult, loginCity: nil, loginCountry: nil)
        try await repo.updateATTStatus(uid: uid, status: "authorized")

        let db = Firestore.firestore(database: UserRepository.databaseName)
        let snapshot = try await db.collection("users").document(uid).getDocument()
        #expect(snapshot.data()?["attConsentStatus"] as? String == "authorized")
    }
}

// MARK: - Skip helper

/// Thrown when the Firebase emulator is not running, to skip integration tests.
private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
