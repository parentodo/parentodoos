import Testing
import Foundation
@testable import Parentodo

@Suite("FamilyDataStore — Chain Shift Transactions")
struct FamilyDataStoreChainShiftTransactionTests {
    @Test("chain shifts use repository transaction path instead of batch update")
    @MainActor func chainShiftUsesTransactionRepositoryPath() async throws {
        let repo = MockTodoRepository()
        let firstRevision = Date(timeIntervalSince1970: 1_700_000_001)
        let secondRevision = Date(timeIntervalSince1970: 1_700_000_002)
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        let first = makeTransactionTodo(id: "first", windowStart: "2026-04-01", windowEnd: "2026-04-02", updatedAt: firstRevision)
        let second = makeTransactionTodo(id: "second", windowStart: "2026-04-03", windowEnd: "2026-04-04", updatedAt: secondRevision)
        repo.chainShiftTransactionResult = [
            makeTransactionTodo(id: "first", windowStart: "2026-04-03", windowEnd: "2026-04-04", updatedAt: firstRevision),
            makeTransactionTodo(
                id: "second",
                windowStart: "2026-04-04",
                windowEnd: "2026-04-05",
                updatedAt: secondRevision
            )
        ]
        store.todos = [first, second]

        await store.applyShiftWithChain(todoId: "first", offset: DateComponents(day: 2))
        try await waitUntil { repo.chainShiftTransactionCalled && store.lastError == nil && store.todos.first?.windowStart == "2026-04-03" }

        #expect(repo.chainShiftTransactionCalled)
        #expect(store.lastError == nil)
        #expect(store.todos.map(\.windowStart) == ["2026-04-03", "2026-04-04"])
        #expect(repo.batchUpdateCalled == false)
        #expect(repo.capturedChainShiftTargetTodoId == "first")
        #expect(repo.capturedChainShiftAffectedTodoIds == ["first", "second"])
        #expect(repo.capturedChainShiftOffset?.day == 2)
        #expect(repo.capturedExpectedUpdatedAtByTodoId == [
            "first": firstRevision,
            "second": secondRevision
        ])
        #expect(repo.capturedActorMemberId == "parent-1")
    }

    @Test("chain shift transaction failure rolls optimistic changes back")
    @MainActor func chainShiftTransactionFailureRollsBack() async throws {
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
        try await waitUntil { store.lastError != nil }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-04-01", "2026-04-03"])
        #expect(store.lastError == "Injected repository failure.")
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

    @Test("solo shift proceeds despite min interval violation")
    @MainActor func soloShiftProceedsDespiteMinIntervalViolation() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        let previous = makeTransactionTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTransactionTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        repo.chainShiftTransactionResult = [
            makeTransactionTodo(
                id: "dose-2",
                windowStart: "2026-05-18",
                windowEnd: "2026-05-18",
                sortOrder: 2,
                minIntervalFromPrevious: DateComponents(weekOfYear: 4)
            )
        ]
        store.todos = [previous, target]

        await store.applyShiftSolo(todoId: "dose-2", offset: DateComponents(day: -14))
        try await waitUntil { repo.chainShiftTransactionCalled }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-05-01", "2026-05-18"])
        #expect(store.lastError == nil)
    }

    @Test("chain shift proceeds despite min interval violation")
    @MainActor func chainShiftProceedsDespiteMinIntervalViolation() async throws {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo)
        store.familyId = "fam-1"
        configureStoreActor(store)
        let previous = makeTransactionTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTransactionTodo(
            id: "dose-2",
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        repo.chainShiftTransactionResult = [
            makeTransactionTodo(
                id: "dose-2",
                windowStart: "2026-05-18",
                windowEnd: "2026-05-18",
                sortOrder: 2,
                minIntervalFromPrevious: DateComponents(weekOfYear: 4)
            )
        ]
        store.todos = [previous, target]

        await store.applyShiftWithChain(todoId: "dose-2", offset: DateComponents(day: -14))
        try await waitUntil { repo.chainShiftTransactionCalled }

        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.batchUpdateCalled == false)
        #expect(store.todos.map(\.windowStart) == ["2026-05-01", "2026-05-18"])
        #expect(store.lastError == nil)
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
            _ = try await repo.shiftTodosWithChainCommitted(
                familyId: "fam-1",
                payload: TodoScheduleShiftPayload(
                    targetTodoId: "first",
                    offset: DateComponents(weekOfMonth: 1),
                    affectedTodoIds: ["first"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: [:]
                )
            )
            Issue.record("Expected unsupported DateComponents validation to throw")
        } catch {
            #expect(error.localizedDescription == unsupportedFieldsMessage("weekOfMonth"))
        }

    }

    @Test("repository chain shift rejects non-Gregorian DateComponents before persistence starts")
    @MainActor func repositoryChainShiftRejectsNonGregorianDateComponentsBeforePersistenceStarts() async {
        let repo = TodoRepository()
        var offset = DateComponents(calendar: Calendar(identifier: .islamic))
        offset.day = 1

        do {
            _ = try await repo.shiftTodosWithChainCommitted(
                familyId: "fam-1",
                payload: TodoScheduleShiftPayload(
                    targetTodoId: "first",
                    offset: offset,
                    affectedTodoIds: ["first"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: [:]
                )
            )
            Issue.record("Expected non-Gregorian DateComponents validation to throw")
        } catch {
            #expect(error.localizedDescription == unsupportedFieldsMessage("calendar"))
        }

    }
}

private func makeTransactionTodo(
    id: String,
    windowStart: String,
    windowEnd: String,
    sortOrder: Int = 0,
    minIntervalFromPrevious: DateComponents? = nil,
    updatedAt: Date? = nil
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
        updatedAt: updatedAt,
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
) async throws {
    let step: UInt64 = 10_000_000
    var waited: UInt64 = 0
    while predicate() == false && waited < timeoutNanoseconds {
        try await Task.sleep(nanoseconds: step)
        waited += step
    }
    guard predicate() else { throw WaitTimeoutError() }
}

private struct WaitTimeoutError: LocalizedError {
    var errorDescription: String? { "Timed out waiting for repository completion." }
}
private struct InjectedRepositoryError: LocalizedError {
    var errorDescription: String? { "Injected repository failure." }
}
