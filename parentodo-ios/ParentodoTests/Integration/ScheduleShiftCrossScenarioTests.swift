import Testing
import Foundation
@testable import Parentodo

// MARK: - Cross-Scenario Invariant Tests

/// Exercises mixed sequences of shiftSolo and shiftWithChain to verify
/// the sortOrder/windowStart invariant holds across operation boundaries.
/// Covers the exact production bug pattern where alternating between
/// solo and chain shifts caused sortOrder to diverge from windowStart ordering.
@Suite("ScheduleShiftService Cross-Scenario Invariant", .serialized, .tags(.integration))
struct ScheduleShiftCrossScenarioTests {

    // MARK: - Helpers

    /// Fixed "today" for deterministic tests — all test todos are in the future.
    private let today = "2026-04-01"

    private func makeTodo(
        id: String,
        guideId: String = "g1",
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
            guideItemId: "gi_\(id)",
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

    /// Apply mutations to the allTodos array, returning updated full list.
    /// This simulates what the repository does after receiving shift results.
    private func applyMutations(_ mutations: [Todo], to allTodos: [Todo]) -> [Todo] {
        var dict = Dictionary(uniqueKeysWithValues: allTodos.map { ($0.id, $0) })
        for m in mutations {
            dict[m.id] = m
        }
        return Array(dict.values)
    }

    /// Assert invariant: for all open todos in each guide, sortOrder ordering matches windowStart ordering.
    private func assertInvariant(
        _ todos: [Todo],
        after operation: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let result = ScheduleShiftService.verifySortOrderMatchesWindowStart(todos)
        #expect(result, "Invariant violated after \(operation): sortOrder does not mirror windowStart ordering", sourceLocation: sourceLocation)
    }

    /// Assert sortOrder values are sequential starting from 1 for open todos in a guide.
    private func assertSequentialSortOrder(
        _ todos: [Todo],
        guideId: String = "g1",
        after operation: String,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let openMembers = todos
            .filter { $0.guideId == guideId && $0.status == .open && $0.windowStart >= today }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        for (i, todo) in openMembers.enumerated() {
            #expect(todo.sortOrder == i + 1,
                    "sortOrder mismatch after \(operation): \(todo.id) has sortOrder \(todo.sortOrder), expected \(i + 1)",
                    sourceLocation: sourceLocation)
        }
    }

    // MARK: - Solo-Repeated-Then-Chain

