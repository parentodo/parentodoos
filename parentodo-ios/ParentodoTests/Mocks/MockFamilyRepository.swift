import Foundation
@testable import Parentodo

@MainActor
final class MockFamilyRepository: FamilyRepositoryProtocol {
    var createFamilyCalled = false
    var capturedBirthDate: Date?? = nil
    var stubbedFamilyId = "mock-family-id"
    var stubbedNullBirthDateMembers: [[String: Any]] = []

    func createFamily(userId: String, memberName: String, gender: String, birthDate: Date?, children: [ChildInput]) async throws -> String {
        createFamilyCalled = true
        capturedBirthDate = .some(birthDate)
        return stubbedFamilyId
    }

    func fetchMembersWithNullBirthDate(familyId: String) async throws -> [[String: Any]] {
        stubbedNullBirthDateMembers
    }

    // MARK: - Invite stubs

    var createInviteCalled = false
    var stubbedInviteToken = "mock-invite-token"
    var joinFamilyCalled = false
    var stubbedInvite: Invite?

    func createInvite(familyId: String, userId: String) async throws -> String {
        createInviteCalled = true
        return stubbedInviteToken
    }

    func lookupInvite(token: String) async throws -> Invite? {
        stubbedInvite
    }

    func lookupInviteByShortCode(_ code: String) async throws -> Invite? {
        stubbedInvite
    }

    func joinFamily(familyId: String, userId: String, inviteToken: String, children: [ChildInput]) async throws {
        joinFamilyCalled = true
    }
}
