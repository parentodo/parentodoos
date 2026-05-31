import Foundation

// MARK: - Custom Todo Creation

extension FamilyDataStore {

    // swiftlint:disable:next function_parameter_count
    func createCustomTodos(
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind = .family,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?
    ) async throws {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Family not loaded. Please try again."]
            )
        }
        try await todoRepo.createCustomTodos(
            familyId: familyId,
            title: title,
            memberIds: memberIds,
            subjectKind: subjectKind,
            guideId: guideId,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt
        )
    }
}
