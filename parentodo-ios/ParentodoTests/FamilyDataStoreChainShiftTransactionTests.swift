import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore — Chain Shift Transactions")
struct FamilyDataStoreChainShiftTransactionTests {
    @Test("chain shifts use repository transaction path instead of batch update")
    @MainActor func chainShiftUsesTransactionRepositoryPath() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 2))
        await waitUntil { repo.chainShiftTransactionCalled }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(repo.capturedChainShiftTargetTodoId == "first")
        #expect(repo.capturedChainShiftAffectedTodoIds == ["first", "second"])
        #expect(repo.capturedChainShiftOffset?.day == 2)
        #expect(repo.capturedActorMemberId == "parent-1")
    }

    @Test("chain shift transaction failure rolls optimistic changes back")
    @MainActor func chainShiftTransactionFailureRollsBack() async {
        let repo = MockTodoRepository()
        repo.chainShiftTransactionError = InjectedRepositoryError()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 2))
        await waitUntil { store.lastError != nil }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"])
        #expect(store.lastError == "Injected repository failure.")
    }

    @Test("chain shift retry exhaustion rolls back with distinct user-visible error")
    @MainActor func chainShiftRetryExhaustionRollsBackWithDistinctError() async {
        let repo = MockTodoRepository()
        repo.chainShiftTransactionError = TodoRepositoryTransactionError.retryExhausted("aborted")
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 2))
        await waitUntil { store.lastError != nil }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"])
        #expect(store.lastError == TodoRepositoryTransactionError.retryExhausted("aborted").localizedDescription)
    }

    @Test("chain shift rejects unsupported DateComponents before repository transaction")
    @MainActor func chainShiftRejectsUnsupportedDateComponentsBeforeRepositoryTransaction() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(hour: 1))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"])
        #expect(store.lastError == unsupportedFieldsMessage("hour"))
    }

    @Test("chain shift rejects non-Gregorian DateComponents before repository transaction")
    @MainActor func chainShiftRejectsNonGregorianDateComponentsBeforeRepositoryTransaction() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04")
        ]
        var offset = DateComponents(calendar: Calendar(identifier: .buddhist))
        offset.day = 1

        await store.applyShiftWithChain(todoId: "first", offset: offset)

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"])
        #expect(store.lastError == unsupportedFieldsMessage("calendar"))
    }

    @Test("solo shift rejects unsupported DateComponents before repository batch update")
    @MainActor func soloShiftRejectsUnsupportedDateComponentsBeforeRepositoryBatchUpdate() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02")
        ]

        await store.applyShiftSolo(todoId: "first", offset: DateComponents(nanosecond: 1))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01"])
        #expect(store.lastError == unsupportedFieldsMessage("nanosecond"))
    }

    @Test("solo shift rejects time-bearing window payload before repository batch update")
    @MainActor func soloShiftRejectsTimeBearingWindowPayloadBeforeRepositoryBatchUpdate() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-01T09:30:00Z", windowEnd: "2026-04-02")
        ]

        await store.applyShiftSolo(todoId: "first", offset: DateComponents(day: 1))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01T09:30:00Z"])
        #expect(store.lastError == invalidDatePayloadMessage(field: "windowStart", value: "2026-04-01T09:30:00Z"))
    }

    @Test("solo shift rejects start-after-end window before repository batch update")
    @MainActor func soloShiftRejectsStartAfterEndBeforeRepositoryBatchUpdate() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-10", windowEnd: "2026-04-01")
        ]

        await store.applyShiftSolo(todoId: "first", offset: DateComponents(day: 1))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-10"])
        #expect(store.lastError == invalidWindowOrderMessage())
    }

    @Test("chain shift rejects start-after-end window before repository transaction")
    @MainActor func chainShiftRejectsStartAfterEndBeforeRepositoryTransaction() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-10", windowEnd: "2026-04-01"),
            makeTransactionTodo(id: "second", windowStart: "2026-04-12", windowEnd: "2026-04-13")
        ]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 1))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-10", "2026-04-12"])
        #expect(store.lastError == invalidWindowOrderMessage())
    }

    @Test("solo shift rejects min interval violation before repository batch update")
    @MainActor func soloShiftRejectsMinIntervalViolationBeforeRepositoryBatchUpdate() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(
                id: "dose-1",
                windowStart: "2026-05-01",
                windowEnd: "2026-05-01",
                sortOrder: 1
            ),
            makeTransactionTodo(
                id: "dose-2",
                windowStart: "2026-06-01",
                windowEnd: "2026-06-01",
                sortOrder: 2,
                minIntervalFromPrevious: DateComponents(weekOfYear: 4)
            )
        ]

        await store.applyShiftSolo(todoId: "dose-2", offset: DateComponents(day: -14))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-05-01", "2026-06-01"])
        #expect(store.lastError == minIntervalMessage("2026-05-29"))
    }

    @Test("chain shift rejects min interval violation before repository transaction")
    @MainActor func chainShiftRejectsMinIntervalViolationBeforeRepositoryTransaction() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(
                id: "dose-1",
                windowStart: "2026-05-01",
                windowEnd: "2026-05-01",
                sortOrder: 1
            ),
            makeTransactionTodo(
                id: "dose-2",
                windowStart: "2026-06-01",
                windowEnd: "2026-06-01",
                sortOrder: 2,
                minIntervalFromPrevious: DateComponents(weekOfYear: 4)
            )
        ]

        await store.applyShiftWithChain(todoId: "dose-2", offset: DateComponents(day: -14))

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-05-01", "2026-06-01"])
        #expect(store.lastError == minIntervalMessage("2026-05-29"))
    }

    @Test("custom shift rejects start-after-end window before repository batch update")
    @MainActor func customShiftRejectsStartAfterEndBeforeRepositoryBatchUpdate() async {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        store.todos = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-10", windowEnd: "2026-04-01")
        ]

        await store.applyCustomShift(todoId: "first", newStartDate: "2026-04-11")

        #expect(repo.chainShiftTransactionCalled == false)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-10"])
        #expect(store.lastError == invalidWindowOrderMessage())
    }

    @Test("repository chain shift rejects unsupported DateComponents before persistence starts")
    @MainActor func repositoryChainShiftRejectsUnsupportedDateComponentsBeforePersistenceStarts() async {
        let repo = TodoRepository()

        do {
            _ = try await repo.shiftTodosWithChainTransaction(
                familyId: "fam-1",
                targetTodoId: "first",
                affectedTodoIds: ["first"],
                offset: DateComponents(weekOfMonth: 1),
                actorMemberId: "parent-1",
                today: "2026-04-01"
            )
            Issue.record("Expected unsupported DateComponents validation to throw")
        } catch {
            #expect(error.localizedDescription == unsupportedFieldsMessage("weekOfMonth"))
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }

    @Test("repository chain shift rejects non-Gregorian DateComponents before persistence starts")
    @MainActor func repositoryChainShiftRejectsNonGregorianDateComponentsBeforePersistenceStarts() async {
        let repo = TodoRepository()
        var offset = DateComponents(calendar: Calendar(identifier: .islamic))
        offset.day = 1

        do {
            _ = try await repo.shiftTodosWithChainTransaction(
                familyId: "fam-1",
                targetTodoId: "first",
                affectedTodoIds: ["first"],
                offset: offset,
                actorMemberId: "parent-1",
                today: "2026-04-01"
            )
            Issue.record("Expected non-Gregorian DateComponents validation to throw")
        } catch {
            #expect(error.localizedDescription == unsupportedFieldsMessage("calendar"))
        }

        #expect(repo.mutationPersistenceStartedForTesting == false)
    }
}

