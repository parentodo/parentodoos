import XCTest
@testable import Parentodo

/// Regression tests for the 2026-04-14 fix: past-target shift must
/// move the target itself along with the rest of the chain.
///
/// Prior to the fix, `shiftWithChain` filtered `$0.windowStart >= today`,
/// which silently dropped the target whenever the user shifted a past-dated
/// item — the UI reported "no changes" while the chain below it did move.
/// Rescheduling is a whole-chain operation; the filter was removed.
///
/// See `ScheduleShiftService.shiftWithChain` (filter removed at guideId/
/// windowStart-target boundary) and `reassignSortOrder` (filter removed —
/// all open items participate regardless of date).
final class ScheduleShiftPastTargetTests: XCTestCase {

    // MARK: - Helpers

    private func makeTodo(
        id: String,
        guideId: String? = "g1",
        sortOrder: Int,
        windowStart: String,
        windowEnd: String? = nil,
        status: TodoStatus = .open,
        createdAt: Date? = nil
    ) -> Todo {
        let end = windowEnd ?? ScheduleShiftService.addDays(7, to: windowStart)
        return Todo(
            id: id,
            guideId: guideId,
            guideItemId: guideId != nil ? "gi_\(id)" : nil,
            title: "Todo \(id)",
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: end,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: createdAt
        )
    }

    // MARK: - Chain: past target participates

    /// User is shifting a past-dated item. The target's own windowStart is
    /// before today, so the pre-fix `windowStart >= today` filter would have
    /// excluded the target from its own chain shift — a silent no-op to the
    /// user. Post-fix, the target must move along with everything downstream.
    func test_shiftWithChain_targetInPast_targetItselfMoves() {
        let today = "2026-04-14"
        let pastTarget = makeTodo(id: "past", sortOrder: 1, windowStart: "2026-04-10")
        let futureMember = makeTodo(id: "future", sortOrder: 2, windowStart: "2026-04-20")
        let allTodos = [pastTarget, futureMember]

        let result = ScheduleShiftService.shiftWithChain(
            target: pastTarget, allTodos: allTodos, deltaDays: 5, today: today
        )

        let movedPast = result.first(where: { $0.id == "past" })
        XCTAssertNotNil(movedPast, "Past target must appear in chain results")
        XCTAssertEqual(movedPast?.windowStart, "2026-04-15",
                       "Past target's windowStart must shift by deltaDays")
        XCTAssertEqual(movedPast?.userDeltaDays, 5)
    }

    /// When the user shifts a past target, every subsequent open item in the
    /// same guide (including today and future items) must move by the same
    /// delta. The chain is the target plus everything at or after target's
    /// windowStart — `today` is irrelevant to membership.
    func test_shiftWithChain_pastTarget_allSubsequentMoveByDelta() {
        let today = "2026-04-14"
        let pastTarget = makeTodo(id: "past", sortOrder: 1, windowStart: "2026-04-10")
        let alsoPast = makeTodo(id: "p2", sortOrder: 2, windowStart: "2026-04-12")
        let todayItem = makeTodo(id: "today", sortOrder: 3, windowStart: "2026-04-14")
        let future = makeTodo(id: "future", sortOrder: 4, windowStart: "2026-04-20")
        let allTodos = [pastTarget, alsoPast, todayItem, future]

        let result = ScheduleShiftService.shiftWithChain(
            target: pastTarget, allTodos: allTodos, deltaDays: 3, today: today
        )

        // Every item at or after pastTarget's windowStart must shift +3 days.
        // All four qualify (04-10, 04-12, 04-14, 04-20 are all >= 04-10).
        XCTAssertEqual(result.first(where: { $0.id == "past" })?.windowStart, "2026-04-13")
        XCTAssertEqual(result.first(where: { $0.id == "p2" })?.windowStart, "2026-04-15")
        XCTAssertEqual(result.first(where: { $0.id == "today" })?.windowStart, "2026-04-17")
        XCTAssertEqual(result.first(where: { $0.id == "future" })?.windowStart, "2026-04-23")
    }

