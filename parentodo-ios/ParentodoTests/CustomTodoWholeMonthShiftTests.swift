import Foundation
import Testing
@testable import Parentodo

/// SR-075 (Q-10 and its exception OD-2, owner decisions 2026-11-22): a Custom Todo moves its start by the offset and
/// keeps its length in days, except that a whole calendar month (the 1st to that month's last day) moved to a new
/// start on a 1st stays a whole month. The rows are the server's calendar-oracle goldens G18-G22e and OD-2
/// (functions/test/lifecycle.test.js), so iOS and planChainShiftCommit write the same window.
@Suite("ScheduleShiftService — a Custom Todo keeps its days, or a whole month when it lands on a 1st")
@MainActor
struct CustomTodoWholeMonthShiftTests {
    struct Golden: Sendable, CustomStringConvertible {
        let name: String
        let start: String
        let end: String
        let offset: DateComponents
        let expected: String

        var description: String { name }
    }

    nonisolated static let goldens: [Golden] = [
        Golden(name: "G18", start: "2027-01-29", end: "2027-01-31", offset: DateComponents(month: 1),
               expected: "2027-02-28..2027-03-02"),
        Golden(name: "G18 wire", start: "2027-01-29", end: "2027-01-31", offset: DateComponents(day: 30),
               expected: "2027-02-28..2027-03-02"),
        Golden(name: "G19", start: "2027-02-01", end: "2027-02-28", offset: DateComponents(month: 1),
               expected: "2027-03-01..2027-03-31"),
        Golden(name: "G19 wire", start: "2027-02-01", end: "2027-02-28", offset: DateComponents(day: 28),
               expected: "2027-03-01..2027-03-31"),
        Golden(name: "G20", start: "2028-03-01", end: "2028-03-31", offset: DateComponents(month: -1),
               expected: "2028-02-01..2028-02-29"),
        Golden(name: "G20 wire", start: "2028-03-01", end: "2028-03-31", offset: DateComponents(day: -29),
               expected: "2028-02-01..2028-02-29"),
        Golden(name: "G21", start: "2028-02-01", end: "2028-02-29", offset: DateComponents(month: 12),
               expected: "2029-02-01..2029-02-28"),
        Golden(name: "G21 year", start: "2028-02-01", end: "2028-02-29", offset: DateComponents(year: 1),
               expected: "2029-02-01..2029-02-28"),
        Golden(name: "G21 wire", start: "2028-02-01", end: "2028-02-29", offset: DateComponents(day: 366),
               expected: "2029-02-01..2029-02-28"),
        Golden(name: "G22", start: "2027-02-21", end: "2027-02-28", offset: DateComponents(month: 1),
               expected: "2027-03-21..2027-03-28"),
        Golden(name: "G22 wire", start: "2027-02-21", end: "2027-02-28", offset: DateComponents(day: 28),
               expected: "2027-03-21..2027-03-28"),
        Golden(name: "G22a date picker wire", start: "2027-02-01", end: "2027-02-28", offset: DateComponents(day: 89),
               expected: "2027-05-01..2027-05-31"),
        Golden(name: "G22b", start: "2027-02-01", end: "2027-02-28", offset: DateComponents(month: 1, day: 1),
               expected: "2027-03-02..2027-03-29"),
        Golden(name: "G22c", start: "2027-02-01", end: "2027-02-27", offset: DateComponents(month: 1),
               expected: "2027-03-01..2027-03-27"),
        Golden(name: "G22d date picker wire", start: "2027-01-01", end: "2027-01-31", offset: DateComponents(day: 45),
               expected: "2027-02-15..2027-03-17"),
        Golden(name: "G22e", start: "2027-01-01", end: "2027-02-28", offset: DateComponents(month: 1),
               expected: "2027-02-01..2027-03-31"),
        Golden(name: "OD-2 whole month by weeks to a 1st", start: "2027-02-01", end: "2027-02-28",
               offset: DateComponents(weekOfYear: 4), expected: "2027-03-01..2027-03-31"),
        Golden(name: "OD-2 whole month to a 1st of an earlier month", start: "2027-03-01", end: "2027-03-31",
               offset: DateComponents(day: -59), expected: "2027-01-01..2027-01-31"),
        Golden(name: "OD-2 whole month to a non-1st keeps its days", start: "2027-02-01", end: "2027-02-28",
               offset: DateComponents(day: 14), expected: "2027-02-15..2027-03-14")
    ]

    @Test("the sheet's Custom move (shiftCustomTodo) writes the server's window", arguments: goldens)
    func sheetMoveMatchesServerGolden(_ golden: Golden) throws {
        let target = customTodo(golden)
        let newStart = try ScheduleShiftService.addOffset(golden.offset, to: golden.start)
        let shifted = try ScheduleShiftService.shiftCustomTodo(target: target, newStartDate: newStart)
        #expect("\(shifted.windowStart)..\(shifted.windowEnd)" == golden.expected)
        #expect(shifted.shiftIntent == .pinned(start: shifted.windowStart, end: shifted.windowEnd, precision: .day))
    }

    @Test("a chain request from a Custom target writes the server's window", arguments: goldens)
    func chainMoveMatchesServerGolden(_ golden: Golden) throws {
        let target = customTodo(golden)
        let rows = try ScheduleShiftService.shiftWithChain(target: target, allTodos: [target], offset: golden.offset)
        let shifted = try #require(rows.first)
        #expect(rows.count == 1)
        #expect("\(shifted.windowStart)..\(shifted.windowEnd)" == golden.expected)
    }

    @Test("G22b as two moves: +1 month keeps the whole month, then +1 day keeps its day count")
    func wholeMonthThenOneDay() throws {
        let first = try ScheduleShiftService.shiftCustomTodo(
            target: customTodo(start: "2027-02-01", end: "2027-02-28"), newStartDate: "2027-03-01"
        )
        #expect("\(first.windowStart)..\(first.windowEnd)" == "2027-03-01..2027-03-31")
        let second = try ScheduleShiftService.shiftCustomTodo(target: first, newStartDate: "2027-03-02")
        #expect("\(second.windowStart)..\(second.windowEnd)" == "2027-03-02..2027-04-01")
    }

    /// The sheet's floor reads the window the move writes: Feb 1-28 moved a month on ends Mar 31, so on Mar 30 the
    /// move is allowed (counting days would end it on Mar 28, before today).
    @Test("the sheet allows a whole-month move whose written end is on or after today")
    func sheetFloorReadsTheWholeMonthEnd() async {
        let target = customTodo(start: "2027-02-01", end: "2027-02-28")
        let repo = MockTodoRepository()
        let store = FamilyDataStore(todoRepo: repo, familyRepo: MockFamilyRepository(), userRepo: MockUserRepository())
        seedActor(in: store)
        store.todos = [target]
        repo.chainShiftHandler = { [weak store] in store?.todos ?? [] }
        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow("2027-03-30"))
        vm.step(.month, by: 1)

        #expect(vm.canConfirmStepperMove)
        await vm.executeCustomShift()

        #expect(vm.errorMessage == nil)
        #expect(repo.chainShiftTransactionCalled)
        let moved = store.todos.first
        #expect(moved?.windowStart == "2027-03-01")
        #expect(moved?.windowEnd == "2027-03-31")
    }

    private func customTodo(_ golden: Golden) -> Todo {
        customTodo(start: golden.start, end: golden.end)
    }

    private func customTodo(start: String, end: String) -> Todo {
        var todo = makeScheduleEditTodo(guideId: nil, windowStart: start, windowEnd: end)
        todo.precision = .day
        return todo
    }
}
