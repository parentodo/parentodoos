import Testing
import Foundation
@testable import Parentodo

@Suite("Schedule/Reschedule ViewModel Contract")
struct ScheduleRescheduleViewModelContractTests {
    struct Scenario {
        let store: FamilyDataStore
        let repo: MockTodoRepository
        let target: Todo
    }

    @Test("shared reschedule derivation matches overdue query contract")
    @MainActor func sharedRescheduleDerivationMatchesOverdueQueryContract() {
        let today = "2026-05-31"
        let todos = [
            makeTodo(id: "same-end-later-start", windowStart: "2026-05-10", windowEnd: "2026-05-20", sortOrder: 1),
            makeTodo(id: "earliest-end", windowStart: "2026-04-20", windowEnd: "2026-04-30", sortOrder: 2),
            makeTodo(id: "same-end-earlier-start", windowStart: "2026-05-01", windowEnd: "2026-05-20", sortOrder: 3),
            makeTodo(id: "active-window", windowStart: "2026-05-01", windowEnd: today, sortOrder: 4),
            makeTodo(id: "future-pending", windowStart: "2026-06-01", windowEnd: "2026-06-01", sortOrder: 5),
            makeTodo(
                id: "done-overdue",
                windowStart: "2026-05-01",
                windowEnd: "2026-05-02",
                sortOrder: 6,
                status: .done
            ),
            makeTodo(
                id: "archived-overdue",
                windowStart: "2026-05-01",
                windowEnd: "2026-05-02",
                sortOrder: 7,
                status: .archived
            ),
            makeTodo(
                id: "archived-overdue-2",
                windowStart: "2026-05-01",
                windowEnd: "2026-05-02",
                sortOrder: 8,
                status: .archived
            )
        ]

        let queryResult = OverduePendingTodoQuery(today: today).apply(to: todos).map(\.id)
        let panelResult = FamilyDataStore.overduePendingTodos(from: todos, today: today).map(\.id)

        #expect(panelResult == queryResult)
        #expect(panelResult == ["earliest-end", "same-end-earlier-start", "same-end-later-start"])
    }

    @Test("reschedule panel Todo persists despite min interval violation")
    @MainActor func reschedulePanelTodoPersistsDespiteMinIntervalViolation() async {
        let scenario = makeRescheduleScenario()
        let store = scenario.store
        let repo = scenario.repo

        let fixedTodayPanelIds = FamilyDataStore.overduePendingTodos(
            from: store.todos,
            today: "2026-05-31"
        ).map(\.id)
        #expect(fixedTodayPanelIds == ["dose-1", "dose-2"])
        #expect(store.rescheduleItems.map(\.id).contains("dose-2"))
        #expect(!store.rescheduleItems.map(\.id).contains("done-overdue"))
        #expect(!store.rescheduleItems.map(\.id).contains("active-window"))

        var committed = scenario.target
        committed.windowStart = "2026-05-15"
        committed.windowEnd = "2026-05-15"
        repo.chainShiftTransactionResult = [committed]
        let vm = ScheduleEditViewModel(todo: scenario.target, store: store, now: fixedNow("2026-05-01"))
        vm.selectedDate = Date.fromISODateString("2026-05-15")
        await vm.executeShift(mode: .soloRelative)

        #expect(vm.errorMessage == nil)
        #expect(vm.isDismissed == true)
        #expect(store.todos.first { $0.id == "dose-2" }?.windowStart == "2026-05-15")
        #expect(repo.batchUpdateCalled == false)
        #expect(repo.chainShiftTransactionCalled)
    }

    @MainActor
    private func makeRescheduleScenario() -> Scenario {
        let previous = makeTodo(
            id: "dose-1",
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            sortOrder: 1
        )
        let target = makeTodo(
            id: "dose-2",
            windowStart: "2026-05-20",
            windowEnd: "2026-05-20",
            sortOrder: 2,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var doneOverdue = makeTodo(
            id: "done-overdue",
            windowStart: "2026-05-10",
            windowEnd: "2026-05-10",
            sortOrder: 3
        )
        doneOverdue.status = .done
        let activeWindow = makeTodo(
            id: "active-window",
            windowStart: "2026-05-01",
            windowEnd: Date().isoDateString,
            sortOrder: 4
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [previous, target, doneOverdue, activeWindow]
        return Scenario(store: store, repo: repo, target: target)
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int,
        minIntervalFromPrevious: DateComponents? = nil,
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "sub-1",
            title: "Vaccination",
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
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    @MainActor
    private func seedActor(in store: FamilyDataStore) {
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: "parent",
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
    }
}
