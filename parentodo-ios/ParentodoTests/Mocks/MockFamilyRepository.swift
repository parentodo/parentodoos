import Foundation
@testable import Parentodo

@MainActor
final class MockFamilyRepository: FamilyRepositoryProtocol {
    var createFamilyCalled = false
    var capturedBirthDate: Date??
    var stubbedFamilyId = "mock-family-id"
    var stubbedChildMemberIds: [String] = ["mock-child-1"]
    var stubbedNullBirthDateMembers: [[String: Any]] = []

    func createFamily(
        userId: String,
        memberName: String,
        gender: String,
        birthDate: Date?,
        children: [ChildInput]
    ) async throws -> FamilyCreationResult {
        createFamilyCalled = true
        capturedBirthDate = .some(birthDate)
        return FamilyCreationResult(familyId: stubbedFamilyId, childMemberIds: stubbedChildMemberIds)
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        stubbedNullBirthDateMembers
    }

    var createExtendedMemberCalled = false
    var capturedExtendedMemberFamilyId: String?
    var capturedExtendedMemberLabel: String?
    var stubbedExtendedMember = FamilyMemberInfo(
        id: "extended-1",
        name: "Grandma",
        role: MemberRole.extended.rawValue,
        gender: "unknown",
        isBorn: true,
        birthDate: nil
    )

    func createExtendedMember(familyId: String, label: String) async throws -> FamilyMemberInfo {
        createExtendedMemberCalled = true
        capturedExtendedMemberFamilyId = familyId
        capturedExtendedMemberLabel = label
        return stubbedExtendedMember
    }

    // MARK: - Invite stubs

    var createInviteCalled = false
    var stubbedInviteResult = InviteResult(token: "mock-invite-token", shortCode: "123456")
    var joinFamilyCalled = false
    var stubbedJoinFamilyError: Error?
    var stubbedJoinFamilyResult = JoinFamilyResult(
        familyId: "mock-family-id",
        parentMemberId: "mock-parent-1",
        childMemberIds: ["mock-child-1"]
    )
    var stubbedInvite: Invite?

    func createInvite(familyId: String, userId: String) async throws -> InviteResult {
        createInviteCalled = true
        return stubbedInviteResult
    }

    func lookupInvite(token: String) async throws -> Invite? {
        stubbedInvite
    }

    func lookupInviteByShortCode(_ code: String) async throws -> Invite? {
        stubbedInvite
    }

    func joinFamily(
        familyId: String,
        userId: String,
        inviteToken: String,
        children: [ChildInput]
    ) async throws -> JoinFamilyResult {
        joinFamilyCalled = true
        if let stubbedJoinFamilyError { throw stubbedJoinFamilyError }
        return stubbedJoinFamilyResult
    }

    var archiveMemberCalled = false
    var restoreMemberCalled = false
    var departParentCalled = false
    var departParentError: Error?
    var capturedArchivedMemberId: String?
    var capturedArchivedByUserId: String?
    var capturedArchiveReason: String?
    var capturedRestoredMemberId: String?
    var capturedRestoreTodos: Bool?
    var capturedExpectedMemberRevision: Int?
    var capturedDepartedMemberId: String?
    var capturedDepartedUserId: String?

    func archiveMember(familyId: String, memberId: String, userId: String, reason: String) async throws {
        archiveMemberCalled = true
        capturedArchivedMemberId = memberId
        capturedArchivedByUserId = userId
        capturedArchiveReason = reason
    }

    func restoreMember(
        familyId: String,
        memberId: String,
        restoreTodos: Bool,
        expectedMemberRevision: Int
    ) async throws -> MemberRestoreReply {
        restoreMemberCalled = true
        capturedRestoredMemberId = memberId
        capturedRestoreTodos = restoreTodos
        capturedExpectedMemberRevision = expectedMemberRevision
        onRestoreMember?()
        if let restoreMemberError { throw restoreMemberError }
        return restoreMemberReply
    }
    var restoreMemberError: Error?
    var restoreMemberReply: MemberRestoreReply = .restored
    var onRestoreMember: (() -> Void)?

    func departParent(familyId: String, memberId: String, userId: String) async throws {
        departParentCalled = true
        if let departParentError { throw departParentError }
        capturedDepartedMemberId = memberId
        capturedDepartedUserId = userId
    }

    var capturedBirthDateUpdate: (familyId: String, memberId: String, birthDate: Date, anchors: [MemberAnchor])?

    func updateMemberBirthDate(
        familyId: String,
        memberId: String,
        birthDate: Date,
        anchors: [MemberAnchor]
    ) async throws {
        capturedBirthDateUpdate = (familyId, memberId, birthDate, anchors)
    }
}
