import Testing
import Foundation
import FirebaseFirestore
@testable import Parentodo

// MARK: - MockAuthRepository Protocol Conformance Tests


@Suite("FamilyRepository Protocol — creation and invite")
struct FamilyRepositoryCreationProtocolTests {

    @Test("MockFamilyRepository conforms to FamilyRepositoryProtocol")
    @MainActor func conformance() {
        let mock = MockFamilyRepository()
        let _: any FamilyRepositoryProtocol = mock
        #expect(mock.createFamilyCalled == false)
    }
    @Test("createFamily tracks call and returns stubbed ID")
    @MainActor func createFamily() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedFamilyId = "new-family"
        let result = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: nil, children: []
        )
        #expect(mock.createFamilyCalled == true)
        #expect(result.familyId == "new-family")
    }
    @Test("createFamily captures birthDate")
    @MainActor func createFamilyBirthDate() async throws {
        let mock = MockFamilyRepository()
        let date = Date()
        _ = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: date, children: []
        )
        if case .some(let inner) = mock.capturedBirthDate {
            #expect(inner == date)
        } else {
            Issue.record("capturedBirthDate should be set")
        }
    }
    @Test("createFamily with children")
    @MainActor func createFamilyWithChildren() async throws {
        let mock = MockFamilyRepository()
        let children = [
            ChildInput(name: "Yu", gender: "Boy", birthDate: Date(), isBorn: true),
            ChildInput(name: "Aki", gender: "Girl", birthDate: Date(), isBorn: true)
        ]
        _ = try await mock.createFamily(
            userId: "uid", memberName: "Mom", gender: "female",
            birthDate: nil, children: children
        )
        #expect(mock.createFamilyCalled == true)
    }
    @Test("createInvite tracks call and returns result")
    @MainActor func createInvite() async throws {
        let mock = MockFamilyRepository()
        let result = try await mock.createInvite(familyId: "fam", userId: "uid")
        #expect(mock.createInviteCalled == true)
        #expect(result.token == "mock-invite-token")
        #expect(result.shortCode == "123456")
    }
    @Test("lookupInvite returns stubbed invite")
    @MainActor func lookupInvite() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedInvite = Invite(
            token: "tok", familyId: "fam", shortCode: "123456",
            createdBy: "uid", expiresAt: Date(timeIntervalSinceNow: 86400), used: false
        )
        let invite = try await mock.lookupInvite(token: "tok")
        #expect(invite?.familyId == "fam")
    }
    @Test("lookupInvite returns nil when no stubbed invite")
    @MainActor func lookupInviteNil() async throws {
        let mock = MockFamilyRepository()
        let invite = try await mock.lookupInvite(token: "nonexistent")
        #expect(invite == nil)
    }
    @Test("lookupInviteByShortCode returns stubbed invite")
    @MainActor func lookupByCode() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedInvite = Invite(
            token: "tok", familyId: "fam", shortCode: "654321",
            createdBy: "uid", expiresAt: Date(timeIntervalSinceNow: 86400), used: false
        )
        let invite = try await mock.lookupInviteByShortCode("654321")
        #expect(invite?.shortCode == "654321")
    }
    @Test("joinFamily tracks call")
    @MainActor func joinFamily() async throws {
        let mock = MockFamilyRepository()
        mock.stubbedJoinFamilyResult = JoinFamilyResult(
            familyId: "fam",
            parentMemberId: "parent",
            childMemberIds: ["child"]
        )
        let result = try await mock.joinFamily(familyId: "fam", userId: "uid", inviteToken: "tok", children: [])
        #expect(mock.joinFamilyCalled == true)
        #expect(result.childMemberIds == ["child"])
    }
}
