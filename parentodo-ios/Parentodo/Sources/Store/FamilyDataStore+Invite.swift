import Foundation

struct InviteLink: Equatable, Sendable {
    let url: String
}

extension FamilyDataStore {
    func requireFamilyId() throws -> String {
        guard let familyId, !familyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FamilyDataStoreLifecycleError.familyUnavailable
        }
        return familyId
    }

    func createInvite(userId: String) async throws -> InviteLink {
        let familyId = try await inviteFamilyId(userId: userId)
        let result = try await familyRepo.createInvite(familyId: familyId, userId: userId)
        return InviteLink(url: "\(Endpoint.inviteLinkBase)\(result.token)?c=\(result.shortCode)")
    }

    /// Settings can ask for an invite before the store has loaded the family.
    private func inviteFamilyId(userId: String) async throws -> String {
        if let known = try? requireFamilyId() { return known }
        guard let fetched = try await userRepo.fetchFamilyId(uid: userId),
              !fetched.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FamilyDataStoreLifecycleError.familyUnavailable
        }
        return fetched
    }
}
