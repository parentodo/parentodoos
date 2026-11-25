import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel — the shift preview ends where the saved window ends")
struct ScheduleEditPreviewInclusiveEndTests {
    @Test("February moved one month previews the end of March")
    @MainActor func monthShiftOfFebruaryPreviewsEndOfMarch() throws {
        let vm = viewModel(windowStart: "2027-02-01", windowEnd: "2027-02-28")
        vm.shiftMonths = 1

        let saved = try ScheduleShiftService.shiftSolo(
            target: vm.todo,
            allTodos: [vm.todo],
            offset: DateComponents(month: 1),
            intent: .pinned,
            today: "2027-01-01"
        ).first { $0.id == vm.todo.id }
        #expect(vm.shiftedStartDate?.isoDateString == "2027-03-01")
        #expect(vm.shiftedEndDate?.isoDateString == "2027-03-31")
        #expect(vm.shiftedEndDate?.isoDateString == saved?.windowEnd)
    }

    @Test(
        "a Custom Todo moved by a month previews the end it saves, its day span kept",
        arguments: [
            ("2027-02-01", "2027-02-28", "2027-03-31"),
            ("2027-02-01", "2027-02-27", "2027-03-27"),
            ("2027-01-30", "2027-01-31", "2027-03-01")
        ]
    )
    @MainActor func customMonthShiftPreviewsSavedEnd(start: String, end: String, expectedEnd: String) throws {
        let vm = viewModel(guideId: nil, windowStart: start, windowEnd: end)
        vm.shiftMonths = 1
        let shiftedStart = try #require(vm.shiftedStartDate?.isoDateString)

        let saved = try ScheduleShiftService.shiftCustomTodo(target: vm.todo, newStartDate: shiftedStart)
        #expect(saved.windowEnd == expectedEnd)
        #expect(vm.shiftedEndDate?.isoDateString == saved.windowEnd)
    }

    @Test("a week moved three days keeps its seven days")
    @MainActor func dayShiftOfWeekMovesBothEnds() {
        let vm = viewModel(windowStart: "2027-01-10", windowEnd: "2027-01-16")
        vm.shiftDays = 3

        #expect(vm.shiftedStartDate?.isoDateString == "2027-01-13")
        #expect(vm.shiftedEndDate?.isoDateString == "2027-01-19")
    }

    @MainActor private func viewModel(
        guideId: String? = "guide-1",
        windowStart: String,
        windowEnd: String
    ) -> ScheduleEditViewModel {
        let store = FamilyDataStore(
            todoRepo: MockTodoRepository(),
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        let todo = makeScheduleEditTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        store.todos = [todo]
        return ScheduleEditViewModel(todo: todo, store: store, now: fixedNow("2027-01-01"))
    }
}
