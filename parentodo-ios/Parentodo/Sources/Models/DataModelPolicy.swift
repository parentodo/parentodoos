import Foundation

// MARK: - Member and anchor policy

enum MemberRole: String, Codable, CaseIterable, Sendable {
    case parent
    case child
    case extended
}
struct MemberAnchor: Codable, Equatable, Sendable {
    let memberId: String
    let kind: AnchorKind
    let date: Date
}
enum SubjectKind: String, Codable, CaseIterable, Sendable {
    case member
    case family
    case undetermined
}
// MARK: - Guide subscription and todo audit policy

struct GuideSubscription: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let anchorRef: AnchorRef?
    let guideVersion: Int
    let revisionDate: Date?
    let startedAt: Date
    let unsubscribedAt: Date?
    let pendingUpgradeTo: Int?
    let approvedAt: Date?

    init(
        id: String,
        guideId: String,
        subjectKind: SubjectKind = .member,
        subjectMemberId: String?,
        anchorRef: AnchorRef?,
        guideVersion: Int,
        startedAt: Date,
        revisionDate: Date? = nil,
        unsubscribedAt: Date? = nil,
        pendingUpgradeTo: Int? = nil,
        approvedAt: Date? = nil
    ) {
        self.id = id
        self.guideId = guideId
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.anchorRef = anchorRef
        self.guideVersion = guideVersion
        self.revisionDate = revisionDate
        self.startedAt = startedAt
        self.unsubscribedAt = unsubscribedAt
        self.pendingUpgradeTo = pendingUpgradeTo
        self.approvedAt = approvedAt
    }

    var isActive: Bool {
        unsubscribedAt == nil
    }

    var isUpgradePending: Bool {
        pendingUpgradeTo != nil
    }

    func unsubscribed(at date: Date) -> Self {
        Self(
            id: id,
            guideId: guideId,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            guideVersion: guideVersion,
            startedAt: startedAt,
            revisionDate: revisionDate,
            unsubscribedAt: date,
            pendingUpgradeTo: pendingUpgradeTo,
            approvedAt: approvedAt
        )
    }

    func approvingPendingUpgrade(at date: Date) -> Self {
        Self(
            id: id,
            guideId: guideId,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: anchorRef,
            guideVersion: pendingUpgradeTo ?? guideVersion,
            startedAt: startedAt,
            revisionDate: revisionDate,
            unsubscribedAt: unsubscribedAt,
            pendingUpgradeTo: nil,
            approvedAt: date
        )
    }
}

struct TodoSnapshot: Codable, Equatable, Sendable {
    let todoId: String
    let title: String
    let status: TodoStatus
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let shiftIntent: ShiftIntent
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let guideId: String?
    let guideVersion: Int?
    let subscriptionId: String?
    let updatedBy: String?
    let completedBy: String?
    let completedAt: Date?

    init(
        todoId: String,
        title: String,
        status: TodoStatus,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        shiftIntent: ShiftIntent,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        guideId: String? = nil,
        guideVersion: Int? = nil,
        subscriptionId: String? = nil,
        updatedBy: String? = nil,
        completedBy: String? = nil,
        completedAt: Date? = nil
    ) {
        self.todoId = todoId
        self.title = title
        self.status = status
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.shiftIntent = shiftIntent
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.guideId = guideId
        self.guideVersion = guideVersion
        self.subscriptionId = subscriptionId
        self.updatedBy = updatedBy
        self.completedBy = completedBy
        self.completedAt = completedAt
    }
}

enum TodoActivityAction: Codable, CaseIterable, RawRepresentable, Sendable {
    case todoCreated
    case todoDone
    case todoUndone
    case todoSkipped
    case todoShifted
    case todoPinned
    case todoArchived
    case todoRestored
    case todoHardDeleted
    case memberArchived
    case memberDeleted
    case memberRestored
    case subscriptionSubscribed
    case subscriptionUnsubscribed
    case guideUpgradeApplied
    case chainShiftConflict

    static let allCases: [TodoActivityAction] = [
        .todoCreated,
        .todoDone,
        .todoUndone,
        .todoSkipped,
        .todoShifted,
        .todoPinned,
        .todoArchived,
        .todoRestored,
        .todoHardDeleted,
        .memberArchived,
        .memberDeleted,
        .memberRestored,
        .subscriptionSubscribed,
        .subscriptionUnsubscribed,
        .guideUpgradeApplied,
        .chainShiftConflict
    ]

    /// Deprecated aliases kept so older tests/call-sites compile while the
    /// Firestore wire value follows the integration-test source of truth.
    static let todoCompleted: Self = .todoDone
    static let todoUncompleted: Self = .todoUndone
    static let todoReschedule: Self = .todoShifted
    static let todoChainShift: Self = .todoShifted

