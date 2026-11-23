import Foundation

extension FamilyDataStore {
    // MARK: - Guide Creation

    func createFromGuide(guide: Guide, memberId: String, anchorDate: Date) async throws {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    ErrorText.familyNotLoaded]
            )
        }
        let actorMemberId = try currentActorMemberId()
        try TodoCreateMutationValidator.validateGuideCreate(
            familyId: familyId,
            guide: guide,
            memberId: memberId
        )
        // SR-029 (Q-11): items whose window already ended are not created.
        let unendedGuide = GuideCreationItems.unended(guide, anchorDate: anchorDate, today: clock().isoDateString)
        guard !unendedGuide.items.isEmpty else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey: ErrorText.guideItemsAllEnded]
            )
        }
        try await todoRepo.createFromGuide(
            familyId: familyId,
            guide: unendedGuide,
            memberId: memberId,
            anchorDate: anchorDate,
            actorMemberId: actorMemberId
        )
    }
}
