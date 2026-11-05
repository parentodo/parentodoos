import Foundation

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
            id: id, guideId: guideId, sourceGuideId: sourceGuideId,
            sourceGuideItemId: sourceGuideItemId, subscriptionId: subscriptionId,
            title: title, subjectKindOverride: .member, subjectMemberIdOverride: subjectMemberId,
            anchorRef: anchorRef, anchorOffset: nil, scheduleRule: scheduleRule, shiftIntent: .unchanged,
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
    var projectsGuideTodos: Bool {
        switch state {
        case .queued, .acknowledged:
            type == .guideCreate && guideCreatePayload != nil
        case .rejected:
            false
        }
    }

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
              payload.actorMemberId == nil || actorMemberId == payload.actorMemberId, payload.isValid else {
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

struct TodoMutationReplayReceipt: Sendable {
    enum Acknowledgement: Sendable {
        case confirmed
        case deferred
    }

    let result: TodoMutationResult
    let acknowledgement: Acknowledgement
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
