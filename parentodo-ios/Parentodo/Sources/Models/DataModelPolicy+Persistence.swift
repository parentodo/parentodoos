import Foundation

struct TodoActivity: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let actorMemberId: String?
    let actorName: String?
    let action: TodoActivityAction
    let targetFamilyId: String?
    let targetMemberIds: [String]
    let targetSubscriptionIds: [String]
    let targetTodoIds: [String]
    let previousStatus: TodoStatus?
    let beforeSnapshot: [TodoSnapshot]
    let afterSnapshot: [TodoSnapshot]
    let recalculationSummary: TodoActivityRecalculationSummary?
    let createdAt: Date

    init(
        id: String,
        actorMemberId: String?,
        actorName: String? = nil,
        action: TodoActivityAction,
        targetFamilyId: String? = nil,
        targetMemberIds: [String] = [],
        targetSubscriptionIds: [String] = [],
        targetTodoIds: [String],
        previousStatus: TodoStatus? = nil,
        beforeSnapshot: [TodoSnapshot],
        afterSnapshot: [TodoSnapshot],
        recalculationSummary: TodoActivityRecalculationSummary? = nil,
        createdAt: Date
    ) {
        self.id = id
        self.actorMemberId = actorMemberId
        self.actorName = actorName
        self.action = action
        self.targetFamilyId = targetFamilyId
        self.targetMemberIds = targetMemberIds
        self.targetSubscriptionIds = targetSubscriptionIds
        self.targetTodoIds = targetTodoIds
        self.previousStatus = previousStatus
        self.beforeSnapshot = beforeSnapshot
        self.afterSnapshot = afterSnapshot
        self.recalculationSummary = recalculationSummary
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, actorMemberId, actorName, action, targetFamilyId, targetMemberIds, targetSubscriptionIds
        case targetTodoIds, previousStatus, beforeSnapshot, afterSnapshot, recalculationSummary, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            actorMemberId: try c.decodeIfPresent(String.self, forKey: .actorMemberId),
            actorName: try c.decodeIfPresent(String.self, forKey: .actorName),
            action: try c.decode(TodoActivityAction.self, forKey: .action),
            targetFamilyId: try c.decodeIfPresent(String.self, forKey: .targetFamilyId),
            targetMemberIds: try c.decodeIfPresent([String].self, forKey: .targetMemberIds) ?? [],
            targetSubscriptionIds: try c.decodeIfPresent([String].self, forKey: .targetSubscriptionIds) ?? [],
            targetTodoIds: try c.decode([String].self, forKey: .targetTodoIds),
            previousStatus: try c.decodeIfPresent(TodoStatus.self, forKey: .previousStatus),
            beforeSnapshot: try c.decode([TodoSnapshot].self, forKey: .beforeSnapshot),
            afterSnapshot: try c.decode([TodoSnapshot].self, forKey: .afterSnapshot),
            recalculationSummary: try c.decodeIfPresent(
                TodoActivityRecalculationSummary.self,
                forKey: .recalculationSummary
            ),
            createdAt: try c.decode(Date.self, forKey: .createdAt)
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(actorMemberId, forKey: .actorMemberId)
        try c.encodeIfPresent(actorName, forKey: .actorName)
        try c.encode(action, forKey: .action)
        try c.encodeIfPresent(targetFamilyId, forKey: .targetFamilyId)
        try c.encode(targetMemberIds, forKey: .targetMemberIds)
        try c.encode(targetSubscriptionIds, forKey: .targetSubscriptionIds)
        try c.encode(targetTodoIds, forKey: .targetTodoIds)
        try c.encodeIfPresent(previousStatus, forKey: .previousStatus)
        try c.encode(beforeSnapshot, forKey: .beforeSnapshot)
        try c.encode(afterSnapshot, forKey: .afterSnapshot)
        try c.encodeIfPresent(recalculationSummary, forKey: .recalculationSummary)
        try c.encode(createdAt, forKey: .createdAt)
    }
}
struct TodoActivityRecalculationSummary: Codable, Equatable, Sendable {
    let targetCount: Int
    let changedCount: Int
    let noopCount: Int
    let skippedCount: Int

    init(targetCount: Int = 0, changedCount: Int = 0, noopCount: Int = 0, skippedCount: Int = 0) {
        self.targetCount = targetCount
        self.changedCount = changedCount
        self.noopCount = noopCount
        self.skippedCount = skippedCount
    }

    private enum CodingKeys: String, CodingKey {
        case targetCount, changedCount, noopCount, skippedCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            targetCount: try c.decodeIfPresent(Int.self, forKey: .targetCount) ?? 0,
            changedCount: try c.decodeIfPresent(Int.self, forKey: .changedCount) ?? 0,
            noopCount: try c.decodeIfPresent(Int.self, forKey: .noopCount) ?? 0,
            skippedCount: try c.decodeIfPresent(Int.self, forKey: .skippedCount) ?? 0
        )
    }
}

