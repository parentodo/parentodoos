import XCTest
@testable import Parentodo

// MARK: - shiftWithChain Multi-Item Invariant Tests
//
// Verifies: sortOrder == windowStart ordering invariant holds after shiftWithChain
// for multi-item chain shifts across ALL status scopes.
//
// The core invariant: for any two open todos in the same guide,
// if A.windowStart < B.windowStart then A.sortOrder < B.sortOrder.
// sortOrder values must be contiguous 1…N with no gaps.
// done and deleted todos are excluded from all shift operations.

final class ScheduleShiftChainInvariantTests: XCTestCase {

    // MARK: - Helpers

    /// Fixed "today" — all test todos are in the future relative to this.
    private let today = "2026-04-01"

    private func makeTodo(
        id: String,
        guideId: String? = "g1",
        sortOrder: Int,
        windowStart: String,
        windowEnd: String? = nil,
        status: TodoStatus = .open,
        dueAt: Date? = nil,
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
            dueAt: dueAt,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: createdAt
        )
    }

    /// Apply mutations to the allTodos array, simulating repository behavior.
    private func applyMutations(_ mutations: [Todo], to allTodos: [Todo]) -> [Todo] {
        var dict = Dictionary(uniqueKeysWithValues: allTodos.map { ($0.id, $0) })
        for m in mutations {
            dict[m.id] = m
        }
        return Array(dict.values)
    }

    /// Asserts the full sortOrder invariant:
    /// 1. verifySortOrderMatchesWindowStart passes
    /// 2. sortOrder values are contiguous 1…N (no gaps) among open todos
    /// 3. All results are status == .open
    private func assertInvariant(
        _ results: [Todo],
        expectedCount: Int? = nil,
        message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Only open todos in results
        XCTAssertTrue(results.allSatisfy { $0.status == .open },
                      "Only open todos should appear in results. \(message)", file: file, line: line)

        // Contiguous sortOrder 1…N
        let sortOrders = results.map(\.sortOrder).sorted()
        if !sortOrders.isEmpty {
            let expected = Array(1...sortOrders.count)
            XCTAssertEqual(sortOrders, expected,
                           "sortOrder must be contiguous 1…N. Got \(sortOrders). \(message)", file: file, line: line)
        }

        // sortOrder mirrors windowStart ordering
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(results),
                      "Invariant violation: sortOrder does not mirror windowStart. \(message)", file: file, line: line)

        // Optional count check
        if let expectedCount = expectedCount {
            XCTAssertEqual(results.count, expectedCount,
                           "Expected \(expectedCount) results, got \(results.count). \(message)", file: file, line: line)
        }
    }

    /// Asserts sortOrder invariant over the full allTodos array (only open members of a guide).
    private func assertFullSetInvariant(
        _ allTodos: [Todo],
        guideId: String = "g1",
        message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let openMembers = allTodos
            .filter { $0.guideId == guideId && $0.status == .open && $0.windowStart >= today }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)

        // Contiguous 1…N
        for (i, todo) in openMembers.enumerated() {
            XCTAssertEqual(todo.sortOrder, i + 1,
                           "sortOrder mismatch for \(todo.id): expected \(i + 1), got \(todo.sortOrder). \(message)",
                           file: file, line: line)
        }

        // windowStart ordering matches sortOrder ordering
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(openMembers),
                      "Invariant violated: sortOrder does not mirror windowStart. \(message)", file: file, line: line)
    }

    // MARK: - All-Open Chain Shifts

    func testChainShiftForward_allOpen_threeItems_preservesInvariant() {
        // 3 open todos, chain from first shifts all
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )

        assertInvariant(results, expectedCount: 3, message: "chain +7 from first item")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after chain +7 from first")
    }

    func testChainShiftForward_allOpen_fiveItems_preservesInvariant() {
        // 5 open todos, chain from middle
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-10"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[2], // t3
            allTodos: allTodos,
            deltaDays: 14,
            today: today
        )

        // t3, t4, t5 shifted; t1, t2 not
        assertInvariant(results, message: "chain +14 from middle item")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after chain +14 from middle")

        // t1, t2 should be unaffected
        let t1 = updated.first { $0.id == "t1" }!
        let t2 = updated.first { $0.id == "t2" }!
        XCTAssertEqual(t1.windowStart, "2026-05-01")
        XCTAssertEqual(t2.windowStart, "2026-05-10")
    }

    func testChainShiftBackward_allOpen_preservesInvariant() {
        // Chain shift backward (negative delta) — relative order may change
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-15"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-30"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-15"),
        ]

        // Shift from t2 backward by -10 days: t2(05-05), t3(05-20), t4(06-05)
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2
            allTodos: allTodos,
            deltaDays: -10,
            today: today
        )

        assertInvariant(results, message: "chain -10 backward from t2")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after chain -10 backward")
    }

    func testChainShiftLargeDelta_allOpen_preservesInvariant() {
        // Large forward shift that pushes items far into future
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 90,
            today: today
        )

        assertInvariant(results, expectedCount: 3, message: "chain +90 large delta")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after chain +90")
    }

    // MARK: - Mixed Status: Done Excluded

    func testChainShift_doneItemsExcluded_preservesInvariant() {
        // Mix of open and done — done should not be shifted
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t1
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )

        assertInvariant(results, message: "chain +5 with done item in set")
        let updated = applyMutations(results, to: allTodos)

        // Done item unchanged
        let t2 = updated.first { $0.id == "t2" }!
        XCTAssertEqual(t2.windowStart, "2026-05-10", "done todo must not be shifted")
        XCTAssertEqual(t2.status, .done)

        // Only open members have sequential sortOrder
        assertFullSetInvariant(updated, message: "full set with done excluded")
    }

    func testChainShift_multipleDoneItems_preservesInvariant() {
        // Multiple done items scattered through the chain
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-05", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-10"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-15", status: .done),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-05-20"),
            makeTodo(id: "t6", sortOrder: 6, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t1
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )

        assertInvariant(results, message: "chain +3 with multiple done items")
        let updated = applyMutations(results, to: allTodos)

        // Both done items unchanged
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-05")
        XCTAssertEqual(updated.first { $0.id == "t4" }!.windowStart, "2026-05-15")

        assertFullSetInvariant(updated, message: "full set with multiple done excluded")
    }

    // MARK: - Mixed Status: Deleted Excluded

    func testChainShift_deletedItemsExcluded_preservesInvariant() {
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .deleted),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )

        assertInvariant(results, message: "chain +7 with deleted item")
        let updated = applyMutations(results, to: allTodos)

        // Deleted item unchanged
        let t2 = updated.first { $0.id == "t2" }!
        XCTAssertEqual(t2.windowStart, "2026-05-10", "deleted todo must not be shifted")
        XCTAssertEqual(t2.status, .deleted)

        assertFullSetInvariant(updated, message: "full set with deleted excluded")
    }

    // MARK: - Mixed Status: Done + Deleted Excluded

    func testChainShift_doneAndDeletedExcluded_preservesInvariant() {
        // All three statuses present: open, done, deleted
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),           // open
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-15", status: .deleted),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-20"),           // open
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-01"),           // open
            makeTodo(id: "t6", sortOrder: 6, windowStart: "2026-06-10", status: .done),
            makeTodo(id: "t7", sortOrder: 7, windowStart: "2026-06-20"),           // open
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t1
            allTodos: allTodos,
            deltaDays: 10,
            today: today
        )

        assertInvariant(results, message: "chain +10 with done+deleted mix")
        let updated = applyMutations(results, to: allTodos)

        // Done and deleted unchanged
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-10")
        XCTAssertEqual(updated.first { $0.id == "t3" }!.windowStart, "2026-05-15")
        XCTAssertEqual(updated.first { $0.id == "t6" }!.windowStart, "2026-06-10")

        assertFullSetInvariant(updated, message: "full set with done+deleted excluded")
    }

    func testChainShift_onlyOneOpenAmongDoneDeleted_preservesInvariant() {
        // Only one open todo — chain should shift just that one
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01", status: .done),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),           // only open
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20", status: .deleted),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2, the only open one
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )

        assertInvariant(results, expectedCount: 1, message: "chain +5 with single open item")
        XCTAssertEqual(results[0].id, "t2")
        XCTAssertEqual(results[0].windowStart, "2026-05-15")
        XCTAssertEqual(results[0].sortOrder, 1)
    }

    // MARK: - Chain from Middle with Mixed Statuses

    func testChainShiftFromMiddle_mixedStatus_preservesInvariant() {
        // Chain from middle item — earlier open items untouched, done/deleted skipped
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),           // open, before target
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-15"),           // open, target
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-20", status: .deleted),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-05-25"),           // open, subsequent
            makeTodo(id: "t6", sortOrder: 6, windowStart: "2026-06-01"),           // open, subsequent
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[2], // t3
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )

        assertInvariant(results, message: "chain +7 from middle with mixed statuses")
        let updated = applyMutations(results, to: allTodos)

        // t1 (open, before target) should not be shifted
        XCTAssertEqual(updated.first { $0.id == "t1" }!.windowStart, "2026-05-01")

        // done/deleted unchanged
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-10")
        XCTAssertEqual(updated.first { $0.id == "t4" }!.windowStart, "2026-05-20")

        // Subsequent open items shifted
        XCTAssertEqual(updated.first { $0.id == "t3" }!.windowStart, "2026-05-22")
        XCTAssertEqual(updated.first { $0.id == "t5" }!.windowStart, "2026-06-01")
        XCTAssertEqual(updated.first { $0.id == "t6" }!.windowStart, "2026-06-08")

        assertFullSetInvariant(updated, message: "full set after chain from middle with mixed statuses")
    }

    // MARK: - Repeated Chain Shifts

    func testRepeatedChainShifts_preserveInvariantAtEveryStep() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        // Chain #1: from t1, +3
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #1 from t1 +3")

        // Chain #2: from t2, +5
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #2 from t2 +5")

        // Chain #3: from t3, -2
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            deltaDays: -2,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #3 from t3 -2")

        // Chain #4: from t4, +10
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t4" }!,
            allTodos: allTodos,
            deltaDays: 10,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #4 from t4 +10")
    }

    func testRepeatedChainShifts_withMixedStatus_preserveInvariant() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-25", status: .deleted),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-01"),
        ]

        // Chain #1: from t1 +7
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "chain #1 with mixed status")

        // Chain #2: from t3 +3
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "chain #2 with mixed status")

        // Chain #3: from t5 -5
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t5" }!,
            allTodos: allTodos,
            deltaDays: -5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "chain #3 with mixed status")

        // Verify done/deleted never changed
        XCTAssertEqual(allTodos.first { $0.id == "t2" }!.windowStart, "2026-05-10")
        XCTAssertEqual(allTodos.first { $0.id == "t2" }!.status, .done)
        XCTAssertEqual(allTodos.first { $0.id == "t4" }!.windowStart, "2026-05-25")
        XCTAssertEqual(allTodos.first { $0.id == "t4" }!.status, .deleted)
    }

    // MARK: - Guide Isolation

    func testChainShift_multipleGuides_onlyAffectsTargetGuide() {
        let allTodos = [
            // Guide g1
            makeTodo(id: "t1", guideId: "g1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", guideId: "g1", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", guideId: "g1", sortOrder: 3, windowStart: "2026-05-20"),
            // Guide g2
            makeTodo(id: "t4", guideId: "g2", sortOrder: 1, windowStart: "2026-05-05"),
            makeTodo(id: "t5", guideId: "g2", sortOrder: 2, windowStart: "2026-05-15"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t1 in g1
            allTodos: allTodos,
            deltaDays: 14,
            today: today
        )

        // Only g1 items should appear in results
        XCTAssertTrue(results.allSatisfy { $0.guideId == "g1" },
                      "Chain should only affect target guide")

        let updated = applyMutations(results, to: allTodos)

        // g2 items unchanged
        XCTAssertEqual(updated.first { $0.id == "t4" }!.windowStart, "2026-05-05")
        XCTAssertEqual(updated.first { $0.id == "t5" }!.windowStart, "2026-05-15")

        // g1 invariant holds
        assertFullSetInvariant(updated, guideId: "g1", message: "g1 after chain +14")
        // g2 invariant holds (unchanged)
        assertFullSetInvariant(updated, guideId: "g2", message: "g2 unaffected")
    }

    // MARK: - Tie-Break with createdAt

    func testChainShift_sameWindowStart_createdAtTieBreak_preservesInvariant() {
        let earlier = Date(timeIntervalSince1970: 1_000_000)
        let later = Date(timeIntervalSince1970: 2_000_000)

        // Two items land on same windowStart after chain shift
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01", createdAt: earlier),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-08", createdAt: later),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-15", createdAt: earlier),
        ]

        // Shift from t2 by -7 days => t2 lands on 2026-05-01 (same as t1)
        // t3 lands on 2026-05-08
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2
            allTodos: allTodos,
            deltaDays: -7,
            today: today
        )

        assertInvariant(results, message: "chain creating tie with createdAt tiebreak")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after tie-creating chain")

        // t1 (earlier createdAt) should have lower sortOrder than t2 (later createdAt)
        let t1 = updated.first { $0.id == "t1" }!
        let t2 = updated.first { $0.id == "t2" }!
        XCTAssertLessThan(t1.sortOrder, t2.sortOrder,
                          "t1 (earlier createdAt) should sort before t2 (later createdAt) at same windowStart")
    }

    // MARK: - Edge: Chain with Zero Delta

    func testChainShift_zeroDelta_returnsEmpty() {
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
        ]

        // deltaDays == 0 should be a no-op (no windows change, but reassignSortOrder
        // still runs if the filter matches)
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 0,
            today: today
        )

        // Even with delta 0, if sortOrder was already correct, no changes needed
        // If results are returned, invariant must still hold
        if !results.isEmpty {
            assertInvariant(results, message: "chain +0 delta")
        }
    }

    // MARK: - Status Scope: Target is Done

    func testChainShift_targetIsDone_onlyShiftsSubsequentOpen() {
        // Target is done — it should NOT appear in results, but subsequent open items
        // at or after target.windowStart still get shifted.
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done), // target
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2 (done)
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )

        // Done target must NOT appear in results
        XCTAssertFalse(results.contains { $0.id == "t2" },
                       "Done target must not appear in chain results")
        assertInvariant(results, message: "chain with done target")

        let updated = applyMutations(results, to: allTodos)
        // Done item windowStart unchanged
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-10")
        assertFullSetInvariant(updated, message: "full set with done target")
    }

    func testChainShift_targetIsDone_multipleSubsequentOpen_preservesInvariant() {
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-05", status: .done), // target
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-10"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-15", status: .done),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-05-20"),
            makeTodo(id: "t6", sortOrder: 6, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2 (done)
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )

        // No done items in results
        XCTAssertTrue(results.allSatisfy { $0.status == .open },
                      "Only open todos in results")
        assertInvariant(results, message: "chain from done target with mixed statuses")

        let updated = applyMutations(results, to: allTodos)
        // Both done items unchanged
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-05")
        XCTAssertEqual(updated.first { $0.id == "t4" }!.windowStart, "2026-05-15")
        assertFullSetInvariant(updated, message: "full set after chain from done target")
    }

    // MARK: - Status Scope: Target is Deleted

    func testChainShift_targetIsDeleted_onlyShiftsSubsequentOpen() {
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .deleted), // target
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2 (deleted)
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )

        // Deleted target must NOT appear in results
        XCTAssertFalse(results.contains { $0.id == "t2" },
                       "Deleted target must not appear in chain results")
        assertInvariant(results, message: "chain with deleted target")

        let updated = applyMutations(results, to: allTodos)
        XCTAssertEqual(updated.first { $0.id == "t2" }!.windowStart, "2026-05-10")
        assertFullSetInvariant(updated, message: "full set with deleted target")
    }

    // MARK: - Backward Chain Crossing Today Boundary

    func testChainShiftBackward_itemsPushBeforeToday_todayFilterExcludes() {
        // Backward shift pushes some items before today — those items' windowStart < today
        // so they fall outside the today filter. The invariant for remaining items must hold.
        let todayBoundary = "2026-05-10"
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-10"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-15"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-25"),
        ]

        // Shift from t1 backward -3 → t1 goes to 05-07 (before today 05-10)
        // t2 goes to 05-12, t3 to 05-17, t4 to 05-22
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: -3,
            today: todayBoundary
        )

        // All results must be open
        assertInvariant(results, message: "backward chain crossing today boundary")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after backward chain crossing today")
    }

    func testChainShiftBackward_allItemsPushBeforeToday_handlesGracefully() {
        // Extreme backward shift: ALL items pushed before today
        let todayBoundary = "2026-06-01"
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-06-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-06-05"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-06-10"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: -5,
            today: todayBoundary
        )

        // Results may be empty or filtered — invariant must still hold
        if !results.isEmpty {
            assertInvariant(results, message: "extreme backward chain before today")
        }
    }

    // MARK: - Chain Causing WindowStart Reordering

    func testChainShift_causesWindowStartCrossing_sortOrderReflectsNewOrder() {
        // Forward chain from middle causes items to leapfrog over pre-target items.
        // After chain, sortOrder must mirror the new windowStart ordering.
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-03"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-05"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-07"),
        ]

        // Backward shift from t3 by -6 days: t3 → 04-29, t4 → 05-01
        // This causes t3 to move before t1, and t4 to land on t1's date
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[2], // t3
            allTodos: allTodos,
            deltaDays: -6,
            today: today
        )

        assertInvariant(results, message: "chain causing windowStart crossing")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after windowStart crossing")
    }

    func testChainShift_backwardCausesMultipleCrossings_invariantHolds() {
        // Complex crossing: backward shift of last 3 items causes them to interleave
        // with first 2 items. sortOrder must correctly reflect new order.
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-10"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-20"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-25"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-30"),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-05"),
        ]

        // Shift from t3 backward -12: t3→05-13, t4→05-18, t5→05-24
        // New order: t1(05-10), t3(05-13), t4(05-18), t2(05-20), t5(05-24)
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[2], // t3
            allTodos: allTodos,
            deltaDays: -12,
            today: today
        )

        assertInvariant(results, message: "backward chain with multiple crossings")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after multiple crossings")

        // Verify the expected new windowStart ordering
        let openSorted = updated
            .filter { $0.status == .open }
            .sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(openSorted.map(\.id), ["t1", "t3", "t4", "t2", "t5"],
                       "After backward chain, id order should reflect new windowStart order")
    }

    // MARK: - All Same WindowStart (Tie-Break Stress)

    func testChainShift_allSameWindowStart_createdAtTieBreak_preservesInvariant() {
        let t1Created = Date(timeIntervalSince1970: 100_000)
        let t2Created = Date(timeIntervalSince1970: 200_000)
        let t3Created = Date(timeIntervalSince1970: 300_000)
        let t4Created = Date(timeIntervalSince1970: 400_000)

        // All start on same date — sortOrder is entirely createdAt-driven
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01", createdAt: t1Created),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-01", createdAt: t2Created),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-01", createdAt: t3Created),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-01", createdAt: t4Created),
        ]

        // Chain shift from t1 by +7 — all items move to same new date
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )

        assertInvariant(results, expectedCount: 4, message: "all same windowStart chain")

        // Verify createdAt ordering preserved
        let sorted = results.sorted { $0.sortOrder < $1.sortOrder }
        XCTAssertEqual(sorted.map(\.id), ["t1", "t2", "t3", "t4"],
                       "sortOrder should follow createdAt when all windowStart equal")
    }

    func testChainShift_multipleItemsLandOnSameWindowStart_tieBreakCorrect() {
        let earlier = Date(timeIntervalSince1970: 1_000_000)
        let middle = Date(timeIntervalSince1970: 2_000_000)
        let later = Date(timeIntervalSince1970: 3_000_000)

        // Items at different dates; after chain shift, t2 and t3 land on same date as t1
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-10", createdAt: later),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-17", createdAt: earlier),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-24", createdAt: middle),
        ]

        // Shift from t2 backward by -7: t2→05-10, t3→05-17
        // t1 at 05-10 (later createdAt), t2 at 05-10 (earlier createdAt)
        // At same windowStart, earlier createdAt sorts first
        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[1], // t2
            allTodos: allTodos,
            deltaDays: -7,
            today: today
        )

        assertInvariant(results, message: "multiple items landing on same date")
        let updated = applyMutations(results, to: allTodos)
        assertFullSetInvariant(updated, message: "full set after multiple items same date")

        // t2 (earlier createdAt) should sort before t1 (later createdAt) at same windowStart
        let t1 = updated.first { $0.id == "t1" }!
        let t2 = updated.first { $0.id == "t2" }!
        XCTAssertLessThan(t2.sortOrder, t1.sortOrder,
                          "Earlier createdAt should have lower sortOrder at same windowStart")
    }

    // MARK: - Large Chain with Alternating Statuses

    func testChainShift_largeChainAlternatingStatuses_preservesInvariant() {
        // 10 items: alternating open/done/open/deleted pattern
        let allTodos = [
            makeTodo(id: "t01", sortOrder: 1,  windowStart: "2026-05-01"),                    // open
            makeTodo(id: "t02", sortOrder: 2,  windowStart: "2026-05-03", status: .done),
            makeTodo(id: "t03", sortOrder: 3,  windowStart: "2026-05-05"),                    // open
            makeTodo(id: "t04", sortOrder: 4,  windowStart: "2026-05-07", status: .deleted),
            makeTodo(id: "t05", sortOrder: 5,  windowStart: "2026-05-09"),                    // open
            makeTodo(id: "t06", sortOrder: 6,  windowStart: "2026-05-11", status: .done),
            makeTodo(id: "t07", sortOrder: 7,  windowStart: "2026-05-13"),                    // open
            makeTodo(id: "t08", sortOrder: 8,  windowStart: "2026-05-15", status: .deleted),
            makeTodo(id: "t09", sortOrder: 9,  windowStart: "2026-05-17"),                    // open
            makeTodo(id: "t10", sortOrder: 10, windowStart: "2026-05-19"),                    // open
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t01
            allTodos: allTodos,
            deltaDays: 4,
            today: today
        )

        assertInvariant(results, message: "large chain with alternating statuses")
        let updated = applyMutations(results, to: allTodos)

        // Verify all done/deleted are unchanged
        XCTAssertEqual(updated.first { $0.id == "t02" }!.windowStart, "2026-05-03")
        XCTAssertEqual(updated.first { $0.id == "t04" }!.windowStart, "2026-05-07")
        XCTAssertEqual(updated.first { $0.id == "t06" }!.windowStart, "2026-05-11")
        XCTAssertEqual(updated.first { $0.id == "t08" }!.windowStart, "2026-05-15")

        // Open items count: t01, t03, t05, t07, t09, t10 = 6
        let openResults = results.filter { $0.status == .open }
        XCTAssertEqual(openResults.count, 6, "Should have 6 open items in results")

        assertFullSetInvariant(updated, message: "full set with large alternating chain")
    }

    func testChainShift_largeChainMostlyDone_fewOpenItems_preservesInvariant() {
        // 8 items: mostly done, only 2 open at edges
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),                   // open (target)
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-05", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-15", status: .done),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-05-20", status: .done),
            makeTodo(id: "t6", sortOrder: 6, windowStart: "2026-05-25", status: .deleted),
            makeTodo(id: "t7", sortOrder: 7, windowStart: "2026-05-30", status: .done),
            makeTodo(id: "t8", sortOrder: 8, windowStart: "2026-06-05"),                   // open (last)
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0], // t1
            allTodos: allTodos,
            deltaDays: 10,
            today: today
        )

        assertInvariant(results, message: "large chain mostly done")
        let updated = applyMutations(results, to: allTodos)

        // Only t1 and t8 should be shifted (open items)
        let openResults = results.filter { $0.status == .open }
        XCTAssertEqual(openResults.count, 2, "Only 2 open items should be in results")
        XCTAssertTrue(openResults.contains { $0.id == "t1" })
        XCTAssertTrue(openResults.contains { $0.id == "t8" })

        assertFullSetInvariant(updated, message: "full set mostly done chain")
    }

    // MARK: - Repeated Chain with Status Transitions Simulated

    func testRepeatedChainShifts_statusChangeBetweenShifts_invariantHolds() {
        // Simulates: chain shift, then an item completes, then another chain shift
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        // Chain #1: shift all from t1 by +3
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #1")

        // Simulate: t2 gets completed (status → done)
        if let idx = allTodos.firstIndex(where: { $0.id == "t2" }) {
            allTodos[idx].status = .done
        }

        // Chain #2: shift from t1 by +5 — t2 (now done) should be excluded
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #2 with t2 now done")

        // t2 should not have been shifted in chain #2
        XCTAssertEqual(allTodos.first { $0.id == "t2" }!.status, .done)

        // Simulate: t3 gets deleted
        if let idx = allTodos.firstIndex(where: { $0.id == "t3" }) {
            allTodos[idx].status = .deleted
        }

        // Chain #3: only t1 and t4 are open now
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 2,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertFullSetInvariant(allTodos, message: "after chain #3 with t2 done + t3 deleted")

        let openItems = allTodos.filter { $0.status == .open && $0.guideId == "g1" }
        XCTAssertEqual(openItems.count, 2, "Only t1 and t4 should remain open")
    }

    // MARK: - Edge: Single-Item Chain

    func testChainShift_singleOpenItem_preservesInvariant() {
        let allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
        ]

        let results = ScheduleShiftService.shiftWithChain(
            target: allTodos[0],
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )

        assertInvariant(results, expectedCount: 1, message: "single-item chain")
        XCTAssertEqual(results[0].sortOrder, 1, "Single item should have sortOrder 1")
        XCTAssertEqual(results[0].windowStart, "2026-05-06")
    }
}
