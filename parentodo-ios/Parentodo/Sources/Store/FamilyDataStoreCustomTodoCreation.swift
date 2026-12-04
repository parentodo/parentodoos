import Foundation

// MARK: - Custom Todo Creation

struct CustomTodoCreationRequest: Sendable {
    let title: String
    let memberIds: [String]
    let subjectKind: SubjectKind
    let guideId: String?
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
    let selection: TodoDateSelection?
    let today: String?
    let firstWeekday: Int?

    init(
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        selection: TodoDateSelection? = nil,
        today: String? = nil,
        firstWeekday: Int? = nil
    ) {
        self.title = title
        self.memberIds = memberIds
        self.subjectKind = subjectKind
        self.guideId = guideId
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.dueAt = dueAt
        self.selection = selection
        self.today = today
        self.firstWeekday = firstWeekday
    }
}

extension CustomTodoCreationRequest {
    /// A Custom Todo has no Guide, so a form-built request never claims one.
    init(
        title: String,
        memberIds: [String],
        subjectKind: SubjectKind,
        window: ResolvedWindow,
        selection: TodoDateSelection?,
        today: String?,
        firstWeekday: Int?
    ) {
        self.init(
            title: title,
            memberIds: memberIds,
            subjectKind: subjectKind,
            guideId: nil,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: window.dueAt,
            selection: selection,
            today: today,
            firstWeekday: firstWeekday
        )
    }

    /// The exact-day Siri capture's request, built from the resolver's outcome.
    init(title: String, capture: ExactCaptureResolver.ResolvedCapture) {
        self.init(
            title: title,
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: capture.window.windowStart,
            windowEnd: capture.window.windowEnd,
            precision: capture.window.precision,
            dueAt: nil,
            selection: capture.selection,
            today: capture.today,
            firstWeekday: capture.firstWeekday
        )
    }
}

extension FamilyDataStore {

    func createExtendedMember(label: String) async throws -> FamilyMemberInfo {
        guard let familyId else {
            throw NSError(
                domain: "FamilyDataStore", code: 1,
                userInfo: [NSLocalizedDescriptionKey:
                    ErrorText.familyNotLoaded]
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
                    ErrorText.familyNotLoaded]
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
            actorMemberId: actorMemberId,
            selection: request.selection,
            today: request.today,
            firstWeekday: request.firstWeekday
        )
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            request: todoRequest
        )
        try TodoCreateMutationValidator.validateCustomTodoSubjectMembers(
            subjectKind: request.subjectKind,
            memberIds: request.memberIds,
            activeMemberIds: Set(subjectMembers.map(\.id))
        )
        try await todoRepo.createCustomTodos(familyId: familyId, request: todoRequest)
    }
}
