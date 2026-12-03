import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyOnboardingService")
struct FamilyOnboardingServiceTests {
    private struct LookupFailure: Error {}
    private struct SubmitFailure: Error {}

    private static let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)

    private static let invite = Invite(
        token: "token-1",
        familyId: "family-1",
        shortCode: "123456",
        createdBy: "uid-1",
        expiresAt: Date(timeIntervalSince1970: 2_000_000_000),
        used: false
    )

    @MainActor
    private static func makeSUT(
        store: FamilyDataStore = FamilyDataStore(todoRepo: MockTodoRepository()),
        family: MockFamilyRepository = MockFamilyRepository(),
        user: MockUserRepository = MockUserRepository()
    ) -> (FamilyOnboardingService, MockFamilyRepository, MockUserRepository, FamilyDataStore) {
        let service = FamilyOnboardingService(familyRepository: family, userRepository: user, store: store)
        return (service, family, user, store)
    }

    @Test("lookupInvite(token:) returns the invite the repository finds for the token")
    @MainActor func lookupTokenFound() async throws {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedInvite = Self.invite

        let found = try await service.lookupInvite(token: "token-1")

        #expect(found?.familyId == "family-1")
        #expect(family.capturedLookupToken == "token-1")
    }

    @Test("lookupInvite(shortCode:) returns the invite the repository finds for the code")
    @MainActor func lookupShortCodeFound() async throws {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedInvite = Self.invite

        let found = try await service.lookupInvite(shortCode: "123456")

        #expect(found?.token == "token-1")
        #expect(family.capturedLookupShortCode == "123456")
    }

    @Test("lookupInvite(shortCode:) returns nil when no invite carries the code")
    @MainActor func lookupNotFound() async throws {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedInvite = nil

        let found = try await service.lookupInvite(shortCode: "000000")

        #expect(found == nil)
        #expect(family.capturedLookupShortCode == "000000")
    }

    @Test("lookupInvite(shortCode:) rethrows the repository error")
    @MainActor func lookupError() async {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedLookupError = LookupFailure()

        await #expect(throws: LookupFailure.self) {
            _ = try await service.lookupInvite(shortCode: "123456")
        }
    }

    @Test("joinOrCreateFamily joins with the invite when both token and family id are present")
    @MainActor func joinWithInvite() async throws {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedJoinFamilyResult = JoinFamilyResult(
            familyId: "joined-family",
            parentMemberId: "parent-1",
            childMemberIds: ["child-1"]
        )
        let children = [ChildInput(name: "Yu", gender: "Boy", birthDate: Self.fixedDate, isBorn: true)]

        let result = try await service.joinOrCreateFamily(
            uid: "uid-1",
            parentName: "  Parent  ",
            inviteToken: "token-1",
            inviteFamilyId: "family-1",
            children: children
        )

        #expect(family.joinFamilyCalled)
        #expect(family.createFamilyCalled == false)
        #expect(family.capturedJoinFamilyId == "family-1")
        #expect(family.capturedJoinInviteToken == "token-1")
        #expect(family.capturedJoinUserId == "uid-1")
        #expect(family.capturedJoinChildren.count == 1)
        #expect(result.familyId == "joined-family")
        #expect(result.childMemberIds == ["child-1"])
    }

    @Test("joinOrCreateFamily creates a family with a trimmed parent name when there is no invite")
    @MainActor func createWithoutInvite() async throws {
        let (service, family, _, _) = Self.makeSUT()
        family.stubbedFamilyId = "new-family"
        family.stubbedChildMemberIds = ["child-1"]
        let children = [ChildInput(name: "Yu", gender: "Boy", birthDate: Self.fixedDate, isBorn: true)]

        let result = try await service.joinOrCreateFamily(
            uid: "uid-1",
            parentName: "  Parent  ",
            inviteToken: nil,
            inviteFamilyId: nil,
            children: children
        )

        #expect(family.createFamilyCalled)
        #expect(family.joinFamilyCalled == false)
        #expect(family.capturedCreateFamilyUserId == "uid-1")
        #expect(family.capturedCreateFamilyMemberName == "Parent")
        #expect(family.capturedCreateFamilyChildren.count == 1)
        #expect(result.familyId == "new-family")
    }

    @Test("completeOnboarding prepares the store and marks the user onboarded")
    @MainActor func completeCreate() async throws {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let family = MockFamilyRepository()
        family.stubbedFamilyId = "new-family"
        family.stubbedChildMemberIds = []
        let user = MockUserRepository()
        let (service, _, _, _) = Self.makeSUT(store: store, family: family, user: user)

        try await service.completeOnboarding(Self.request(children: [
            Child(name: "Yu", birthday: "2023/06/15", gender: .male, avatarStyle: .toddlerBoy)
        ]))

        #expect(family.createFamilyCalled)
        #expect(store.familyId == "new-family")
        #expect(user.setOnboardedCalled)
    }

    @Test("completeOnboarding rethrows the invite error a join fails with")
    @MainActor func completeJoinError() async {
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.inviteExpired
        let (service, _, _, _) = Self.makeSUT(family: family)

        await #expect(throws: InviteError.self) {
            try await service.completeOnboarding(Self.request(inviteToken: "token-1", inviteFamilyId: "family-1"))
        }
    }

    @Test("completeOnboarding adopts the existing family when the join says already in family")
    @MainActor func completeAdopts() async throws {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let user = MockUserRepository()
        user.stubbedFamilyId = "existing-family"
        let (service, _, _, _) = Self.makeSUT(store: store, family: family, user: user)

        try await service.completeOnboarding(Self.request(inviteToken: "token-1", inviteFamilyId: "family-1"))

        #expect(store.familyId == "existing-family")
        #expect(user.setOnboardedCalled)
    }

    @Test("completeOnboarding refuses an adoption with no resolvable family")
    @MainActor func completeAdoptWithoutFamily() async {
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let user = MockUserRepository()
        user.stubbedFamilyId = nil
        let (service, _, _, _) = Self.makeSUT(family: family, user: user)

        do {
            try await service.completeOnboarding(Self.request(inviteToken: "token-1", inviteFamilyId: "family-1"))
            Issue.record("expected an adoption without a family to fail")
        } catch FamilyOnboardingError.alreadyInFamilyWithoutFamily {
        } catch {
            Issue.record("expected alreadyInFamilyWithoutFamily, got \(error)")
        }
    }

    @Test("an adoption read failure wraps the error as an adoption failure")
    @MainActor func completeAdoptReadFailure() async {
        let family = MockFamilyRepository()
        family.stubbedJoinFamilyError = InviteError.alreadyInFamily
        let user = MockUserRepository()
        user.stubbedFetchFamilyIdError = SubmitFailure()
        let (service, _, _, _) = Self.makeSUT(family: family, user: user)

        do {
            try await service.completeOnboarding(Self.request(inviteToken: "token-1", inviteFamilyId: "family-1"))
            Issue.record("expected an adoption failure")
        } catch FamilyOnboardingError.adoptionFailed {
        } catch {
            Issue.record("expected adoptionFailed, got \(error)")
        }
    }

    @Test("a create failure other than an invite error propagates")
    @MainActor func completeCreateFailure() async {
        let family = MockFamilyRepository()
        family.stubbedCreateFamilyError = SubmitFailure()
        let (service, _, _, _) = Self.makeSUT(family: family)

        await #expect(throws: SubmitFailure.self) {
            try await service.completeOnboarding(Self.request())
        }
    }

    private static func request(
        children: [Child] = [],
        inviteToken: String? = nil,
        inviteFamilyId: String? = nil
    ) -> OnboardingRequest {
        OnboardingRequest(
            uid: "uid-1",
            parentName: "Parent",
            children: children,
            selectedGuideIDs: [],
            inviteToken: inviteToken,
            inviteFamilyId: inviteFamilyId
        )
    }
}