    @Test("Solo shifts x3 then chain shift preserves sortOrder/windowStart invariant")
    func soloRepeatedThenChain() {
        // Initial state: 4 open todos in chronological order
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        assertInvariant(allTodos, after: "initial state")

        // Solo shift #1: move t1 past t2 (to 2026-05-15)
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo shift #1 (t1 → 2026-05-15)")
        assertSequentialSortOrder(allTodos, after: "solo shift #1")

        // Solo shift #2: move t3 to earliest position (2026-05-05)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-05",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo shift #2 (t3 → 2026-05-05)")
        assertSequentialSortOrder(allTodos, after: "solo shift #2")

        // Solo shift #3: move t4 between t2 and t1 (2026-05-12)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t4" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-12",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo shift #3 (t4 → 2026-05-12)")
        assertSequentialSortOrder(allTodos, after: "solo shift #3")

        // After 3 solos: order should be t3(05-05), t2(05-10), t4(05-12), t1(05-15)
        let sorted = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(sorted.map(\.id) == ["t3", "t2", "t4", "t1"])

        // Chain shift: shift from t2 (+14 days), affecting t2, t4, t1
        let chainTarget = allTodos.first { $0.id == "t2" }!
        mutations = ScheduleShiftService.shiftWithChain(
            target: chainTarget,
            allTodos: allTodos,
            deltaDays: 14,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain shift from t2 (+14 days)")
        assertSequentialSortOrder(allTodos, after: "chain shift after solos")

        // Verify t3 (before chain target) was NOT shifted
        let t3 = allTodos.first { $0.id == "t3" }!
        #expect(t3.windowStart == "2026-05-05", "t3 should be unaffected by chain from t2")

        // Verify chain-shifted todos moved +14 days
        let t2 = allTodos.first { $0.id == "t2" }!
        #expect(t2.windowStart == "2026-05-24")
    }

    // MARK: - Chain-Then-Solo

    @Test("Chain shift then solo shifts preserves sortOrder/windowStart invariant")
    func chainThenSolo() {
        // Initial state: 4 open todos
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        assertInvariant(allTodos, after: "initial state")

        // Chain shift: shift from t2 (+7 days), affects t2, t3, t4
        let chainTarget = allTodos.first { $0.id == "t2" }!
        var mutations = ScheduleShiftService.shiftWithChain(
            target: chainTarget,
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain shift from t2 (+7 days)")
        assertSequentialSortOrder(allTodos, after: "chain shift")

        // After chain: t1(05-01), t2(05-17), t3(05-27), t4(06-08)

        // Solo shift #1: move t3 before t2 (to 2026-05-05)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-05",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo shift #1 (t3 → 2026-05-05)")
        assertSequentialSortOrder(allTodos, after: "solo shift #1 after chain")

        // Solo shift #2: move t4 between t1 and t3 (to 2026-05-03)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t4" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-03",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo shift #2 (t4 → 2026-05-03)")
        assertSequentialSortOrder(allTodos, after: "solo shift #2 after chain")

        // Final order: t1(05-01), t4(05-03), t3(05-05), t2(05-17)
        let sorted = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(sorted.map(\.id) == ["t1", "t4", "t3", "t2"])
    }

    // MARK: - Alternating Solo/Chain Interleaved

    @Test("Alternating solo and chain shifts preserves invariant throughout")
    func alternatingSoloAndChain() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        // Step 1: Solo — move t1 to end
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            newStartDate: "2026-06-01",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "step 1: solo t1 → 2026-06-01")
        assertSequentialSortOrder(allTodos, after: "step 1")

        // Step 2: Chain — shift from t2 (+3 days)
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "step 2: chain from t2 +3")
        assertSequentialSortOrder(allTodos, after: "step 2")

