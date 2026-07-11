import Foundation

// MARK: - Custom Todo Creation

extension FamilyDataStore {

    func createExtendedMember(label: String) async throws -> FamilyMemberInfo {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Family not loaded. Please try again."]
            )
        }
        let member = try await familyRepo.createExtendedMember(familyId: familyId, label: label)
        members.append(member)
        return member
    }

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
        let actorMemberId = try currentActorMemberId()
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            title: title,
            memberIds: memberIds,
            subjectKind: subjectKind,
            guideId: guideId,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            actorMemberId: actorMemberId
        )
        try validateCustomTodoSubjectMembers(memberIds: memberIds, subjectKind: subjectKind)
        try await todoRepo.createCustomTodos(
            familyId: familyId,
            request: TodoCustomTodoRequest(
                title: title,
                memberIds: memberIds,
                subjectKind: subjectKind,
                guideId: guideId,
                windowStart: windowStart,
                windowEnd: windowEnd,
                precision: precision,
                dueAt: dueAt,
                actorMemberId: actorMemberId
            )
        )
    }

    private func validateCustomTodoSubjectMembers(
        memberIds: [String],
        subjectKind: SubjectKind
    ) throws {
        guard subjectKind == .member else { return }
        let activeSubjectMemberIds = Set(subjectMembers.map(\.id))
        guard memberIds.allSatisfy({ activeSubjectMemberIds.contains($0) }) else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Choose an active family member before saving."]
            )
        }
    }
}
