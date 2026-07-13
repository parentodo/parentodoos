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

    var isRetryable: Bool {
        switch self {
        case .network, .server: true
        case .stale, .invalidRequest, .permissionDenied, .notFound, .schema, .unauthenticated: false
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

    init(
        todoId: String = "",
        from: TodoStatus,
        to: TodoStatus,
        actorMemberId: String,
        expectedUpdatedAt: Date
    ) {
        self.todoId = todoId
        self.from = from
        self.to = to
        self.actorMemberId = actorMemberId
        self.expectedUpdatedAt = expectedUpdatedAt
    }

    func withTodoId(_ todoId: String) -> Self {
        Self(
            todoId: todoId,
            from: from,
            to: to,
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt
        )
    }

    var isValid: Bool { !todoId.isEmpty && from != to && !actorMemberId.isEmpty }
}

struct TodoScheduleShiftPayload: Codable, Hashable, Sendable {
    let targetTodoId: String
    let offset: DateComponents
    let affectedTodoIds: [String]
    let actorMemberId: String
    let expectedUpdatedAtByTodoId: [String: Date]

    init(
        targetTodoId: String = "",
        offset: DateComponents,
        affectedTodoIds: [String],
        actorMemberId: String,
        expectedUpdatedAtByTodoId: [String: Date]
    ) {
        self.targetTodoId = targetTodoId
        self.offset = offset
        self.affectedTodoIds = affectedTodoIds
        self.actorMemberId = actorMemberId
        self.expectedUpdatedAtByTodoId = expectedUpdatedAtByTodoId
    }

    func withTargetTodoId(_ todoId: String) -> Self {
        Self(
            targetTodoId: todoId,
            offset: offset,
            affectedTodoIds: affectedTodoIds,
            actorMemberId: actorMemberId,
            expectedUpdatedAtByTodoId: expectedUpdatedAtByTodoId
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

    var isValid: Bool {
        let hasMemberTargets = subjectKind == .member && !memberIds.isEmpty
        let hasNoTargets = subjectKind != .member && memberIds.isEmpty
        return !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
            (hasMemberTargets || hasNoTargets) && memberIds.allSatisfy { !$0.isEmpty } &&
            (guideId == nil || !(guideId?.isEmpty ?? true)) &&
            CivilDatePolicy.isCanonical(windowStart) && CivilDatePolicy.isCanonical(windowEnd) &&
            windowStart <= windowEnd && !actorMemberId.isEmpty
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

/// A complete, create-only Todo snapshot carried by a `guideCreate` operation.
struct TodoGuideTodoCreate: Codable, Equatable, Sendable, Identifiable {
    let id: String
    let title: String
    let guideId: String
    let sourceGuideId: String
    let sourceGuideItemId: String
    let subscriptionId: String
    let guideVersion: Int
    let subjectMemberId: String
    let anchorRef: AnchorRef
    let scheduleRule: ScheduleRule
    let sortOrder: Int
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let taskType: TaskType?

    var todo: Todo {
        Todo(
            id: id, guideId: guideId, sourceGuideItemId: sourceGuideItemId, subscriptionId: subscriptionId,
            title: title, subjectKindOverride: .member, subjectMemberIdOverride: subjectMemberId,
            anchorRef: anchorRef, anchorOffset: nil, scheduleRule: scheduleRule, shiftIntent: .none,
            guideVersion: guideVersion, sortOrder: sortOrder, windowStart: windowStart, windowEnd: windowEnd,
            precision: precision, dueAt: nil, memo: nil, status: .pending, updatedAt: nil, updatedBy: nil,
            completedBy: nil, completedAt: nil, taskType: taskType, createdAt: nil
        )
    }

    var isValid: Bool {
        !id.isEmpty && !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !guideId.isEmpty &&
            sourceGuideId == guideId && !sourceGuideItemId.isEmpty && !subscriptionId.isEmpty &&
            guideVersion > 0 && !subjectMemberId.isEmpty && anchorRef.ownerMemberId == subjectMemberId &&
            CivilDatePolicy.isCanonical(windowStart) && CivilDatePolicy.isCanonical(windowEnd) &&
            windowStart <= windowEnd
    }
}

/// The typed `guideCreate` Firestore payload.
struct TodoGuideCreatePayload: Codable, Equatable, Sendable {
    let guideId: String
    let guideVersion: Int
    let subjectMemberId: String
    let anchorDate: Date
    let anchorKind: AnchorKind
    let subscriptionId: String
    let activityId: String
    let todoCreates: [TodoGuideTodoCreate]

    var todos: [Todo] { todoCreates.map(\.todo) }

    var isValid: Bool {
        !guideId.isEmpty && guideVersion > 0 && !subjectMemberId.isEmpty &&
            subscriptionId == "\(guideId)__\(subjectMemberId)" && activityId == "\(subscriptionId)__subscribed" &&
            !todoCreates.isEmpty && Set(todoCreates.map(\.id)).count == todoCreates.count &&
            todoCreates.allSatisfy {
                $0.isValid && $0.id == "\(subscriptionId)__\($0.sourceGuideItemId)" &&
                    $0.guideId == guideId && $0.subscriptionId == subscriptionId &&
                    $0.guideVersion == guideVersion && $0.subjectMemberId == subjectMemberId &&
                    $0.anchorRef.kind == anchorKind
            }
    }
}

/// Immediate local projection returned after the operation enters Firestore's cache.
struct TodoGuideCreateProjection: Equatable, Sendable {
    let operation: TodoMutationOperation
    let guideCreate: TodoGuideCreatePayload

    var todos: [Todo] { guideCreate.todos }
    var subscriptionId: String { guideCreate.subscriptionId }
}

/// Firestore operation v1. Path components are `familyId` and `id`; the codec
/// owns every persisted field and payload key.
struct TodoMutationOperation: Equatable, Sendable, Identifiable {
    let id: String
    let familyId: String
    let schemaVersion: Int
    let type: TodoMutationKind
    let actorUID: String
    let actorMemberId: String
    let todoId: String
    let payload: TodoMutationPayload
    let expectedUpdatedAt: Date
    let createdAt: Date
    let state: TodoMutationState
    let attemptCount: Int
    let lastErrorCode: TodoMutationErrorCode?
    let updatedAt: Date

    var kind: TodoMutationKind { type }
    var guideCreatePayload: TodoGuideCreatePayload? {
        guard case .guideCreate(let value) = payload else { return nil }
        return value
    }

    init(
        id: String = Self.makeID(),
        familyId: String,
        actorUID: String,
        payload: TodoMutationPayload,
        createdAt: Date = Date(),
        state: TodoMutationState = .queued,
        attemptCount: Int = 0,
        lastErrorCode: TodoMutationErrorCode? = nil,
        updatedAt: Date? = nil,
        todoId: String? = nil,
        expectedUpdatedAt: Date? = nil,
        actorMemberId: String? = nil
    ) {
        let normalizedPayload = payload.normalizingTargetTodoId(todoId ?? payload.todoId ?? "")
        self.id = id
        self.familyId = familyId
        self.schemaVersion = TodoMutationOperationSchema.version
        self.type = normalizedPayload.kind
        self.actorUID = actorUID
        self.actorMemberId = actorMemberId ?? normalizedPayload.actorMemberId ?? ""
        self.todoId = todoId ?? normalizedPayload.todoId ?? ""
        self.payload = normalizedPayload
        self.expectedUpdatedAt = expectedUpdatedAt ?? normalizedPayload.expectedUpdatedAt ?? createdAt
        self.createdAt = createdAt
        self.state = state
        self.attemptCount = attemptCount
        self.lastErrorCode = lastErrorCode
        self.updatedAt = updatedAt ?? createdAt
    }

    /// Source-compatible initializer for existing status and schedule callers.
    init(
        id: String = Self.makeID(),
        familyId: String,
        todoId: String,
        sequence: Int64 = 0,
        payload: TodoMutationPayload,
        expectedUpdatedAt: Date,
        actorUID: String = "",
        createdAt: Date = Date(),
        state: TodoMutationState = .queued,
        attemptCount: Int = 0,
        lastErrorCode: TodoMutationErrorCode? = nil,
        updatedAt: Date? = nil
    ) {
        _ = sequence
        self.init(
            id: id, familyId: familyId, actorUID: actorUID, payload: payload, createdAt: createdAt,
            state: state, attemptCount: attemptCount, lastErrorCode: lastErrorCode, updatedAt: updatedAt,
            todoId: todoId, expectedUpdatedAt: expectedUpdatedAt
        )
    }

    static func guideCreate(
        id: String = makeID(), familyId: String, actorUID: String, actorMemberId: String,
        payload: TodoGuideCreatePayload, createdAt: Date = Date()
    ) -> Self {
        Self(
            id: id, familyId: familyId, actorUID: actorUID, payload: .guideCreate(payload),
            createdAt: createdAt, actorMemberId: actorMemberId
        )
    }

    func withServerState(
        state: TodoMutationState,
        attemptCount: Int,
        lastErrorCode: TodoMutationErrorCode?,
        updatedAt: Date
    ) -> Self {
        Self(
            id: id, familyId: familyId, actorUID: actorUID, payload: payload, createdAt: createdAt,
            state: state, attemptCount: attemptCount, lastErrorCode: lastErrorCode, updatedAt: updatedAt,
            todoId: todoId, expectedUpdatedAt: expectedUpdatedAt, actorMemberId: actorMemberId
        )
    }

    static func makeID() -> String { "operation_\(UUID().uuidString.lowercased())" }

    var isValidForPersistence: Bool {
        guard schemaVersion == TodoMutationOperationSchema.version, !id.isEmpty, !familyId.isEmpty,
              !actorUID.isEmpty, !actorMemberId.isEmpty, attemptCount >= 0, type == payload.kind,
              (payload.actorMemberId == nil || actorMemberId == payload.actorMemberId), payload.isValid else {
            return false
        }
        switch state {
        case .queued: guard lastErrorCode == nil || lastErrorCode?.isRetryable == true else { return false }
        case .acknowledged: guard lastErrorCode == nil else { return false }
        case .rejected: guard let lastErrorCode, !lastErrorCode.isRetryable else { return false }
        }
        if let payloadTodoId = payload.todoId {
            return todoId == payloadTodoId && expectedUpdatedAt == payload.expectedUpdatedAt
        }
        return todoId.isEmpty
    }
}

struct TodoMutationResult: Equatable, Sendable {
    let updatedAt: Date
    let activityId: String?
    let acknowledgedAt: Date
    let todos: [Todo]

    init(
        updatedAt: Date,
        activityId: String?,
        acknowledgedAt: Date,
        todos: [Todo] = []
    ) {
        self.updatedAt = updatedAt
        self.activityId = activityId
        self.acknowledgedAt = acknowledgedAt
        self.todos = todos
    }
}

struct TodoCustomTodoRequest: Sendable {
    let title: String
    let memberIds: [String]
    let subjectKind: SubjectKind
    let guideId: String?
    let windowStart: String
    let windowEnd: String
    let precision: Precision
    let dueAt: Date?
    let actorMemberId: String
}
