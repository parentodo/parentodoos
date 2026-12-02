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
        // SR-029 (Q-11): items whose window already ended are not created. A Guide with
        // nothing left adds nothing and leaves a notice (S-6); onboarding passes such Guides,
        // and the assignment screen disables Save for them. This runs before the GR-05 anchor and
        // GR-10 range checks, which only the drain makes, so an all-ended add with another anchor
        // shows S-6 here, while the same add queued earlier and sent late is refused.
        let timeZone = calendar().timeZone
        let unendedGuide = GuideCreationItems.unended(
            guide,
            anchorDate: anchorDate,
            today: clock().isoDateString(in: timeZone),
            timeZone: timeZone
        )
        guard !unendedGuide.items.isEmpty else {
            guideEndedNotices.record(
                GuideEndedNotice(familyId: familyId, guideId: guide.id, guideTitle: guide.displayTitle)
            )
            return
        }
        try await todoRepo.createFromGuide(
            familyId: familyId,
            guide: unendedGuide,
            memberId: memberId,
            anchorDate: anchorDate,
            actorMemberId: actorMemberId
        )
    }

    /// S-6: the first Guide add of this family that created nothing and is not yet dismissed.
    var guideEndedNotice: GuideEndedNotice? {
        familyId.flatMap(guideEndedNotices.pending(familyId:))
    }

    func dismissGuideEndedNotice() {
        guard let guideEndedNotice else { return }
        guideEndedNotices.dismiss(guideEndedNotice)
    }
}
