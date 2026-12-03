import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore invite")
struct FamilyDataStoreInviteTests {
    @MainActor
    private static func makeSUT(familyId: String?) -> (FamilyDataStore, MockFamilyRepository) {
        let family = MockFamilyRepository()
        let store = FamilyDataStore(familyRepo: family, userRepo: MockUserRepository())
        store.familyId = familyId
        return (store, family)
    }

    @Test("requireFamilyId returns the family id the store loaded")
    @MainActor func requireFamilyIdReturnsLoadedId() throws {
        let (store, _) = Self.makeSUT(familyId: "family-1")

        #expect(try store.requireFamilyId() == "family-1")
    }

    @Test("requireFamilyId refuses a missing or blank family id", arguments: [nil, "", "  \n"] as [String?])
    @MainActor func requireFamilyIdRefusesMissing(familyId: String?) {
        let (store, _) = Self.makeSUT(familyId: familyId)

        #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            try store.requireFamilyId()
        }
    }

    @Test("createInvite creates the invite for the store's family and returns its share link")
    @MainActor func createInviteBuildsLink() async throws {
        let (store, family) = Self.makeSUT(familyId: "family-1")

        let link = try await store.createInvite(userId: "uid-1")

        #expect(family.capturedInviteFamilyId == "family-1")
        #expect(family.capturedInviteUserId == "uid-1")
        let prefix = "\(ParentodoApp.inviteBaseURL)\(ParentodoApp.invitePath)"
        #expect(link.url == "\(prefix)mock-invite-token?c=123456")
    }

    @Test("createInvite without a family writes nothing")
    @MainActor func createInviteWithoutFamily() async {
        let (store, family) = Self.makeSUT(familyId: nil)

        await #expect(throws: FamilyDataStoreLifecycleError.familyUnavailable) {
            _ = try await store.createInvite(userId: "uid-1")
        }
        #expect(family.createInviteCalled == false)
    }
}
