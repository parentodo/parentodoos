import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — a Todo done while the sheet is open cannot move its later Todos")
@MainActor
struct ScheduleEditChainDoneTargetTests {
    @Test("the chain option turns off and Apply shows why, with no write")
    func doneTargetDisablesChainModeAndApplyExplains() async {
        let target = makeScheduleEditTodo(id: "target", windowStart: "2026-07-01", windowEnd: "2026-07-07", sortOrder: 1)
        let successor = makeScheduleEditTodo(
            id: "successor", windowStart: "2026-08-01", windowEnd: "2026-08-07", sortOrder: 2
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [target, successor]
        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-06-01"))
        var doneElsewhere = target
        doneElsewhere.status = .done
        store.todos = [doneElsewhere, successor]
        vm.step(.day, by: 3)

        #expect(!vm.canApply(.withChain))

        await vm.executeShift(mode: .withChain)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(vm.errorMessage == ErrorText.shiftTargetNotPending)
        #expect(vm.isDismissed == false)
        #expect(store.todos.first { $0.id == "successor" }?.windowStart == "2026-08-01")
    }
}
