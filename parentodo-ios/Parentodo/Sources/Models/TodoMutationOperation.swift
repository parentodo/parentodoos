import Foundation

/// The only operation document version accepted by the Firestore ABI.
enum TodoMutationOperationSchema {
    static let version = 1
}

/// Closed operation types stored at `family/{familyId}/operations/{operationId}`.
enum TodoMutationKind: String, Codable, CaseIterable, Sendable {
    case guideCreate, statusTransition, scheduleShift, customTodoCreate
    case softDeleteTodo, archiveTodo, restoreTodo, undoDeleteTodo
    case permanentlyDeleteTodo, guideUnsubscribe, guideUpgrade
}

/// An operation can only be queued once, then acknowledged or rejected.
enum TodoMutationState: String, Codable, CaseIterable, Sendable {
    case queued, acknowledged, rejected
}

/// Closed retry and terminal error codes stored in Firestore operation documents.
enum TodoMutationErrorCode: String, Codable, CaseIterable, Sendable {
    case network, server, stale, schema, unauthenticated
    case invalidRequest = "invalid_request"
    case permissionDenied = "permission_denied"
    case notFound = "not_found"
    /// SR-083: the server refused a shift whose result ends before today.
    case scheduleInPast = "schedule_in_past"

    var isRetryable: Bool {
        switch self {
        case .network, .server: true
        case .stale, .scheduleInPast, .invalidRequest, .permissionDenied, .notFound, .schema, .unauthenticated: false
        }
    }
}

enum TodoMutationTerminalMapping: Sendable, Equatable {
    case remainQueued(TodoMutationErrorCode)
    case reject(TodoMutationErrorCode)
}

enum TodoMutationTerminalMapper {
    static func map(_ code: TodoMutationErrorCode) -> TodoMutationTerminalMapping {
        code.isRetryable ? .remainQueued(code) : .reject(code)
    }
}

/// Kept as a typed bridge to the existing lifecycle API.
struct TodoStatusTransitionPayload: Codable, Hashable, Sendable {
    let todoId: String
    let from: TodoStatus
    let to: TodoStatus
    let actorMemberId: String
    let expectedUpdatedAt: Date
    let occurredOn: String?

    init(
        todoId: String = "",
        from: TodoStatus,
        to: TodoStatus,
        actorMemberId: String,
        expectedUpdatedAt: Date,
        occurredOn: String? = nil,
    ) {
        self.todoId = todoId
        self.from = from
        self.to = to
        self.actorMemberId = actorMemberId
        self.expectedUpdatedAt = expectedUpdatedAt
        self.occurredOn = occurredOn
    }

    func withTodoId(_ todoId: String) -> Self {
        Self(
            todoId: todoId,
            from: from,
            to: to,
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt,
            occurredOn: occurredOn
        )
    }

    var isValid: Bool {
        !todoId.isEmpty && from != to && !actorMemberId.isEmpty &&
            (occurredOn.map(CivilDatePolicy.isCanonical) ?? true)
    }
}

enum TodoShiftMode: String, Codable, Hashable, Sendable {
    case soloRelative
    case soloPinned
    case chain
}

struct TodoScheduleShiftPayload: Codable, Hashable, Sendable {
    let targetTodoId: String
    let offset: DateComponents
    let affectedTodoIds: [String]
    let actorMemberId: String
    let expectedUpdatedAtByTodoId: [String: Date]
    let mode: TodoShiftMode

    init(
        targetTodoId: String = "",
        offset: DateComponents,
        affectedTodoIds: [String],
        actorMemberId: String,
        expectedUpdatedAtByTodoId: [String: Date],
        mode: TodoShiftMode = .chain
    ) {
        self.targetTodoId = targetTodoId
        self.offset = offset
        self.affectedTodoIds = affectedTodoIds
        self.actorMemberId = actorMemberId
        self.expectedUpdatedAtByTodoId = expectedUpdatedAtByTodoId
        self.mode = mode
    }

    func withTargetTodoId(_ todoId: String) -> Self {
        Self(
            targetTodoId: todoId,
            offset: offset,
            affectedTodoIds: affectedTodoIds,
            actorMemberId: actorMemberId,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId,
            mode: mode
        )
    }

