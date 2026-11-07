import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Custom Todo document read-back")
struct CustomTodoDocumentReadBackTests {
    @Test("a document built by the custom todo builder decodes back through the repository mapping")
    func builtDocumentDecodesThroughRepository() throws {
        let now = Date(timeIntervalSince1970: 1_784_246_400)
        let payload = TodoCustomTodoCreatePayload(
            title: "Read back",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-11-07",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-1",
            selection: TodoDateSelection(kind: .today),
            today: "2026-11-07",
            firstWeekday: 1
        )
        let window = CustomTodoResolvedWindow(
            windowStart: "2026-11-07",
            windowEnd: "2026-11-07",
            precision: .day,
            dueAt: nil
        )
        let plan = try #require(
            CustomTodoDocumentBuilder.plans(
                operationId: "operation-read-back",
                payload: payload,
                window: window
            ).first
        )
        let data = plan.values(
            actorMemberId: "parent-1",
            dueAtValue: NSNull(),
            createdAt: Timestamp(date: now),
            updatedAt: Timestamp(date: now)
        )

        let todo = try #require(
            TodoRepository.todoFromTransactionData(id: plan.todoId, data: data),
            "the app cannot see a custom todo whose document does not decode"
        )
        #expect(todo.id == plan.todoId)
        #expect(todo.windowStart == "2026-11-07")
        #expect(todo.windowEnd == "2026-11-07")
        #expect(todo.precision == .day)
        #expect(todo.subjectKind == .family)
        #expect(todo.sortOrder == 9_007_199_254_740_991)

        guard case .pinned(let start, let end, let precision) = todo.shiftIntent else {
            Issue.record("expected a pinned shift intent, got \(todo.shiftIntent)")
            return
        }
        #expect(start == "2026-11-07")
        #expect(end == "2026-11-07")
        #expect(precision == .day)
    }
}
