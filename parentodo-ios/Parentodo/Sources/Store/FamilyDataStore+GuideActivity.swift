import Foundation

extension FamilyDataStore {
    // MARK: - Activity Feed

    func loadActivityFeed(
        startDate: Date,
        endDate: Date,
        limit: Int = 50
    ) async {
        guard let familyId else { return }
        let requestID = UUID()
        activityFeedRequestID = requestID
        activityFeedError = nil
        isActivityFeedLoading = true
        defer {
            if activityFeedRequestID == requestID {
                isActivityFeedLoading = false
            }
        }
        do {
            let loaded = try await todoRepo.fetchActivityFeed(
                familyId: familyId,
                startDate: startDate,
                endDate: endDate,
                limit: limit
            )
            guard activityFeedRequestID == requestID else { return }
            activityFeed = loaded
        } catch {
            guard activityFeedRequestID == requestID else { return }
            lastError = error.localizedDescription
            activityFeedError = error.localizedDescription
            CrashLogger.debugLog("[FamilyDataStore] loadActivityFeed error: \(error)")
        }
    }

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