        // Step 3: Solo — move t3 before t2
        let t2ws = allTodos.first { $0.id == "t2" }!.windowStart
        let beforeT2 = ScheduleShiftService.addDays(-2, to: t2ws)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: beforeT2,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "step 3: solo t3 before t2")
        assertSequentialSortOrder(allTodos, after: "step 3")

        // Step 4: Chain — shift from t3 (+10 days)
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            deltaDays: 10,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "step 4: chain from t3 +10")
        assertSequentialSortOrder(allTodos, after: "step 4")

        // Final: verify all sortOrders are sequential
        let sorted = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        for (i, todo) in sorted.enumerated() {
            #expect(todo.sortOrder == i + 1)
        }
    }

    // MARK: - Mixed Status During Cross-Scenario

    @Test("Cross-scenario with done/deleted todos excluded throughout")
    func crossScenarioWithMixedStatus() {
        // Mix of open, done, and deleted — only open should participate
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", status: .done),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01", status: .deleted),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-10"),
        ]

        // Solo shift: move t5 before t3
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t5" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo with mixed statuses")

        // Done/deleted should be unchanged
        #expect(allTodos.first { $0.id == "t2" }!.status == .done)
        #expect(allTodos.first { $0.id == "t4" }!.status == .deleted)

        // Chain shift from t1 (+5 days)
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain with mixed statuses")

        // Done/deleted still unchanged
        #expect(allTodos.first { $0.id == "t2" }!.windowStart == "2026-05-10", "done todo should not be shifted")
        #expect(allTodos.first { $0.id == "t4" }!.windowStart == "2026-06-01", "deleted todo should not be shifted")

        // Only open todos should have sequential sortOrder
        let openTodos = allTodos
            .filter { $0.guideId == "g1" && $0.status == .open && $0.windowStart >= today }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        for (i, todo) in openTodos.enumerated() {
            #expect(todo.sortOrder == i + 1,
                    "Open todo \(todo.id) sortOrder should be \(i + 1), got \(todo.sortOrder)")
        }
    }

    // MARK: - Tie-Break Scenario

    @Test("Cross-scenario with identical windowStart uses createdAt tie-break")
    func crossScenarioTieBreak() {
        let earlier = Date(timeIntervalSince1970: 1_000_000)
        let later = Date(timeIntervalSince1970: 2_000_000)

        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01", createdAt: earlier),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10", createdAt: later),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20", createdAt: later),
        ]

        // Solo shift: move t3 to same date as t1 — tie-break by createdAt
        // t1 has earlier createdAt, t3 has later → t1 should sort before t3
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-01",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo creating tie")

        // t1(earlier createdAt) should sort before t3(later createdAt) at same windowStart
        let tiedTodos = allTodos.filter { $0.windowStart == "2026-05-01" }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(tiedTodos.map(\.id) == ["t1", "t3"], "createdAt tie-break: earlier should come first")

        // Chain shift from first item (+3 days)
        let firstByWindow = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
            .first!
        mutations = ScheduleShiftService.shiftWithChain(
            target: firstByWindow,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain after tie-break scenario")
        assertSequentialSortOrder(allTodos, after: "chain after tie-break")
    }

    // MARK: - Backward Chain Then Solo

    @Test("Backward chain shift (negative delta) then solo preserves invariant")
    func backwardChainThenSolo() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-10"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-20"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-06-01"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-15"),
        ]

        // Chain shift backward: shift from t2 (-5 days), affects t2, t3, t4
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: -5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "backward chain from t2 (-5 days)")
        assertSequentialSortOrder(allTodos, after: "backward chain")

        // After chain: t1(05-10), t2(05-15), t3(05-27), t4(06-10)

        // Solo shift: move t3 before t1 (to 2026-05-02)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-02",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo t3 → 2026-05-02 after backward chain")
        assertSequentialSortOrder(allTodos, after: "solo after backward chain")

        // Verify t3 is now first in ordering
        let sorted = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(sorted.first?.id == "t3")
        #expect(sorted.first?.sortOrder == 1)
    }

    // MARK: - Multi-Guide Isolation

    @Test("Cross-scenario operations on different guides stay isolated")
    func multiGuideIsolation() {
        // Two guides with their own todos
        var allTodos = [
            makeTodo(id: "a1", guideId: "gA", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "a2", guideId: "gA", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "a3", guideId: "gA", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "b1", guideId: "gB", sortOrder: 1, windowStart: "2026-05-05"),
            makeTodo(id: "b2", guideId: "gB", sortOrder: 2, windowStart: "2026-05-15"),
            makeTodo(id: "b3", guideId: "gB", sortOrder: 3, windowStart: "2026-05-25"),
        ]

        // Solo shift on guide A: move a1 to end
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "a1" }!,
            allTodos: allTodos,
            newStartDate: "2026-06-01",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo on guide A")

        // Guide B should be completely untouched
        let guideB = allTodos.filter { $0.guideId == "gB" }.sorted { $0.sortOrder < $1.sortOrder }
        #expect(guideB.map(\.sortOrder) == [1, 2, 3], "Guide B sortOrders should be unchanged")
        #expect(guideB.map(\.windowStart) == ["2026-05-05", "2026-05-15", "2026-05-25"],
                "Guide B windowStarts should be unchanged")

        // Chain shift on guide B: shift from b1 (+7 days)
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "b1" }!,
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain on guide B after solo on guide A")

        // Guide A should retain its post-solo state
        let guideA = allTodos.filter { $0.guideId == "gA" }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(guideA.map(\.id) == ["a2", "a3", "a1"], "Guide A ordering should be preserved from solo shift")
        for (i, todo) in guideA.enumerated() {
            #expect(todo.sortOrder == i + 1, "Guide A sortOrder should be sequential: \(todo.id)")
        }

        // Both guides should pass invariant independently
        assertSequentialSortOrder(allTodos, guideId: "gA", after: "multi-guide final check A")
        assertSequentialSortOrder(allTodos, guideId: "gB", after: "multi-guide final check B")
    }

    // MARK: - Same Target Consecutive Operations

    @Test("Solo then chain on the same target consecutively preserves invariant")
    func sameTargetSoloThenChain() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        // Solo shift t2 forward
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-25",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo t2 → 2026-05-25")
        assertSequentialSortOrder(allTodos, after: "solo t2")

        // Immediately chain shift from same target t2 (+3 days)
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain from t2 +3 (same target as previous solo)")
        assertSequentialSortOrder(allTodos, after: "chain on same target")

        // t2 should have moved twice: 05-10 → 05-25 (solo) → 05-28 (chain)
        #expect(allTodos.first { $0.id == "t2" }!.windowStart == "2026-05-28")
    }

    @Test("Chain then solo on the same target consecutively preserves invariant")
    func sameTargetChainThenSolo() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        // Chain shift from t2 (+10 days)
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 10,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain from t2 +10")
        assertSequentialSortOrder(allTodos, after: "chain t2")

        // Immediately solo shift the same t2 back earlier
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-05",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo t2 → 2026-05-05 (same target as previous chain)")
        assertSequentialSortOrder(allTodos, after: "solo on same target after chain")

        // t2 was chain-shifted to 05-20, then solo-shifted to 05-05
        #expect(allTodos.first { $0.id == "t2" }!.windowStart == "2026-05-05")
        // t3 was chain-shifted to 05-30 and should be unaffected by solo
        #expect(allTodos.first { $0.id == "t3" }!.windowStart == "2026-05-30")
    }

    // MARK: - Chain Reversal via Solo

    @Test("Solo that reverses a chain shift restores correct sortOrder/windowStart pairing")
    func soloReversesChainShift() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        // Chain shift from t1 (+30 days) — pushes everything way forward
        var mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 30,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain all +30")

        // Now solo each one back to near-original positions (reverse the chain effect)
        for (id, newDate) in [("t1", "2026-05-02"), ("t2", "2026-05-11"), ("t3", "2026-05-21")] {
            mutations = ScheduleShiftService.shiftSolo(
                target: allTodos.first { $0.id == id }!,
                allTodos: allTodos,
                newStartDate: newDate,
                today: today
            )
            allTodos = applyMutations(mutations, to: allTodos)
            assertInvariant(allTodos, after: "solo reverse \(id) → \(newDate)")
            assertSequentialSortOrder(allTodos, after: "solo reverse \(id)")
        }

        // Order should be t1, t2, t3 again
        let sorted = allTodos
            .filter { $0.status == .open }
            .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
        #expect(sorted.map(\.id) == ["t1", "t2", "t3"])
        #expect(sorted.map(\.sortOrder) == [1, 2, 3])
    }

    // MARK: - Stale SortOrder Recovery

    @Test("Operations repair stale sortOrder from Firestore read")
    func staleSortOrderRepairedByBothPaths() {
        // Simulates the production bug: sortOrder values read from Firestore
        // are stale/desynchronized with windowStart ordering.
        // Both shiftSolo and shiftWithChain must repair them.
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 3, windowStart: "2026-05-01"),  // stale: should be 1
            makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-05-10"),  // stale: should be 2
            makeTodo(id: "t3", sortOrder: 2, windowStart: "2026-05-20"),  // stale: should be 3
        ]

        // Verify initial state IS broken
        #expect(!ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos),
                "Pre-condition: sortOrder should be desynced from windowStart")

        // Solo shift repairs the entire guide's sortOrder
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "solo on stale data")
        assertSequentialSortOrder(allTodos, after: "solo on stale data")

        // Corrupt sortOrder again (simulate stale Firestore read for other guide members)
        if let idx = allTodos.firstIndex(where: { $0.id == "t1" }) {
            allTodos[idx].sortOrder = 99
        }
        #expect(!ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos),
                "Re-corrupted: sortOrder should be desynced again")

        // Chain shift also repairs the guide's sortOrder
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        assertInvariant(allTodos, after: "chain on stale data")
        assertSequentialSortOrder(allTodos, after: "chain on stale data")
    }

    // MARK: - Diagnostic Integration

    @Test("diagnoseInvariantViolations returns empty after every cross-scenario operation")
    func diagnosticReportsNoViolationsAfterMixedOps() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        // Solo shift
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t4" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-05",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(ScheduleShiftService.diagnoseInvariantViolations(allTodos).isEmpty,
                "No violations after solo shift")

        // Chain shift
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 7,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(ScheduleShiftService.diagnoseInvariantViolations(allTodos).isEmpty,
                "No violations after chain shift following solo")

        // Solo again
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t1" }!,
            allTodos: allTodos,
            newStartDate: "2026-06-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(ScheduleShiftService.diagnoseInvariantViolations(allTodos).isEmpty,
                "No violations after second solo shift")
    }

    // MARK: - userDeltaDays Accumulation

    @Test("userDeltaDays accumulates correctly across mixed solo and chain operations")
    func userDeltaDaysAccumulatesAcrossOperations() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
        ]

        // Solo shift t2 forward 5 days (to 05-15)
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            newStartDate: "2026-05-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(allTodos.first { $0.id == "t2" }!.userDeltaDays == 5,
                "Solo +5 days should set userDeltaDays to 5")
        assertInvariant(allTodos, after: "solo t2 +5")

        // Chain shift from t2 (+3 days): t2 and t3 both shift
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 3,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(allTodos.first { $0.id == "t2" }!.userDeltaDays == 8,
                "Solo +5 then chain +3 should accumulate to 8")
        #expect(allTodos.first { $0.id == "t3" }!.userDeltaDays == 3,
                "t3 only shifted by chain +3, should be 3")
        #expect(allTodos.first { $0.id == "t1" }!.userDeltaDays == 0,
                "t1 before chain target, should be 0")
        assertInvariant(allTodos, after: "chain from t2 +3")

        // Solo shift t2 backward 10 days
        let t2current = allTodos.first { $0.id == "t2" }!.windowStart
        let newDate = ScheduleShiftService.addDays(-10, to: t2current)
        mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            newStartDate: newDate,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)
        #expect(allTodos.first { $0.id == "t2" }!.userDeltaDays == -2,
                "Solo +5, chain +3, solo -10 should accumulate to -2")
        assertInvariant(allTodos, after: "solo t2 -10")
        assertSequentialSortOrder(allTodos, after: "solo t2 -10")
    }

    // MARK: - Past Event Participation in Cross-Scenario

    @Test("Past-dated open events participate in re-sort and chain when applicable")
    func pastEventsParticipateCrossScenario() {
        // Whole-chain semantics: status filter is the only membership filter.
        // Date-based exclusion was removed — past open items participate in
        // solo re-sort and shift with the chain when their windowStart is at
        // or after the chain target's windowStart.
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-03-15"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-01"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-10"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-05-20"),
        ]

        // Solo shift: move t3 backward to 04-15. Re-sort sees all open members
        // (including past t1) so sortOrder stays contiguous across the guide.
        var mutations = ScheduleShiftService.shiftSolo(
            target: allTodos.first { $0.id == "t3" }!,
            allTodos: allTodos,
            newStartDate: "2026-04-15",
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)

        let mutatedIds = Set(mutations.map(\.id))
        #expect(mutatedIds.contains("t1"),
                "Past event t1 must appear in solo re-sort output (whole-guide membership)")
        // sortOrder by windowStart: t1(03-15)=1, t3(04-15)=2, t2(05-01)=3, t4(05-20)=4
        #expect(mutations.first { $0.id == "t1" }?.sortOrder == 1)
        #expect(mutations.first { $0.id == "t3" }?.sortOrder == 2)
        #expect(mutations.first { $0.id == "t2" }?.sortOrder == 3)
        #expect(mutations.first { $0.id == "t4" }?.sortOrder == 4)
        #expect(ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos.filter { $0.status == .open }),
                "Invariant must hold across all open todos after solo")

        // Chain shift from t2 (+5 days). Chain membership is windowStart >=
        // target.windowStart — t1 (03-15 < 05-01) stays put; t2/t3/t4 shift.
        let t1Before = allTodos.first { $0.id == "t1" }!
        mutations = ScheduleShiftService.shiftWithChain(
            target: allTodos.first { $0.id == "t2" }!,
            allTodos: allTodos,
            deltaDays: 5,
            today: today
        )
        allTodos = applyMutations(mutations, to: allTodos)

        let t1After = allTodos.first { $0.id == "t1" }!
        #expect(t1After.windowStart == t1Before.windowStart,
                "t1 windowStart unchanged — it's before chain target")
        // t1 still participates in re-sort output, so it appears with possibly
        // updated sortOrder reflecting its global position. After chain, the
        // window order is t1(03-15)=1, t3(04-15)=2, t2(05-06)=3, t4(05-25)=4.
        #expect(allTodos.first { $0.id == "t1" }?.sortOrder == 1)
        #expect(ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos.filter { $0.status == .open }),
                "Invariant must hold across all open todos after chain")
    }

    // MARK: - Exact sortOrder == Sequential Numeric Invariant

    @Test("sortOrder values are always 1-indexed sequential integers after every mixed operation")
    func sortOrderAlwaysSequential() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
        ]

        // Operation sequence: solo, chain, solo, chain, solo
        let operations: [(String, () -> [Todo])] = [
            ("solo t4→05-05",  { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t4" }!, allTodos: allTodos, newStartDate: "2026-05-05", today: self.today) }),
            ("chain t1+14",    { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t1" }!, allTodos: allTodos, deltaDays: 14, today: self.today) }),
            ("solo t3→05-02",  { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t3" }!, allTodos: allTodos, newStartDate: "2026-05-02", today: self.today) }),
            ("chain t2-3",     { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t2" }!, allTodos: allTodos, deltaDays: -3, today: self.today) }),
            ("solo t1→05-08",  { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t1" }!, allTodos: allTodos, newStartDate: "2026-05-08", today: self.today) }),
        ]

        for (label, op) in operations {
            let mutations = op()
            if !mutations.isEmpty {
                allTodos = applyMutations(mutations, to: allTodos)
            }

            // Verify exact sortOrder values: must be 1, 2, 3, ... with no gaps or duplicates
            let openSorted = allTodos
                .filter { $0.guideId == "g1" && $0.status == .open && $0.windowStart >= today }
                .sorted(by: ScheduleShiftService.windowStartThenCreatedAt)
            let sortOrders = openSorted.map(\.sortOrder)
            let expected = Array(1...openSorted.count)
            #expect(sortOrders == expected,
                    "After \(label): sortOrders \(sortOrders) should be \(expected)")
        }
    }

    // MARK: - Large Sequence Stress

    @Test("10-step mixed sequence maintains invariant at every step")
    func longMixedSequence() {
        var allTodos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-05-01"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-05-10"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-20"),
            makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-06-01"),
            makeTodo(id: "t5", sortOrder: 5, windowStart: "2026-06-10"),
        ]

        // Sequence of operations alternating solo/chain
        let steps: [(kind: String, execute: () -> [Todo])] = [
            ("solo t1→06-15", { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t1" }!, allTodos: allTodos, newStartDate: "2026-06-15", today: self.today) }),
            ("chain t2+5",    { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t2" }!, allTodos: allTodos, deltaDays: 5, today: self.today) }),
            ("solo t5→05-05", { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t5" }!, allTodos: allTodos, newStartDate: "2026-05-05", today: self.today) }),
            ("chain t3+2",    { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t3" }!, allTodos: allTodos, deltaDays: 2, today: self.today) }),
            ("solo t4→05-08", { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t4" }!, allTodos: allTodos, newStartDate: "2026-05-08", today: self.today) }),
            ("chain t5+10",   { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t5" }!, allTodos: allTodos, deltaDays: 10, today: self.today) }),
            ("solo t2→05-01", { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t2" }!, allTodos: allTodos, newStartDate: "2026-05-01", today: self.today) }),
            ("chain t4+3",    { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t4" }!, allTodos: allTodos, deltaDays: 3, today: self.today) }),
            ("solo t1→05-02", { ScheduleShiftService.shiftSolo(target: allTodos.first { $0.id == "t1" }!, allTodos: allTodos, newStartDate: "2026-05-02", today: self.today) }),
            ("chain t2+1",    { ScheduleShiftService.shiftWithChain(target: allTodos.first { $0.id == "t2" }!, allTodos: allTodos, deltaDays: 1, today: self.today) }),
        ]

        for (i, step) in steps.enumerated() {
            let mutations = step.execute()
            if !mutations.isEmpty {
                allTodos = applyMutations(mutations, to: allTodos)
            }
            assertInvariant(allTodos, after: "step \(i + 1): \(step.kind)")
            assertSequentialSortOrder(allTodos, after: "step \(i + 1): \(step.kind)")
        }
    }
}
