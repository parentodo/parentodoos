import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("UserRepository Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct UserRepositoryIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else { throw EmulatorSkip() }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("createOrUpdateUser creates a new user document")
    @MainActor func createNewUser() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-user")
        defer { fixture.signOut() }
        let repo = UserRepository()
        try await repo.createOrUpdateUser(from: fixture.auth, loginCity: "Seoul", loginCountry: "Korea")
        let data = try #require(try await UserRepository.firestoreDB.collection("users").document(fixture.uid).getDocument().data())
        #expect(data["uid"] as? String == fixture.uid)
        #expect(data["email"] as? String == fixture.email)
        #expect(data["onboarded"] as? Bool == false)
        #expect(data["lastLoginCity"] as? String == "Seoul")
        #expect(data["lastLoginCountry"] as? String == "Korea")
    }

    @Test("createOrUpdateUser updates an existing user document")
    @MainActor func updateExistingUser() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-update")
        defer { fixture.signOut() }
        let repo = UserRepository()
        try await repo.createOrUpdateUser(from: fixture.auth, loginCity: "Tokyo", loginCountry: "Japan")
        try await repo.createOrUpdateUser(from: fixture.auth, loginCity: "Osaka", loginCountry: "Japan")
        let data = try #require(try await UserRepository.firestoreDB.collection("users").document(fixture.uid).getDocument().data())
        #expect(data["lastLoginCity"] as? String == "Osaka")
    }

    @Test("createOrUpdateUser with nil city and country omits those fields")
    @MainActor func createUserNilGeo() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-nilgeo")
        defer { fixture.signOut() }
        try await UserRepository().createOrUpdateUser(from: fixture.auth, loginCity: nil, loginCountry: nil)
        let data = try #require(try await UserRepository.firestoreDB.collection("users").document(fixture.uid).getDocument().data())
        #expect(data["lastLoginCity"] == nil)
        #expect(data["lastLoginCountry"] == nil)
    }

    @Test("fetchFamilyId returns nil for user with NSNull family_id")
    @MainActor func fetchFamilyIdNil() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-famnil")
        defer { fixture.signOut() }
        #expect(try await UserRepository().fetchFamilyId(uid: fixture.uid) == nil)
    }

    @Test("fetchFamilyId returns family ID after canonical family bootstrap")
    @MainActor func fetchFamilyIdSet() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "integ-famset")
        defer { fixture.signOut() }
        #expect(try await UserRepository().fetchFamilyId(uid: fixture.uid) == fixture.familyId)
    }

    @Test("setOnboarded flips onboarded to true")
    @MainActor func setOnboarded() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-onboard")
        defer { fixture.signOut() }
        let repo = UserRepository()
        #expect(await repo.checkOnboarded(uid: fixture.uid) == false)
        try await repo.setOnboarded(uid: fixture.uid)
        #expect(await repo.checkOnboarded(uid: fixture.uid) == true)
    }

    @Test("checkOnboarded returns false for nonexistent user")
    @MainActor func checkOnboardedMissing() async {
        #expect(await UserRepository().checkOnboarded(uid: "nonexistent-\(UUID().uuidString)") == false)
    }

    @Test("updateATTStatus writes exact attConsentStatus field")
    @MainActor func updateATTStatus() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-att")
        defer { fixture.signOut() }
        try await UserRepository().updateATTStatus(uid: fixture.uid, status: "authorized")
        let data = try #require(try await UserRepository.firestoreDB.collection("users").document(fixture.uid).getDocument().data())
        #expect(data["attConsentStatus"] as? String == "authorized")
    }
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
