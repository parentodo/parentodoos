import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — past window refusal")
struct ScheduleEditShiftPastWindowTests {
    private var invalidTargetMessage: String {
        AppStrings.guides(
            "schedule.error.invalid_target_date",
            defaultValue: "The selected schedule date is invalid."
        )
    }

    @Test("chain shift refuses when a successor would move wholly into the past", ProcessWideStateSerialized())
    @MainActor func chainShiftRefusesWhollyPastSuccessor() async {
        let target = makeScheduleEditTodo(
            id: "target",
            windowStart: "2026-11-01",
            windowEnd: "2026-12-31",
            sortOrder: 1
        )
        let successor = makeScheduleEditTodo(
            id: "successor",
            windowStart: "2026-11-20",
            windowEnd: "2026-11-26",
            sortOrder: 2
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target, successor]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-11-14"))
        vm.sheetStep = .shiftModeSelect
        vm.adjustDays(-30)
        await vm.executeShift(mode: .withChain)

        #expect(vm.errorMessage == invalidTargetMessage)
        #expect(vm.isDismissed == false)
        #expect(vm.isApplying == false)
        #expect(vm.isLoading == false)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos == [target, successor])
    }

    @Test("solo month shift refuses when the clamped end lands before today", ProcessWideStateSerialized())
    @MainActor func soloMonthShiftRefusesPastClampedEnd() async {
        let target = makeScheduleEditTodo(
            windowStart: "2026-01-15",
            windowEnd: "2026-01-31"
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-03-01"))
        vm.sheetStep = .shiftModeSelect
        vm.adjustMonths(1)
        await vm.executeShift(mode: .soloRelative)

        #expect(vm.errorMessage == invalidTargetMessage)
        #expect(vm.isDismissed == false)
        #expect(vm.isApplying == false)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(store.todos == [target])
    }

    @Test("chain shift that keeps every row on or after today still writes", ProcessWideStateSerialized())
    @MainActor func chainShiftOnOrAfterTodayStillWrites() async throws {
        let target = makeScheduleEditTodo(
            id: "target",
            windowStart: "2026-11-01",
            windowEnd: "2026-12-31",
            sortOrder: 1
        )
        let successor = makeScheduleEditTodo(
            id: "successor",
            windowStart: "2026-11-20",
            windowEnd: "2026-11-26",
            sortOrder: 2
        )
        let repo = MockTodoRepository()
        repo.chainShiftTransactionResult = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, successor],
            offset: DateComponents(day: 1),
            today: "2026-11-14"
        )
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        store.todos = [target, successor]

        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-11-14"))
        vm.sheetStep = .shiftModeSelect
        vm.adjustDays(1)
        await vm.executeShift(mode: .withChain)

        #expect(vm.errorMessage == nil)
        #expect(vm.isDismissed)
        #expect(repo.chainShiftTransactionCalled)
        #expect(store.todos.first { $0.id == "target" }?.windowStart == "2026-11-02")
        #expect(store.todos.first { $0.id == "successor" }?.windowStart == "2026-11-21")
    }
}
