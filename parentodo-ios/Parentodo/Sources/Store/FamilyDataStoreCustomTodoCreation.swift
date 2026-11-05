import Foundation

// MARK: - Custom Todo Creation

struct CustomTodoCreationRequest {
    let title: String
    let memberIds: [String]
    let subjectKind: SubjectKind
    let guideId: String?
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
}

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

    func createCustomTodos(request: CustomTodoCreationRequest) async throws {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    "Family not loaded. Please try again."]
            )
        }
        let actorMemberId = try currentActorMemberId()
        let todoRequest = TodoCustomTodoRequest(
            title: request.title,
            memberIds: request.memberIds,
            subjectKind: request.subjectKind,
            guideId: request.guideId,
            windowStart: request.windowStart,
            windowEnd: request.windowEnd,
            precision: request.precision,
            dueAt: request.dueAt,
            actorMemberId: actorMemberId
        )
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            request: todoRequest
        )
        try validateCustomTodoSubjectMembers(
            memberIds: request.memberIds,
            subjectKind: request.subjectKind
        )
        try await todoRepo.createCustomTodos(familyId: familyId, request: todoRequest)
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