    init?(rawValue: String) {
        switch rawValue {
        case ".todoCreated", "todoCreated":
            self = .todoCreated
        case ".todoDone", "todoDone", "todoCompleted", ".todoCompleted":
            self = .todoDone
        case ".todoUndone", "todoUndone", "todoUncompleted", ".todoUncompleted":
            self = .todoUndone
        case ".todoSkipped", "todoSkipped":
            self = .todoSkipped
        case ".todoShifted", "todoShifted", "todoReschedule", ".todoReschedule",
             "todoChainShift", ".todoChainShift":
            self = .todoShifted
        case ".todoPinned", "todoPinned":
            self = .todoPinned
        case ".todoArchived", "todoArchived":
            self = .todoArchived
        case ".todoRestored", "todoRestored":
            self = .todoRestored
        case ".todoHardDeleted", "todoHardDeleted":
            self = .todoHardDeleted
        case ".memberArchived", "memberArchived":
            self = .memberArchived
        case ".memberDeleted", "memberDeleted":
            self = .memberDeleted
        case ".memberRestored", "memberRestored":
            self = .memberRestored
        case ".subscriptionSubscribed", "subscriptionSubscribed":
            self = .subscriptionSubscribed
        case ".subscriptionUnsubscribed", "subscriptionUnsubscribed":
            self = .subscriptionUnsubscribed
        case ".guideUpgradeApplied", "guideUpgradeApplied", "guideMigrationApplied", ".guideMigrationApplied":
            self = .guideUpgradeApplied
        case ".chainShiftConflict", "chainShiftConflict":
            self = .chainShiftConflict
        default:
            return nil
        }
    }

    var rawValue: String {
        switch self {
        case .todoCreated:
            return ".todoCreated"
        case .todoDone:
            return ".todoDone"
        case .todoUndone:
            return ".todoUndone"
        case .todoSkipped:
            return ".todoSkipped"
        case .todoShifted:
            return ".todoShifted"
        case .todoPinned:
            return ".todoShifted"
        case .todoArchived:
            return ".todoArchived"
        case .todoRestored:
            return ".todoRestored"
        case .todoHardDeleted:
            return ".todoHardDeleted"
        case .memberArchived:
            return ".memberArchived"
        case .memberDeleted:
            return ".memberDeleted"
        case .memberRestored:
            return ".memberRestored"
        case .subscriptionSubscribed:
            return ".subscriptionSubscribed"
        case .subscriptionUnsubscribed:
            return ".subscriptionUnsubscribed"
        case .guideUpgradeApplied:
            return ".guideUpgradeApplied"
        case .chainShiftConflict:
            return ".chainShiftConflict"
        }
    }
}

struct TodoActivity: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let actorMemberId: String?
    let action: TodoActivityAction
    let targetFamilyId: String?
    let targetMemberIds: [String]
    let targetSubscriptionIds: [String]
    let targetTodoIds: [String]
    let previousStatus: TodoStatus?
    let beforeSnapshot: [TodoSnapshot]
    let afterSnapshot: [TodoSnapshot]
    let createdAt: Date

    init(
        id: String,
        actorMemberId: String?,
        action: TodoActivityAction,
        targetFamilyId: String? = nil,
        targetMemberIds: [String] = [],
        targetSubscriptionIds: [String] = [],
        targetTodoIds: [String],
        previousStatus: TodoStatus? = nil,
        beforeSnapshot: [TodoSnapshot],
        afterSnapshot: [TodoSnapshot],
        createdAt: Date
    ) {
        self.id = id
        self.actorMemberId = actorMemberId
        self.action = action
        self.targetFamilyId = targetFamilyId
        self.targetMemberIds = targetMemberIds
        self.targetSubscriptionIds = targetSubscriptionIds
        self.targetTodoIds = targetTodoIds
        self.previousStatus = previousStatus
        self.beforeSnapshot = beforeSnapshot
        self.afterSnapshot = afterSnapshot
        self.createdAt = createdAt
    }

    private enum CodingKeys: String, CodingKey {
        case id, actorMemberId, action, targetFamilyId, targetMemberIds, targetSubscriptionIds
        case targetTodoIds, previousStatus, beforeSnapshot, afterSnapshot, createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            actorMemberId: try c.decodeIfPresent(String.self, forKey: .actorMemberId),
            action: try c.decode(TodoActivityAction.self, forKey: .action),
            targetFamilyId: try c.decodeIfPresent(String.self, forKey: .targetFamilyId),
            targetMemberIds: try c.decodeIfPresent([String].self, forKey: .targetMemberIds) ?? [],
            targetSubscriptionIds: try c.decodeIfPresent([String].self, forKey: .targetSubscriptionIds) ?? [],
            targetTodoIds: try c.decode([String].self, forKey: .targetTodoIds),
            previousStatus: try c.decodeIfPresent(TodoStatus.self, forKey: .previousStatus),
            beforeSnapshot: try c.decode([TodoSnapshot].self, forKey: .beforeSnapshot),
            afterSnapshot: try c.decode([TodoSnapshot].self, forKey: .afterSnapshot),
            createdAt: try c.decode(Date.self, forKey: .createdAt)
        )
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encodeIfPresent(actorMemberId, forKey: .actorMemberId)
        try c.encode(action, forKey: .action)
        try c.encodeIfPresent(targetFamilyId, forKey: .targetFamilyId)
        try c.encode(targetMemberIds, forKey: .targetMemberIds)
        try c.encode(targetSubscriptionIds, forKey: .targetSubscriptionIds)
        try c.encode(targetTodoIds, forKey: .targetTodoIds)
        try c.encodeIfPresent(previousStatus, forKey: .previousStatus)
        try c.encode(beforeSnapshot, forKey: .beforeSnapshot)
        try c.encode(afterSnapshot, forKey: .afterSnapshot)
        try c.encode(createdAt, forKey: .createdAt)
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
