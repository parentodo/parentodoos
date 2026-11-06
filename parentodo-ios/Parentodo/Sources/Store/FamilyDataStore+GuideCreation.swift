import Foundation

extension FamilyDataStore {
    // MARK: - Guide Creation

    func createFromGuide(guide: Guide, memberId: String, anchorDate: Date) async throws {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Family not loaded. Please try again."]
            )
        }
        let actorMemberId = try currentActorMemberId()
        try TodoCreateMutationValidator.validateGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId
        )
        try await todoRepo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: anchorDate,
            actorMemberId: actorMemberId
        )
    }
}
