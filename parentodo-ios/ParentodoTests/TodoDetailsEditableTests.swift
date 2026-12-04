import Testing
@testable import Parentodo

/// S3 (U26): the Home row asked `todo.guideId == nil`; the model owns the answer, so the UI reads no Guide state.
struct TodoDetailsEditableTests {
    private func makeTodo(guideId: String?) -> Todo {
        Todo(
            id: "todo-1",
            guideId: guideId,
            title: "Todo",
            sortOrder: 1,
            windowStart: "2026-05-31",
            windowEnd: "2026-05-31",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @Test("a custom Todo edits its details; a Guide Todo does not")
    func ownership() {
        #expect(makeTodo(guideId: nil).isDetailsEditable)
        #expect(!makeTodo(guideId: "guide-1").isDetailsEditable)
    }
}
