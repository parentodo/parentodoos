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
        let familyId = try requireFamilyId()
        let result = try await familyRepo.createInvite(familyId: familyId, userId: userId)
        return InviteLink(url: "\(Endpoint.inviteLinkBase)\(result.token)?c=\(result.shortCode)")
    }
}
