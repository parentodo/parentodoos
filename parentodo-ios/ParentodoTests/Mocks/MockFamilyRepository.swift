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
}
