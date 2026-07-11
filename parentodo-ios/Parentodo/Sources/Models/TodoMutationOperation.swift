import Foundation

/// Durable state of a local mutation. State changes are persisted before an overlay is exposed.
enum TodoMutationState: String, Codable, Sendable {
    case queued
    case inFlight
    case acknowledged
    case deadLetter
    case superseded
}

enum TodoMutationKind: String, Codable, Sendable {
    case statusTransition
    case scheduleShift
}

struct TodoStatusTransitionPayload: Codable, Hashable, Sendable {
    let from: TodoStatus
    let to: TodoStatus
    let actorMemberId: String
    let expectedUpdatedAt: Date
}

struct TodoScheduleShiftPayload: Codable, Hashable, Sendable {
    let offset: DateComponents
    let affectedTodoIds: [String]
    let actorMemberId: String
    let expectedUpdatedAtByTodoId: [String: Date]
}

enum TodoMutationPayload: Codable, Hashable, Sendable {
    case statusTransition(TodoStatusTransitionPayload)
    case scheduleShift(TodoScheduleShiftPayload)

    var kind: TodoMutationKind {
        switch self {
        case .statusTransition: return .statusTransition
        case .scheduleShift: return .scheduleShift
        }
    }

    private enum CodingKeys: String, CodingKey { case kind, value }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(TodoMutationKind.self, forKey: .kind) {
        case .statusTransition: self = .statusTransition(try c.decode(TodoStatusTransitionPayload.self, forKey: .value))
        case .scheduleShift: self = .scheduleShift(try c.decode(TodoScheduleShiftPayload.self, forKey: .value))
        }
    }
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(kind, forKey: .kind)
        switch self {
        case .statusTransition(let value): try c.encode(value, forKey: .value)
        case .scheduleShift(let value): try c.encode(value, forKey: .value)
        }
    }
}

struct TodoMutationResult: Codable, Hashable, Sendable {
    let updatedAt: Date
    let activityId: String?
    let acknowledgedAt: Date
}

struct TodoMutationOperation: Codable, Hashable, Sendable, Identifiable {
    let id: String
    let familyId: String
    let todoId: String
    let sequence: Int64
    let kind: TodoMutationKind
    let payload: TodoMutationPayload
    var expectedUpdatedAt: Date
    let createdAt: Date
    var state: TodoMutationState
    var attemptCount: Int
    var result: TodoMutationResult?
    var lastError: String?
    var nextRetryAt: Date
    var lastErrorCode: String?
    var provenanceOperationId: String?

    init(familyId: String, todoId: String, sequence: Int64, payload: TodoMutationPayload,
         expectedUpdatedAt: Date, createdAt: Date = Date(), state: TodoMutationState = .queued,
         attemptCount: Int = 0, result: TodoMutationResult? = nil, lastError: String? = nil,
         nextRetryAt: Date = Date(), lastErrorCode: String? = nil,
         provenanceOperationId: String? = nil) {
        self.init(
            id: UUID().uuidString, familyId: familyId, todoId: todoId, sequence: sequence,
            payload: payload, expectedUpdatedAt: expectedUpdatedAt, createdAt: createdAt,
            state: state, attemptCount: attemptCount, result: result, lastError: lastError,
            nextRetryAt: nextRetryAt, lastErrorCode: lastErrorCode,
            provenanceOperationId: provenanceOperationId
        )
    }

    init(id: String, familyId: String, todoId: String, sequence: Int64,
         payload: TodoMutationPayload, expectedUpdatedAt: Date, createdAt: Date,
         state: TodoMutationState, attemptCount: Int, result: TodoMutationResult?,
         lastError: String?, nextRetryAt: Date = Date(), lastErrorCode: String? = nil,
         provenanceOperationId: String? = nil) {
        self.id = id; self.familyId = familyId; self.todoId = todoId
        self.sequence = sequence; self.kind = payload.kind; self.payload = payload
        self.expectedUpdatedAt = expectedUpdatedAt; self.createdAt = createdAt
        self.state = state; self.attemptCount = attemptCount; self.result = result
        self.lastError = lastError; self.nextRetryAt = nextRetryAt
        self.lastErrorCode = lastErrorCode; self.provenanceOperationId = provenanceOperationId
    }
}
enum TodoMutationReplayOutcome: Sendable, Equatable {
    case acknowledged(activityId: String?)
    case retryable(code: String, retryAt: Date)
    case conflict(code: String, refetchRequired: Bool)
    case permanent(code: String)
}
extension TodoMutationOperation {
    static let persistenceColumns =
        "id,family_id,todo_id,sequence,kind,payload,expected_updated_at,created_at," +
        "state,attempt_count,result,last_error,operation_id,next_retry_at,last_error_code,updated_at," +
        "provenance_operation_id"

    static func selectSQL(_ suffix: String) -> String {
        "SELECT \(persistenceColumns) \(suffix)"
    }
    var isValidForPersistence: Bool {
        guard !familyId.isEmpty, !todoId.isEmpty else { return false }
        switch payload {
        case .statusTransition(let value):
            return !value.actorMemberId.isEmpty &&
                ((value.from == .pending && value.to == .done) ||
                 (value.from == .done && value.to == .pending)) &&
                value.expectedUpdatedAt == expectedUpdatedAt
        case .scheduleShift(let value):
            return !value.actorMemberId.isEmpty &&
                !value.affectedTodoIds.isEmpty &&
                Set(value.affectedTodoIds).count == value.affectedTodoIds.count &&
                value.affectedTodoIds.contains(todoId) &&
                Set(value.affectedTodoIds) ==
                Set(value.expectedUpdatedAtByTodoId.keys) &&
                value.affectedTodoIds.allSatisfy({ !$0.isEmpty }) &&
                value.expectedUpdatedAtByTodoId[todoId] == expectedUpdatedAt
        }
    }
}
struct TodoMutationPendingSummary: Equatable, Sendable {
    let count: Int
    let earliestSequence: Int64?
    var hasPendingMutations: Bool { earliestSequence != nil }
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

protocol TodoMutationStore: Sendable {
    func claimNextReady(familyId: String, now: Date) throws -> TodoMutationOperation?
    func claim(id: String, familyId: String, now: Date) throws -> TodoMutationOperation?
    func nextReady(familyId: String, now: Date) throws -> TodoMutationOperation?
    func appendAtomically(familyId: String, todoId: String, payload: TodoMutationPayload,
                          expectedUpdatedAt: Date) throws -> TodoMutationOperation
    func append(_ operation: TodoMutationOperation) throws
    func nextHead(familyId: String, todoId: String) throws -> TodoMutationOperation?
    func pendingSummary(familyId: String) throws -> TodoMutationPendingSummary
    func retry(id: String, code: String, retryAt: Date) throws
    func latestUnresolvedStatus(familyId: String, todoId: String) throws -> TodoMutationOperation?
    func supersedeQueuedDoneAndAppendUndo(id: String, compensationPayload: TodoMutationPayload,
                                          expectedUpdatedAt: Date) throws -> TodoMutationOperation
    func markInFlight(id: String) throws
    func acknowledge(id: String, result: TodoMutationResult) throws
    func retry(id: String, error: String) throws
    func deadLetter(id: String, error: String) throws
    func supersede(id: String, reason: String) throws
    func removeFamily(familyId: String) throws
}
