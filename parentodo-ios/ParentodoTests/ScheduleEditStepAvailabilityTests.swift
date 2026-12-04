import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — arrows and Confirm follow the no-past-schedule rule")
@MainActor
struct ScheduleEditStepAvailabilityTests {
    nonisolated private static let kinds: [String?] = ["guide-1", nil]

    private func earlierArrows(_ vm: ScheduleEditViewModel) -> [ScheduleEditViewModel.StepUnit: Bool] {
        Dictionary(uniqueKeysWithValues: ScheduleEditViewModel.StepUnit.allCases.map { ($0, vm.canStep($0, by: -1)) })
    }

    @Test("today inside the window: only the day step back keeps the end on or after today", arguments: kinds)
    func todayInsideWindow(guideId: String?) {
        let vm = makeVM(guideId: guideId, windowStart: "2026-06-01", windowEnd: "2026-06-07", today: "2026-06-03")
        #expect(earlierArrows(vm) == [.day: true, .week: false, .month: false])
        #expect(ScheduleEditViewModel.StepUnit.allCases.allSatisfy { vm.canStep($0, by: 1) })
    }

    @Test("window ending today: every step back is disabled", arguments: kinds)
    func windowEndingToday(guideId: String?) {
        let vm = makeVM(guideId: guideId, windowStart: "2026-05-26", windowEnd: "2026-06-01", today: "2026-06-01")
        #expect(earlierArrows(vm) == [.day: false, .week: false, .month: false])
    }

    @Test("window ending tomorrow: the day step back lands on today and stays enabled", arguments: kinds)
    func windowEndingTomorrow(guideId: String?) {
        let vm = makeVM(guideId: guideId, windowStart: "2026-05-27", windowEnd: "2026-06-02", today: "2026-06-01")
        #expect(vm.canStep(.day, by: -1))
        vm.step(.day, by: -1)
        #expect(vm.canConfirmStepperMove)
        #expect(!vm.canStep(.day, by: -1))
    }

    @Test("Guide month step back clamps 3/31 to 2/28: enabled on 2/28, disabled on 3/1")
    func guideMonthCrossing() {
        let onEnd = makeVM(windowStart: "2026-03-01", windowEnd: "2026-03-31", today: "2026-02-28")
        #expect(onEnd.canStep(.month, by: -1))
        let dayAfter = makeVM(windowStart: "2026-03-01", windowEnd: "2026-03-31", today: "2026-03-01")
        #expect(!dayAfter.canStep(.month, by: -1))
    }

    @Test("custom month step back moves whole days: 3/1 to 2/1 is 28 days, so the end lands on 3/3")
    func customMonthCrossing() {
        // SR-075 (OD-2): a whole month moved to a 1st stays a whole month, so 3/1-3/31 lands on 2/1-2/28.
        let fullOnEnd = makeVM(guideId: nil, windowStart: "2026-03-01", windowEnd: "2026-03-31", today: "2026-02-28")
        #expect(fullOnEnd.canStep(.month, by: -1))
        let fullAfter = makeVM(guideId: nil, windowStart: "2026-03-01", windowEnd: "2026-03-31", today: "2026-03-01")
        #expect(!fullAfter.canStep(.month, by: -1))
        // Any other window keeps its days: 3/1-3/30 moved 28 days back ends on 3/2.
        let onEnd = makeVM(guideId: nil, windowStart: "2026-03-01", windowEnd: "2026-03-30", today: "2026-03-02")
        #expect(onEnd.canStep(.month, by: -1))
        let dayAfter = makeVM(guideId: nil, windowStart: "2026-03-01", windowEnd: "2026-03-30", today: "2026-03-03")
        #expect(!dayAfter.canStep(.month, by: -1))
    }

    @Test("an overdue Todo can step later, and Confirm waits until the end reaches today", arguments: kinds)
    func overdueStepsForward(guideId: String?) {
        let vm = makeVM(guideId: guideId, windowStart: "2026-05-20", windowEnd: "2026-05-26", today: "2026-06-01")
        #expect(vm.canStep(.day, by: 1))
        vm.step(.day, by: 1)
        #expect(!vm.canConfirmStepperMove)
        #expect(vm.canStep(.day, by: -1), "stepping back to the current dates is not a move")
        vm.step(.week, by: 1)
        #expect(vm.canConfirmStepperMove)
    }

    @Test("Confirm is disabled until a change is picked", arguments: kinds)
    func confirmNeedsChange(guideId: String?) {
        let vm = makeVM(guideId: guideId, windowStart: "2026-06-10", windowEnd: "2026-06-16", today: "2026-06-01")
        #expect(!vm.canConfirmStepperMove)
        vm.step(.week, by: 1)
        #expect(vm.canConfirmStepperMove)
        vm.step(.week, by: -1)
        #expect(!vm.canConfirmStepperMove)
    }

    @Test("a chain move is disabled when a successor would end before today, and Apply agrees")
    func chainSuccessorDisablesChainMode() async {
        let target = makeScheduleEditTodo(
            id: "target", windowStart: "2026-11-01", windowEnd: "2026-12-31", sortOrder: 1
        )
        let successor = makeScheduleEditTodo(
            id: "successor", windowStart: "2026-11-20", windowEnd: "2026-11-26", sortOrder: 2
        )
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [target, successor]
        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2026-11-14"))
        vm.step(.day, by: -30)

        #expect(vm.canConfirmStepperMove)
        #expect(vm.canApply(.soloRelative))
        #expect(vm.canApply(.soloPinned))
        #expect(!vm.canApply(.withChain))

        await vm.executeShift(mode: .withChain)
        #expect(!repo.chainShiftTransactionCalled)
        #expect(vm.isDismissed == false)
    }
}
