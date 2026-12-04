import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore — a chain move of a saved Custom Todo sends only that Todo")
@MainActor
struct FamilyDataStoreChainShiftCustomTodoTests {
    @Test("the store sends a chain request for the Custom Todo alone and shows its pinned window")
    func chainShiftOfSavedCustomTodoSendsOnlyThatTodo() async throws {
        let custom = Todo(
            id: "custom",
            title: "custom",
            shiftIntent: .pinned(start: "2027-01-31", end: "2027-02-02", precision: .day),
            sortOrder: 1,
            windowStart: "2027-01-31",
            windowEnd: "2027-02-02",
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_000),
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
        let other = makeScheduleEditTodo(guideId: nil, id: "other-custom", windowStart: "2027-02-10", windowEnd: "2027-02-10")
        var committed = custom
        committed.windowStart = "2027-02-28"
        committed.windowEnd = "2027-03-02"
        committed.title = "Committed shift"
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = [committed]
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [custom, other]

        await store.applyShiftWithChain(todoId: "custom", offset: DateComponents(month: 1))
        try await waitForRepositoryCompletion("custom chain shift", timeout: 60) {
            repo.chainShiftTransactionCalled && store.todos.first?.title == "Committed shift"
        }

        #expect(store.lastError == nil)
        #expect(repo.capturedChainShiftMode == .chain)
        #expect(repo.capturedChainShiftTargetTodoId == "custom")
        #expect(repo.capturedChainShiftAffectedTodoIds == ["custom"])
        #expect(repo.capturedChainShiftOffset?.month == 1)
        #expect(store.todos.first { $0.id == "custom" }?.windowStart == "2027-02-28")
        #expect(store.todos.first { $0.id == "other-custom" }?.windowStart == "2027-02-10")
    }
}
