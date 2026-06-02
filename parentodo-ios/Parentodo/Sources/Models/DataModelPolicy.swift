import Foundation

// MARK: - Member and anchor policy

enum MemberRole: String, Codable, CaseIterable, Sendable {
    case parent
    case child
    case extended
}

enum AnchorKind: String, Codable, CaseIterable, Sendable {
    case birthDate = "birth_date"
    case dueDate = "due_date"
    case schoolEntryDate = "school_entry_date"
    case weddingDate = "wedding_date"
}

struct MemberAnchor: Codable, Equatable, Sendable {
    let memberId: String
    let kind: AnchorKind
    let date: Date
}

struct AnchorRef: Codable, Equatable, Sendable {
    let memberId: String
    let kind: AnchorKind
}

enum SubjectKind: String, Codable, CaseIterable, Sendable {
    case member
    case family
    case undetermined
}

// MARK: - Scheduling policy

enum ShiftIntent: Codable, Equatable, Sendable {
    case none
    case relativeOffset(DateComponents)
    case pinned(windowStart: Date, windowEnd: Date, precision: Precision)

    private enum CodingKeys: String, CodingKey {
        case kind, offset, windowStart, windowEnd, precision
    }

    private enum Kind: String, Codable {
        case none, relativeOffset, pinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .none:
            self = .none
        case .relativeOffset:
            self = .relativeOffset(try container.decode(DateComponents.self, forKey: .offset))
        case .pinned:
            self = .pinned(
                windowStart: try container.decode(Date.self, forKey: .windowStart),
                windowEnd: try container.decode(Date.self, forKey: .windowEnd),
                precision: try container.decode(Precision.self, forKey: .precision)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .none:
            try container.encode(Kind.none, forKey: .kind)
        case .relativeOffset(let offset):
            try container.encode(Kind.relativeOffset, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .pinned(let windowStart, let windowEnd, let precision):
            try container.encode(Kind.pinned, forKey: .kind)
            try container.encode(windowStart, forKey: .windowStart)
            try container.encode(windowEnd, forKey: .windowEnd)
            try container.encode(precision, forKey: .precision)
        }
    }
}

extension DateComponents {
    static var todoSchedulingComponentNames: [String] {
        ["year", "month", "weekOfYear", "day"]
    }

    private static var unsupportedTodoSchedulingComponents: [(String, KeyPath<DateComponents, Int?>)] {
        [
            ("era", \.era),
            ("hour", \.hour),
            ("minute", \.minute),
            ("second", \.second),
            ("nanosecond", \.nanosecond),
            ("weekday", \.weekday),
            ("weekdayOrdinal", \.weekdayOrdinal),
            ("quarter", \.quarter),
            ("weekOfMonth", \.weekOfMonth),
            ("yearForWeekOfYear", \.yearForWeekOfYear)
        ]
    }

    var unsupportedTodoSchedulingFields: [String] {
        var fields: [String] = []
        if let calendar, calendar.identifier != .gregorian {
            fields.append("calendar")
        }
        if timeZone != nil {
            fields.append("timeZone")
        }
        fields.append(contentsOf: Self.unsupportedTodoSchedulingComponents.compactMap { name, keyPath in
            self[keyPath: keyPath] == nil ? nil : name
        })
        return fields
    }

    var usesOnlyTodoSchedulingFields: Bool {
        unsupportedTodoSchedulingFields.isEmpty
    }

    func addingTodoSchedulingFields(_ other: DateComponents) -> DateComponents {
        var result = DateComponents()
        result.year = combined(year, other.year)
        result.month = combined(month, other.month)
        result.weekOfYear = combined(weekOfYear, other.weekOfYear)
        result.day = combined(day, other.day)
        return result
    }

    func applyingAsSingleTodoOffset(to date: Date, calendar: Calendar = Calendar(identifier: .gregorian)) -> Date? {
        guard usesOnlyTodoSchedulingFields else { return nil }
        return calendar.date(byAdding: self, to: date)
    }

    private func combined(_ lhs: Int?, _ rhs: Int?) -> Int? {
        let value = (lhs ?? 0) + (rhs ?? 0)
        return value == 0 ? nil : value
    }
}

// MARK: - Guide subscription and todo audit policy

struct GuideSubscription: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let anchorRef: AnchorRef?
    let guideVersion: Int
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
            return ".todoPinned"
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
    let targetTodoIds: [String]
    let beforeSnapshot: [TodoSnapshot]
    let afterSnapshot: [TodoSnapshot]
    let createdAt: Date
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
        if hasAnchorDrivenSchedule && anchorRef == nil {
            errors.append(.anchorDrivenTodoRequiresAnchorRef)
        }
        if !hasAnchorDrivenSchedule && !shiftIntent.isPinned {
            errors.append(.floatingTodoRequiresPinnedWindow)
        }
        if case .pinned(let windowStart, let windowEnd, _) = shiftIntent,
           windowStart > windowEnd {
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

extension ShiftIntent {
    var isPinned: Bool {
        if case .pinned = self { return true }
        return false
    }
}

enum TodoValidationError: Error, Equatable, Sendable {
    case blankTodoId
    case blankTodoTitle
    case memberSubjectRequiresMemberId
    case onlyMemberSubjectCanStoreMemberId
    case anchorDrivenTodoRequiresAnchorRef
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
