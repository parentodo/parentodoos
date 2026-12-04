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
    private(set) var checkOnboardedUIDs: [String] = []

    // MARK: - Protocol

    func createOrUpdateUser(from authResult: AuthResult) async throws {
        createOrUpdateUserCalled = true
        if let error = stubbedError { throw error }
    }

    func checkOnboarded(uid: String) async -> Bool {
        checkOnboardedUIDs.append(uid)
        return stubbedOnboarded
    }

    func setOnboarded(uid: String) async throws {
        setOnboardedCalled = true
        if let error = stubbedError { throw error }
    }

    var stubbedAccountDeletionRequested = false
    var stubbedAccountDeletionCheckError: Error?

    func isAccountDeletionRequested(uid: String) async throws -> Bool {
        if let error = stubbedAccountDeletionCheckError { throw error }
        return stubbedAccountDeletionRequested
    }

    /// One entry per requestAccountDeletion call, in order.
    var accountDeletionResponses: [Result<AccountDeletionResponse, Error>] = []
    private(set) var accountDeletionRequests: [AppleRevocation] = []

    func requestAccountDeletion(appleRevocation: AppleRevocation) async throws -> AccountDeletionResponse {
        let index = accountDeletionRequests.count
        accountDeletionRequests.append(appleRevocation)
        guard index < accountDeletionResponses.count else { return .completed([]) }
        return try accountDeletionResponses[index].get()
    }

    var stubbedFamilyId: String? = "mock-family-id"
    var stubbedFetchFamilyIdError: Error?
    var fetchFamilyIdCallCount = 0
    var fetchFamilyIdGate: (@MainActor () async -> Void)?

    func fetchFamilyId(uid: String) async throws -> String? {
        fetchFamilyIdCallCount += 1
        await fetchFamilyIdGate?()
        if let stubbedFetchFamilyIdError { throw stubbedFetchFamilyIdError }
        return stubbedFamilyId
    }
}