private func makeTransactionTodo(
    id: String,
    windowStart: String,
    windowEnd: String,
    sortOrder: Int = 0,
    minIntervalFromPrevious: DateComponents? = nil
) -> Todo {
    Todo(
        id: id,
        guideId: "guide-1",
        subscriptionId: "sub-1",
        title: "Todo \(id)",
        scheduleRule: ScheduleRule(
            distance: DateComponents(day: sortOrder),
            minIntervalFromPrevious: minIntervalFromPrevious
        ),
        sortOrder: sortOrder,
        windowStart: windowStart,
        windowEnd: windowEnd,
        precision: .day,
        dueAt: nil,
        memo: nil,
        status: .pending,
        completedAt: nil,
        taskType: nil,
        createdAt: nil
    )
}

private func unsupportedFieldsMessage(_ fields: String...) -> String {
    "Schedule shifts only support year, month, week, and day components. "
        + "Unsupported fields: \(fields.joined(separator: ", "))."
}

private func invalidDatePayloadMessage(field: String, value: String) -> String {
    "Schedule shifts require date-only Gregorian YYYY-MM-DD values. \(field) was '\(value)'."
}

private func invalidWindowOrderMessage() -> String {
    "Todo schedule start must be on or before the end date."
}

private func minIntervalMessage(_ earliestDate: String) -> String {
    "Previous rule requires a minimum interval before this todo. "
        + "Earliest allowed date is \(earliestDate)."
}

@MainActor
private func configureStoreActor(_ store: FamilyDataStore) {
    store.currentUserId = "user-1"
    store.members = [
        FamilyMemberInfo(
            id: "parent-1",
            name: "Parent",
            role: MemberRole.parent.rawValue,
            gender: "female",
            isBorn: true,
            birthDate: nil,
            userId: "user-1"
        )
    ]
}

@MainActor
private func waitUntil(
    timeoutNanoseconds: UInt64 = 500_000_000,
    _ predicate: @MainActor @escaping () -> Bool
) async {
    let step: UInt64 = 10_000_000
    var waited: UInt64 = 0
    while predicate() == false && waited < timeoutNanoseconds {
        try? await Task.sleep(nanoseconds: step)
        waited += step
    }
}

private struct InjectedRepositoryError: LocalizedError {
    var errorDescription: String? { "Injected repository failure." }
}