    var isValid: Bool {
        !targetTodoId.isEmpty && !actorMemberId.isEmpty && !affectedTodoIds.isEmpty &&
            Set(affectedTodoIds).count == affectedTodoIds.count &&
            affectedTodoIds.allSatisfy { !$0.isEmpty } && affectedTodoIds.contains(targetTodoId) &&
            Set(affectedTodoIds) == Set(expectedUpdatedAtByTodoId.keys) &&
            expectedUpdatedAtByTodoId[targetTodoId] != nil && hasOffset
    }

    private var hasOffset: Bool {
        offset.year != nil || offset.month != nil || offset.weekOfYear != nil || offset.day != nil
    }
}

struct TodoCustomTodoCreatePayload: Codable, Hashable, Sendable {
    let title: String
    let memberIds: [String]
    let subjectKind: SubjectKind
    let guideId: String?
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
    let actorMemberId: String
    let selection: TodoDateSelection?
    let today: String?
    let firstWeekday: Int?

    init(
        title: String, memberIds: [String], subjectKind: SubjectKind, guideId: String?,
        windowStart: String, windowEnd: String, precision: Precision, dueAt: Date?,
        actorMemberId: String, selection: TodoDateSelection? = nil,
        today: String? = nil, firstWeekday: Int? = nil
    ) {
        (self.title, self.memberIds, self.subjectKind) = (title, memberIds, subjectKind)
        (self.guideId, self.windowStart, self.windowEnd) = (guideId, windowStart, windowEnd)
        (self.precision, self.dueAt, self.actorMemberId) = (precision, dueAt, actorMemberId)
        (self.selection, self.today, self.firstWeekday) = (selection, today, firstWeekday)
    }

    var isValid: Bool {
        let hasMemberTargets = subjectKind == .member && !memberIds.isEmpty
        let hasNoTargets = subjectKind != .member && memberIds.isEmpty
        guard !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              hasMemberTargets || hasNoTargets, memberIds.allSatisfy({ !$0.isEmpty }),
              guideId == nil || !(guideId?.isEmpty ?? true),
              CivilDatePolicy.isCanonical(windowStart), CivilDatePolicy.isCanonical(windowEnd),
              windowStart <= windowEnd, !actorMemberId.isEmpty else { return false }
        guard let selection else { return true }
        return selection.isValid && (today.map(CivilDatePolicy.isCanonical) ?? false) &&
            (firstWeekday.map { (1...7).contains($0) } ?? false)
    }
}

/// Shared v1 payload shape for the five Todo lifecycle operation types.
struct TodoLifecyclePayload: Codable, Hashable, Sendable {
    let todoId: String
    let actorMemberId: String
    let expectedUpdatedAt: Date

    var isValid: Bool { !todoId.isEmpty && !actorMemberId.isEmpty }
}

struct TodoGuideUnsubscribePayload: Codable, Hashable, Sendable {
    let subscriptionId: String
    let subjectMemberId: String
    let guideId: String
    let guideVersion: Int
    let actorMemberId: String

    let expectedSubscriptionUpdatedAt: Date?

    init(
        subscriptionId: String,
        subjectMemberId: String,
        guideId: String,
        guideVersion: Int,
        actorMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) {
        self.subscriptionId = subscriptionId
        self.subjectMemberId = subjectMemberId
        self.guideId = guideId
        self.guideVersion = guideVersion
        self.actorMemberId = actorMemberId
        self.expectedSubscriptionUpdatedAt = expectedSubscriptionUpdatedAt
    }
    var isValid: Bool {
        !subscriptionId.isEmpty && subscriptionId == "\(guideId)__\(subjectMemberId)" &&
            !subjectMemberId.isEmpty && !guideId.isEmpty && guideVersion > 0 && !actorMemberId.isEmpty
    }
}

struct TodoGuideUpgradePayload: Codable, Hashable, Sendable {
    let subscriptionId: String
    let subjectMemberId: String
    let guideId: String
    let guideVersion: Int
    let toVersion: Int
    let actorMemberId: String
    let expectedSubscriptionUpdatedAt: Date?

    init(
        subscriptionId: String,
        subjectMemberId: String,
        guideId: String,
        guideVersion: Int,
        toVersion: Int,
        actorMemberId: String,
        expectedSubscriptionUpdatedAt: Date? = nil
    ) {
        self.subscriptionId = subscriptionId
        self.subjectMemberId = subjectMemberId
        self.guideId = guideId
        self.guideVersion = guideVersion
        self.toVersion = toVersion
        self.actorMemberId = actorMemberId
        self.expectedSubscriptionUpdatedAt = expectedSubscriptionUpdatedAt
    }

