import Foundation
import Testing
@testable import Parentodo

@Suite("Todo mutation projection policy")
struct TodoMutationProjectionPolicyTests {
    private let now = Date()

    @Test("a guide operation queued by another account produces no projected row")
    @MainActor func foreignActorGuideOperationDoesNotProject() {
        let store = makeStore(actorUID: "user-2")

        let merged = store.mergedTodos(
            authoritativeTodos: [],
            operations: [makeGuideOperation()]
        )

        #expect(merged.isEmpty)
    }

    @Test("a custom create captured three days ago produces no projected row")
    @MainActor func expiredCustomCaptureDoesNotProject() {
        let store = makeStore(actorUID: "user-1")
        let capturedToday = deviceDay(offset: -3)

        let merged = store.mergedTodos(
            authoritativeTodos: [],
            operations: [makeCustomOperation(actorUID: "user-1", today: capturedToday)]
        )

        #expect(merged.isEmpty)
    }

    @Test("the signed-in actor's fresh operation still projects")
    @MainActor func currentActorFreshOperationStillProjects() {
        let guideStore = makeStore(actorUID: "user-1")
        // The fixture Guide window is 2026-06-01 to 2026-06-07; pin the day inside it.
        guideStore.clock = { Date(timeIntervalSince1970: 1780488000) }
        #expect(
            guideStore.mergedTodos(
                authoritativeTodos: [],
                operations: [makeGuideOperation()]
            ).count == 1
        )

        let customStore = makeStore(actorUID: "user-1")
        #expect(
            customStore.mergedTodos(
                authoritativeTodos: [],
                operations: [makeCustomOperation(actorUID: "user-1", today: deviceDay(offset: 0))]
            ).count == 1
        )
    }

    @Test("the policy decides actor ownership and capture age as plain values")
    func policyDecidesPlainValues() {
        let guide = makeGuideOperation()
        #expect(!TodoMutationProjectionPolicy.belongsToActor(guide, actorUID: "user-2"))
        #expect(TodoMutationProjectionPolicy.belongsToActor(guide, actorUID: "user-1"))

        let stale = makeCustomOperation(
            actorUID: "user-1",
            today: deviceDay(offset: -3)
        )
        #expect(TodoMutationProjectionPolicy.rejectsExpiredCapture(stale, now: now))
        #expect(
            !TodoMutationProjectionPolicy.rejectsExpiredCapture(
                stale,
                now: deviceDate(offset: -3)
            )
        )
    }

    private func deviceDate(offset: Int) -> Date {
        ScheduleResolver.gregorianCalendar.date(byAdding: .day, value: offset, to: now) ?? now
    }

    private func deviceDay(offset: Int) -> String {
        deviceDate(offset: offset).isoDateString
    }

    @MainActor
    private func makeStore(actorUID: String) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: MockTodoRepository())
        store.familyId = "test-fam"
        store.currentUserId = actorUID
        return store
    }

    private func makeCustomOperation(actorUID: String, today: String) -> TodoMutationOperation {
        let payload = TodoCustomTodoCreatePayload(
            title: "Buy milk",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: today,
            windowEnd: today,
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .today),
            today: today,
            firstWeekday: 1
        )
        return TodoMutationOperation(
            id: "operation-projection-\(actorUID)-\(today)",
            familyId: "test-fam",
            actorUID: actorUID,
            payload: .customTodoCreate(payload)
        )
    }
}
