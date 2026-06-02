import Foundation

// MARK: - Todo mutation actor resolution

extension FamilyDataStore {
    func currentActorMemberId() throws -> String {
        guard let currentUserId else {
            throw actorResolutionError(
                code: 2,
                message: "Unable to save this Todo change because the signed-in user is missing."
            )
        }
        return try actorMemberId(for: currentUserId)
    }

    func actorMemberId(for userId: String) throws -> String {
        guard let memberId = parentMembers.first(where: { $0.userId == userId })?.id else {
            throw actorResolutionError(
                code: 3,
                message: "Unable to save this Todo change because the active parent member is missing."
            )
        }
        return memberId
    }

    private func actorResolutionError(code: Int, message: String) -> NSError {
        NSError(
            domain: "FamilyDataStore",
            code: code,
            userInfo: [NSLocalizedDescriptionKey: message]
        )
    }
}
