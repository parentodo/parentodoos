import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — the shift preview ends where the saved window ends")
struct ScheduleEditPreviewInclusiveEndTests {
    @Test("February moved one month previews the end of March")
    @MainActor func monthShiftOfFebruaryPreviewsEndOfMarch() throws {
        let vm = viewModel(windowStart: "2027-02-01", windowEnd: "2027-02-28")
        vm.shiftMonths = 1

        let saved = try ScheduleShiftService.addOffset(
            DateComponents(month: 1),
            toWindowEnd: "2027-02-28",
            shiftedStart: "2027-03-01"
        )
        #expect(vm.shiftedStartDate?.isoDateString == "2027-03-01")
        #expect(vm.shiftedEndDate?.isoDateString == "2027-03-31")
        #expect(vm.shiftedEndDate?.isoDateString == saved)
    }

    @Test("a week moved three days keeps its seven days")
    @MainActor func dayShiftOfWeekMovesBothEnds() {
        let vm = viewModel(windowStart: "2027-01-10", windowEnd: "2027-01-16")
        vm.shiftDays = 3

        #expect(vm.shiftedStartDate?.isoDateString == "2027-01-13")
        #expect(vm.shiftedEndDate?.isoDateString == "2027-01-19")
    }

    @MainActor private func viewModel(windowStart: String, windowEnd: String) -> ScheduleEditViewModel {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let todo = makeScheduleEditTodo(windowStart: windowStart, windowEnd: windowEnd)
        store.todos = [todo]
        return ScheduleEditViewModel(todo: todo, store: store, now: fixedNow("2027-01-01"))
    }
}
