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
        Self.unsupportedTodoSchedulingComponents.compactMap { name, keyPath in
            self[keyPath: keyPath] == nil ? nil : name
        }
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
    let title: String
    let guideId: String?
    let guideItemId: String?
    let subscriptionId: String?
    let subjectKind: SubjectKind
    let subjectMemberId: String?
    let status: TodoStatus
    let windowStart: Date
    let windowEnd: Date
    let precision: Precision
    let dueAt: Date?

    init(
        title: String,
        guideId: String? = nil,
        guideItemId: String? = nil,
        subscriptionId: String? = nil,
        subjectKind: SubjectKind,
        subjectMemberId: String?,
        status: TodoStatus,
        windowStart: Date,
        windowEnd: Date,
        precision: Precision,
        dueAt: Date?
    ) {
        self.title = title
        self.guideId = guideId
        self.guideItemId = guideItemId
        self.subscriptionId = subscriptionId
        self.subjectKind = subjectKind
        self.subjectMemberId = subjectMemberId
        self.status = status
        self.windowStart = windowStart
        self.windowEnd = windowEnd
        self.precision = precision
        self.dueAt = dueAt
    }
}

enum TodoActivityKind: String, Codable, CaseIterable, Sendable {
    case created
    case completed
    case skipped
    case archived
    case deleted
    case shifted
    case restored
}

struct TodoActivity: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let todoId: String
    let kind: TodoActivityKind
    let actorMemberId: String?
    let occurredAt: Date
    let previousSnapshot: TodoSnapshot?
    let nextSnapshot: TodoSnapshot?
}

// MARK: - Todo persistence validation

struct TodoContract: Identifiable, Codable, Equatable, Sendable {
    let id: String
    let guideId: String?
    let guideItemId: String?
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
        guideItemId: String?,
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
        self.guideItemId = guideItemId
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
    case memberSubjectRequiresMemberId
    case onlyMemberSubjectCanStoreMemberId
    case anchorDrivenTodoRequiresAnchorRef
    case floatingTodoRequiresPinnedWindow
    case pinnedWindowStartAfterEnd
    case unsupportedDateComponents(context: String, fields: [String])
}

private extension Array where Element == TodoValidationError {
    mutating func appendUnsupportedFields(from components: DateComponents?, context: String) {
        guard let fields = components?.unsupportedTodoSchedulingFields,
              !fields.isEmpty else { return }
        append(.unsupportedDateComponents(context: context, fields: fields))
    }
}
