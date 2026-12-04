import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

@Suite("UserRepository Integration", .serialized, .tags(.integration))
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
        try await repo.createOrUpdateUser(from: fixture.auth)
        let data = try #require(try await UserRepository.firestoreDB.collection("users").document(fixture.uid).getDocument().data())
        #expect(data["uid"] as? String == fixture.uid)
        #expect(data["email"] as? String == fixture.email)
        #expect(data["onboarded"] as? Bool == false)
    }

    @Test("createOrUpdateUser stores no login location or tracking consent")
    @MainActor func storesNoLocationOrTrackingFields() async throws {
        let fixture = try await makeAuthenticatedUserFixture(prefix: "integ-nolocation")
        defer { fixture.signOut() }
        let repo = UserRepository()
        let doc = UserRepository.firestoreDB.collection("users").document(fixture.uid)
        for step in ["create", "update"] {
            try await repo.createOrUpdateUser(from: fixture.auth)
            let data = try #require(try await doc.getDocument().data(), "\(step)")
            for key in ["lastLoginCity", "lastLoginCountry", "attConsentStatus"] {
                #expect(data[key] == nil, "\(step): \(key)")
            }
        }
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
}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
