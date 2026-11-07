import Foundation

struct TodoLifecycleOperationContext {
    let familyID: String?
    let operationID: String

    static func new(familyID: String?) -> Self {
        Self(familyID: familyID, operationID: TodoMutationOperation.makeID())
    }
}

struct TodoStatusTransitionRequest {
    let todoID: String
    let targetStatus: TodoStatus
    let expectedUpdatedAt: Date
    let occurredOn: String?

    init(
        todoID: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date,
        occurredOn: String? = nil
    ) {
        self.todoID = todoID
        self.targetStatus = targetStatus
        self.expectedUpdatedAt = expectedUpdatedAt
        self.occurredOn = occurredOn
    }

    init(payload: TodoStatusTransitionPayload) {
        self.init(
            todoID: payload.todoId,
            targetStatus: payload.to,
            expectedUpdatedAt: payload.expectedUpdatedAt,
            occurredOn: payload.occurredOn
        )
    }
}

struct TodoLifecycleRevisionRequest {
    let todoID: String
    let expectedUpdatedAt: Date

    init(todoID: String, expectedUpdatedAt: Date) {
        self.todoID = todoID
        self.expectedUpdatedAt = expectedUpdatedAt
    }

    init(payload: TodoLifecyclePayload) {
        self.init(todoID: payload.todoId, expectedUpdatedAt: payload.expectedUpdatedAt)
    }
}

struct TodoLifecycleGuideRequest {
    let guideID: String
    let subjectMemberID: String
    let expectedSubscriptionUpdatedAt: Date?

    init(
        guideID: String,
        subjectMemberID: String,
        expectedSubscriptionUpdatedAt: Date?
    ) {
        self.guideID = guideID
        self.subjectMemberID = subjectMemberID
        self.expectedSubscriptionUpdatedAt = expectedSubscriptionUpdatedAt
    }

    init(payload: TodoGuideUnsubscribePayload) {
        self.init(
            guideID: payload.guideId,
            subjectMemberID: payload.subjectMemberId,
            expectedSubscriptionUpdatedAt: payload.expectedSubscriptionUpdatedAt
        )
    }

    init(payload: TodoGuideUpgradePayload) {
        self.init(
            guideID: payload.guideId,
            subjectMemberID: payload.subjectMemberId,
            expectedSubscriptionUpdatedAt: payload.expectedSubscriptionUpdatedAt
        )
    }
}

struct TodoLifecycleChainShiftRequest {
    let targetTodoID: String
    let affectedTodoIDs: [String]
    let offset: DateComponents
    let expectedUpdatedAtByTodoID: [String: Date]
    let mode: TodoShiftMode

    init(
        targetTodoID: String,
        affectedTodoIDs: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoID: [String: Date],
        mode: TodoShiftMode = .chain
    ) {
        self.targetTodoID = targetTodoID
        self.affectedTodoIDs = affectedTodoIDs
        self.offset = offset
        self.expectedUpdatedAtByTodoID = expectedUpdatedAtByTodoID
        self.mode = mode
    }

    init(payload: TodoScheduleShiftPayload) {
        self.init(
            targetTodoID: payload.targetTodoId,
            affectedTodoIDs: payload.affectedTodoIds,
            offset: payload.offset,
            expectedUpdatedAtByTodoID: payload.expectedUpdatedAtByTodoId,
            mode: payload.mode
        )
    }
}

enum TodoLifecycleEndpoint: String {
    case archiveTodo
    case restoreTodo
    case hardDeleteExpiredTodo
}