    /// Items with windowStart strictly before the target's windowStart are
    /// still excluded — the chain starts at the target, it doesn't reach
    /// backwards. `today` does not affect this boundary.
    func test_shiftWithChain_pastTarget_itemsBeforeTargetStillExcluded() {
        let today = "2026-04-20"
        let beforeTarget = makeTodo(id: "before", sortOrder: 1, windowStart: "2026-04-05")
        let target = makeTodo(id: "target", sortOrder: 2, windowStart: "2026-04-10")
        let after = makeTodo(id: "after", sortOrder: 3, windowStart: "2026-04-15")
        let allTodos = [beforeTarget, target, after]

        let result = ScheduleShiftService.shiftWithChain(
            target: target, allTodos: allTodos, deltaDays: 7, today: today
        )

        // Items before target stay where they are. Still appear in the re-sort
        // output (reassignSortOrder includes all open members for contiguous
        // sortOrder) but their windowStart is unchanged.
        XCTAssertEqual(result.first(where: { $0.id == "before" })?.windowStart, "2026-04-05",
                       "Item before target must not shift")
        XCTAssertEqual(result.first(where: { $0.id == "target" })?.windowStart, "2026-04-17")
        XCTAssertEqual(result.first(where: { $0.id == "after" })?.windowStart, "2026-04-22")
    }

    // MARK: - Solo: past target participates

    /// Solo-shifting a past-dated target must move that target. The pre-fix
    /// `reassignSortOrder` filter hid the target from the re-sort set when
    /// its windowStart was before today, producing a results array that
    /// omitted the shifted target entirely.
    func test_shiftSolo_pastTarget_targetAppearsInResults() {
        let today = "2026-04-14"
        let pastTarget = makeTodo(id: "past", sortOrder: 1, windowStart: "2026-04-10")
        let future = makeTodo(id: "future", sortOrder: 2, windowStart: "2026-04-20")
        let allTodos = [pastTarget, future]

        let result = ScheduleShiftService.shiftSolo(
            target: pastTarget, allTodos: allTodos, newStartDate: "2026-04-18", today: today
        )

        let moved = result.first(where: { $0.id == "past" })
        XCTAssertNotNil(moved, "Solo-shifted past target must appear in results")
        XCTAssertEqual(moved?.windowStart, "2026-04-18")
    }

    /// After a solo shift, sortOrder must be contiguous 1…N across all open
    /// members in the guide — including past-dated ones.
    func test_shiftSolo_pastTarget_invariantHoldsAcrossAllOpenMembers() {
        let today = "2026-04-14"
        let p1 = makeTodo(id: "p1", sortOrder: 1, windowStart: "2026-04-05")
        let p2 = makeTodo(id: "p2", sortOrder: 2, windowStart: "2026-04-10")
        let f1 = makeTodo(id: "f1", sortOrder: 3, windowStart: "2026-04-20")
        let allTodos = [p1, p2, f1]

        // Move p2 to after f1 — re-sort should produce p1=1, f1=2, p2=3
        let result = ScheduleShiftService.shiftSolo(
            target: p2, allTodos: allTodos, newStartDate: "2026-04-25", today: today
        )

        XCTAssertEqual(result.count, 3, "All open members present in re-sort output")
        XCTAssertEqual(result.first(where: { $0.id == "p1" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "f1" })?.sortOrder, 2)
        XCTAssertEqual(result.first(where: { $0.id == "p2" })?.sortOrder, 3)
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                      "Guide-wide sortOrder invariant must hold after past-target solo shift")
    }

    // MARK: - Done / deleted are still excluded (date-independent filter)

    /// The shift filter excludes non-open status regardless of date. A past
    /// completed todo must not re-appear when the user shifts a sibling.
    func test_shiftWithChain_pastCompletedItems_remainExcluded() {
        let today = "2026-04-14"
        let doneInPast = makeTodo(id: "done", sortOrder: 1, windowStart: "2026-04-05", status: .done)
        let target = makeTodo(id: "target", sortOrder: 2, windowStart: "2026-04-10")
        let future = makeTodo(id: "future", sortOrder: 3, windowStart: "2026-04-20")
        let allTodos = [doneInPast, target, future]

        let result = ScheduleShiftService.shiftWithChain(
            target: target, allTodos: allTodos, deltaDays: 3, today: today
        )

        XCTAssertNil(result.first(where: { $0.id == "done" }),
                     "Completed past item must stay excluded — status filter is independent of date")
    }
}
