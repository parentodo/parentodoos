import Foundation
@testable import Parentodo

@MainActor
final class MockUserRepository: UserRepositoryProtocol {

    // MARK: - Stubbed return values

    var stubbedOnboarded = false
    var stubbedError: Error?

    // MARK: - Call tracking

    var createOrUpdateUserCalled = false
    var setOnboardedCalled = false

    // MARK: - Protocol

    func createOrUpdateUser(from authResult: AuthResult) async throws {
        createOrUpdateUserCalled = true
        if let error = stubbedError { throw error }
    }

    func checkOnboarded(uid: String) async -> Bool {
        stubbedOnboarded
    }

    func setOnboarded(uid: String) async throws {
        setOnboardedCalled = true
        if let error = stubbedError { throw error }
    }

    var stubbedFamilyId: String? = "mock-family-id"
    var fetchFamilyIdCallCount = 0
    var fetchFamilyIdGate: (@MainActor () async -> Void)?

    func fetchFamilyId(uid: String) async throws -> String? {
        fetchFamilyIdCallCount += 1
        await fetchFamilyIdGate?()
        return stubbedFamilyId
    }
}