// MARK: - Todo persistence validation

struct TodoContract: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String?
    let subscriptionId: String?
    let title: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let anchorRef: AnchorRef?
    let anchorOffset: DateComponents?
    let scheduleRule: ScheduleRule?
    let shiftIntent: ShiftIntent
    let status: TodoStatus

    init(
        id: String,
        guideId: String?,
        subscriptionId: String? = nil,
        title: String,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        anchorRef: AnchorRef?,
        anchorOffset: DateComponents?,
        scheduleRule: ScheduleRule?,
        shiftIntent: ShiftIntent,
        status: TodoStatus
    ) {
        self.id = id
        self.guideId = guideId
        self.subscriptionId = subscriptionId
        self.title = title
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.anchorRef = anchorRef
        self.anchorOffset = anchorOffset
        self.scheduleRule = scheduleRule
        self.shiftIntent = shiftIntent
        self.status = status
    }

    func validationErrors() -> [TodoValidationError] {
        var errors: [TodoValidationError] = []
        appendIdentityErrors(to: &errors)
        appendSubjectErrors(to: &errors)
        appendAnchorErrors(to: &errors)
        appendDateComponentErrors(to: &errors)
        return errors
    }

    func validatePersistence() throws {
        if let firstError = validationErrors().first {
            throw firstError
        }
    }

    private func appendIdentityErrors(to errors: inout [TodoValidationError]) {
        if id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.blankTodoId)
        }
        if title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.blankTodoTitle)
        }
    }

    private func appendSubjectErrors(to errors: inout [TodoValidationError]) {
        if subjectKind == .member && subjectMemberId == nil {
            errors.append(.memberSubjectRequiresMemberId)
        }
        if subjectKind != .member && subjectMemberId != nil {
            errors.append(.onlyMemberSubjectCanStoreMemberId)
        }
    }

    private func appendAnchorErrors(to errors: inout [TodoValidationError]) {
        let hasAnchorDrivenSchedule = scheduleRule != nil || anchorOffset != nil
        if let anchorRef,
           anchorRef.ownerMemberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            errors.append(.anchorRefRequiresOwnerMemberId)
        }
        if hasAnchorDrivenSchedule && anchorRef == nil {
            errors.append(.anchorDrivenTodoRequiresAnchorRef)
        }
        if !hasAnchorDrivenSchedule && !shiftIntent.isPinned {
            errors.append(.floatingTodoRequiresPinnedWindow)
        }
        if case .pinned(let start, let end, _) = shiftIntent,
           start > end {
            errors.append(.pinnedWindowStartAfterEnd)
        }
    }

    private func appendDateComponentErrors(to errors: inout [TodoValidationError]) {
        errors.appendUnsupportedFields(from: anchorOffset, context: "anchorOffset")
        errors.appendUnsupportedFields(from: scheduleRule?.distance, context: "scheduleRule.distance")
        errors.appendUnsupportedFields(from: scheduleRule?.minIntervalFromPrevious, context: "scheduleRule.minInterval")
        if case .relativeOffset(let offset) = shiftIntent {
            errors.appendUnsupportedFields(from: offset, context: "shiftIntent.relativeOffset")
        }
    }
}

enum TodoValidationError: Error, Equatable, Sendable {
    case blankTodoId
    case blankTodoTitle
    case memberSubjectRequiresMemberId
    case onlyMemberSubjectCanStoreMemberId
    case anchorDrivenTodoRequiresAnchorRef
    case anchorRefRequiresOwnerMemberId
    case floatingTodoRequiresPinnedWindow
    case pinnedWindowStartAfterEnd
    case unsupportedDateComponents(context: String, fields: [String])
}

extension TodoValidationError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .blankTodoId:
            return "Unable to create a valid Todo ID. Please try again."
        case .blankTodoTitle:
            return "Enter a Todo title before saving."
        case .memberSubjectRequiresMemberId:
            return "Choose a member, Family, or Undetermined before saving this Todo."
        case .onlyMemberSubjectCanStoreMemberId:
            return "Only member Todos can include a selected member."
        case .anchorDrivenTodoRequiresAnchorRef:
            return "Guide Todos require a valid anchor member before saving."
        case .anchorRefRequiresOwnerMemberId:
            return "Guide Todos require a valid anchor owner member before saving."
        case .floatingTodoRequiresPinnedWindow:
            return "Choose a date before saving this Todo."
        case .pinnedWindowStartAfterEnd:
            return "Todo schedule start must be on or before the end date."
        case .unsupportedDateComponents(let context, let fields):
            return "\(context) uses unsupported schedule fields: \(fields.joined(separator: ", "))."
        }
    }
}

private extension Array where Element == TodoValidationError {
    mutating func appendUnsupportedFields(from components: DateComponents?, context: String) {
        guard let fields = components?.unsupportedTodoSchedulingFields,
              !fields.isEmpty else { return }
        append(.unsupportedDateComponents(context: context, fields: fields))
    }
}