    var isValid: Bool {
        !subscriptionId.isEmpty && subscriptionId == "\(guideId)__\(subjectMemberId)" &&
            !subjectMemberId.isEmpty && !guideId.isEmpty && guideVersion > 0 &&
            toVersion > guideVersion && !actorMemberId.isEmpty
    }
}

/// Every closed Firestore operation type has a dedicated typed payload.
enum TodoMutationPayload: Codable, Equatable, Sendable {
    case guideCreate(TodoGuideCreatePayload)
    case statusTransition(TodoStatusTransitionPayload)
    case scheduleShift(TodoScheduleShiftPayload)
    case customTodoCreate(TodoCustomTodoCreatePayload)
    case softDeleteTodo(TodoLifecyclePayload)
    case archiveTodo(TodoLifecyclePayload)
    case restoreTodo(TodoLifecyclePayload)
    case undoDeleteTodo(TodoLifecyclePayload)
    case permanentlyDeleteTodo(TodoLifecyclePayload)
    case guideUnsubscribe(TodoGuideUnsubscribePayload)
    case guideUpgrade(TodoGuideUpgradePayload)

    var kind: TodoMutationKind {
        switch self {
        case .guideCreate: .guideCreate
        case .statusTransition: .statusTransition
        case .scheduleShift: .scheduleShift
        case .customTodoCreate: .customTodoCreate
        case .softDeleteTodo: .softDeleteTodo
        case .archiveTodo: .archiveTodo
        case .restoreTodo: .restoreTodo
        case .undoDeleteTodo: .undoDeleteTodo
        case .permanentlyDeleteTodo: .permanentlyDeleteTodo
        case .guideUnsubscribe: .guideUnsubscribe
        case .guideUpgrade: .guideUpgrade
        }
    }

    var actorMemberId: String? {
        switch self {
        case .guideCreate: nil
        case .statusTransition(let value): value.actorMemberId
        case .scheduleShift(let value): value.actorMemberId
        case .customTodoCreate(let value): value.actorMemberId
        case .softDeleteTodo(let value), .archiveTodo(let value), .restoreTodo(let value),
                .undoDeleteTodo(let value), .permanentlyDeleteTodo(let value): value.actorMemberId
        case .guideUnsubscribe(let value): value.actorMemberId
        case .guideUpgrade(let value): value.actorMemberId
        }
    }

    var todoId: String? {
        switch self {
        case .statusTransition(let value): value.todoId
        case .scheduleShift(let value): value.targetTodoId
        case .softDeleteTodo(let value), .archiveTodo(let value), .restoreTodo(let value),
                .undoDeleteTodo(let value), .permanentlyDeleteTodo(let value): value.todoId
        case .guideCreate, .customTodoCreate, .guideUnsubscribe, .guideUpgrade: nil
        }
    }

    var expectedUpdatedAt: Date? {
        switch self {
        case .statusTransition(let value): value.expectedUpdatedAt
        case .scheduleShift(let value): value.expectedUpdatedAtByTodoId[value.targetTodoId]
        case .softDeleteTodo(let value), .archiveTodo(let value), .restoreTodo(let value),
                .undoDeleteTodo(let value), .permanentlyDeleteTodo(let value): value.expectedUpdatedAt
        case .guideCreate(let value): value.anchorDate
        case .customTodoCreate, .guideUnsubscribe, .guideUpgrade: nil
        }
    }

    var isValid: Bool {
        switch self {
        case .guideCreate(let value): value.isValid
        case .statusTransition(let value): value.isValid
        case .scheduleShift(let value): value.isValid
        case .customTodoCreate(let value): value.isValid
        case .softDeleteTodo(let value), .archiveTodo(let value), .restoreTodo(let value),
                .undoDeleteTodo(let value), .permanentlyDeleteTodo(let value): value.isValid
        case .guideUnsubscribe(let value): value.isValid
        case .guideUpgrade(let value): value.isValid
        }
    }

    func normalizingTargetTodoId(_ todoId: String) -> Self {
        switch self {
        case .statusTransition(let value) where value.todoId.isEmpty:
            .statusTransition(value.withTodoId(todoId))
        case .scheduleShift(let value) where value.targetTodoId.isEmpty:
            .scheduleShift(value.withTargetTodoId(todoId))
        default: self
        }
    }
}
