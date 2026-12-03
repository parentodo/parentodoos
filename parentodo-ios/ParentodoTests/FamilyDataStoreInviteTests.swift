import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore invite")
struct FamilyDataStoreInviteTests {
    private struct TestFailure: Error {}

    @MainActor
    private static func makeSUT(
        familyId: String?,
        serverFamilyId: String? = nil
    ) -> (FamilyDataStore, MockFamilyRepository, MockUserRepository) {
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        user.stubbedFamilyId = serverFamilyId
        let store = FamilyDataStore(familyRepo: family, userRepo: user)
        store.familyId = familyId
        return (store, family, user)
    }

    @Test("requireFamilyId returns the family id the store loaded")
    @MainActor func requireFamilyIdReturnsLoadedId() throws {
        let (store, _, _) = Self.makeSUT(familyId: "family-1")

        #expect(try store.requireFamilyId() == "family-1")
    }

    @Test("requireFamilyId refuses a missing or blank family id", arguments: [nil, "", "  \n"] as [String?])
    @MainActor func requireFamilyIdRefusesMissing(familyId: String?) {
        let (store, _, _) = Self.makeSUT(familyId: familyId)

        #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            try store.requireFamilyId()
        }
    }

    @Test("createInvite creates the invite for the loaded family without reading the server")
    @MainActor func createInviteBuildsLink() async throws {
        let (store, family, user) = Self.makeSUT(familyId: "family-1")

        let link = try await store.createInvite(userId: "uid-1")

        #expect(family.capturedInviteFamilyId == "family-1")
        #expect(family.capturedInviteUserId == "uid-1")
        #expect(user.fetchFamilyIdCallCount == 0)
        #expect(link.url == "\(Endpoint.inviteLinkBase)mock-invite-token?c=123456")
    }

    @Test("createInvite reads the server's family id when the store has not loaded")
    @MainActor func createInviteReadsServerFamilyId() async throws {
        let (store, family, user) = Self.makeSUT(familyId: nil, serverFamilyId: "server-family")

        let link = try await store.createInvite(userId: "uid-1")

        #expect(user.fetchFamilyIdCallCount == 1)
        #expect(family.capturedInviteFamilyId == "server-family")
        #expect(link.url == "\(Endpoint.inviteLinkBase)mock-invite-token?c=123456")
    }

    @Test("createInvite without a family anywhere writes nothing")
    @MainActor func createInviteWithoutFamily() async {
        let (store, family, _) = Self.makeSUT(familyId: nil)

        await #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            _ = try await store.createInvite(userId: "uid-1")
        }
        #expect(family.createInviteCalled == false)
    }

    @Test("createInvite rethrows a family lookup failure when the store has not loaded")
    @MainActor func createInviteRethrowsLookupFailure() async {
        let family = MockFamilyRepository()
        let user = MockUserRepository()
        user.stubbedFamilyId = nil
        user.stubbedFetchFamilyIdError = TestFailure()
        let store = FamilyDataStore(familyRepo: family, userRepo: user)

        await #expect(throws: TestFailure.self) {
            _ = try await store.createInvite(userId: "uid-1")
        }
        #expect(family.createInviteCalled == false)
    }
}
