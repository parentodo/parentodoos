import Foundation
import Testing
@testable import Parentodo

/// SR-045 (owner decision 2026-11-22): a solo shift of a Todo that is not pending is refused with
/// target_not_pending, as the server's commitChainShift does, and nothing moves. The refusal comes before the
/// "no past schedules" floor (the model's order: not_pending, then past_window).
@Suite("ScheduleShiftService and ScheduleEditViewModel — a solo move of a done Todo is refused")
@MainActor
struct ScheduleShiftSoloDoneTargetTests {
    @Test("shiftSolo refuses a done Guide target in both solo modes", arguments: [
        ScheduleShiftService.SoloIntent.relative, .pinned
    ])
    func soloShiftOfDoneGuideTargetIsRefused(_ intent: ScheduleShiftService.SoloIntent) {
        let target = doneTodo(guideId: "guide-1", windowStart: "2026-07-01", windowEnd: "2026-07-07")
        #expect(throws: ScheduleShiftService.ShiftValidationError.targetNotPending(todoId: target.id)) {
            try ScheduleShiftService.shiftSolo(
                target: target, allTodos: [target], offset: DateComponents(day: 3), intent: intent
            )
        }
    }

    @Test("shiftCustomTodo refuses a done Custom target")
    func customShiftOfDoneTargetIsRefused() {
        let target = doneTodo(guideId: nil, windowStart: "2026-07-01", windowEnd: "2026-07-07")
        #expect(throws: ScheduleShiftService.ShiftValidationError.targetNotPending(todoId: target.id)) {
            try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: "2026-07-04")
        }
    }

    @Test("Apply of a solo move on a Guide Todo done while the sheet is open explains why and writes nothing")
    func doneGuideTargetSoloApplyExplains() async {
        let (vm, store, repo) = sheet(guideId: "guide-1", windowStart: "2026-07-01", windowEnd: "2026-07-07")
        vm.step(.day, by: 3)

        #expect(!vm.canApply(.soloRelative))
        await vm.executeShift(mode: .soloRelative)

        #expect(!repo.chainShiftTransactionCalled)
        #expect(vm.errorMessage == ErrorText.shiftTargetNotPending)
        #expect(vm.isDismissed == false)
        #expect(store.todos.first?.windowStart == "2026-07-01")
    }

    @Test("a done Custom Todo is refused as not pending even when the move would also end before today")
    func doneCustomTargetIsRefusedBeforeThePastFloor() async {
        let (vm, store, repo) = sheet(guideId: nil, windowStart: "2026-06-10", windowEnd: "2026-06-12")
        vm.step(.day, by: -30)

        await vm.executeCustomShift()

        #expect(!repo.chainShiftTransactionCalled)
        #expect(vm.errorMessage == ErrorText.shiftTargetNotPending)
        #expect(store.todos.first?.windowStart == "2026-06-10")
    }

    private func doneTodo(guideId: String?, windowStart: String, windowEnd: String) -> Todo {
        var todo = makeScheduleEditTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        todo.status = .done
        return todo
    }

    /// The sheet opens on a pending Todo, then the Todo is completed elsewhere before Apply.
    private func sheet(
        guideId: String?, windowStart: String, windowEnd: String
    ) -> (ScheduleEditViewModel, FamilyDataStore, MockTodoRepository) {
        let pending = makeScheduleEditTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [pending]
        let vm = ScheduleEditViewModel(todo: pending, store: store, now: fixedNow("2026-06-01"))
        store.todos = [doneTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)]
        return (vm, store, repo)
    }
}
