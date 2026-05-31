import Foundation

// MARK: - ScheduleShiftService

/// Pure-function engine for shifting todo schedules.
/// No side effects, no dependencies — Foundation only.
/// Mirrors ScheduleResolver pattern: enum + static methods.
enum ScheduleShiftService {

    enum SoloIntent {
        case relative
        case pinned
    }

    // MARK: - Shift With Chain

    /// 연동 이동: 대상 todo + 같은 가이드의 후속 open todo 일괄 이동.
    /// - Parameters:
    ///   - target: 이동할 기준 todo
    ///   - allTodos: 전체 todo 배열
    ///   - deltaDays: 이동할 일수 (양수=미래, 음수=과거)
    /// - Returns: 변경된 todo 배열 (대상 + 후속 open todo들)
    /// - Note: guideId로 같은 세트 필터링 (마스터 문서의 setId = 코드의 guideId).
    ///   active todo만 이동 대상.
    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        deltaDays: Int,
        today: String = Date().isoDateString
    ) -> [Todo] {
        guard let guideId = target.guideId else { return [] }
        let scopeSubscriptionId = target.subscriptionId

        // Past items in the same guide MUST shift too — rescheduling is a whole-chain
        // operation. Excluding past items causes the target itself to be skipped when
        // the user is shifting a past item, which breaks the expected UX.
        let subsequent = allTodos.filter {
            $0.guideId == guideId
                && $0.status.isActive
                && isAtOrAfterTarget($0, target: target)
                && (scopeSubscriptionId == nil || $0.subscriptionId == scopeSubscriptionId)
        }

        var mutations: [String: Todo] = [:]
        for todo in subsequent {
            var shifted = todo
            shifted.windowStart = addDays(deltaDays, to: todo.windowStart)
            shifted.windowEnd = addDays(deltaDays, to: todo.windowEnd)
            if let dueAt = todo.dueAt {
                shifted.dueAt = Calendar.current.date(byAdding: .day, value: deltaDays, to: dueAt)
            }
            shifted.userDeltaDays += deltaDays
            shifted.shiftIntent = shiftChainIntent(for: todo, deltaDays: deltaDays)
            mutations[todo.id] = shifted
        }

        // Guide-wide re-sort: reassign sortOrder from 1 based on windowStart ascending
        return reassignSortOrder(guideId: guideId, allTodos: allTodos, mutations: mutations, today: today)
    }

    /// Chain scope is target plus items at or after the target in guide order.
    /// Same-day siblings are ordered by createdAt/id, so a chain shift from the
    /// first same-window item moves the whole same-window run while a later
    /// same-window target leaves earlier siblings unchanged.
    private static func isAtOrAfterTarget(_ candidate: Todo, target: Todo) -> Bool {
        candidate.id == target.id || !windowStartThenCreatedAt(candidate, target)
    }

    // MARK: - Shift Solo

    /// 단독 이동: 대상만 이동 + 세트 내 모든 todo sortOrder 재정렬.
    /// - Parameters:
    ///   - target: 이동할 todo
    ///   - allTodos: 전체 todo 배열
    ///   - newStartDate: 새 windowStart (YYYY-MM-DD)
    /// - Returns: 변경된 todo 배열 (대상 + sortOrder가 변경된 세트 멤버들)
    /// - Note: windowEnd는 원래 window 기간을 보존하여 계산.
    ///   windowEnd = newStartDate + (originalWindowEnd - originalWindowStart).
    ///   세트 내 open todo만 sortOrder 재정렬 by windowStart.
    ///   done/deleted events are excluded from shift operations.
    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        newStartDate: String,
        intent: SoloIntent = .relative,
        today: String = Date().isoDateString
    ) -> [Todo] {
        guard let guideId = target.guideId else { return [] }

        // Calculate delta to preserve window span
        let deltaDays = daysBetween(target.windowStart, newStartDate)
        guard deltaDays != 0 else { return [] }

        // Move the target
        var shifted = target
        shifted.windowStart = newStartDate
        shifted.windowEnd = addDays(deltaDays, to: target.windowEnd)
        if let dueAt = target.dueAt {
            shifted.dueAt = Calendar.current.date(byAdding: .day, value: deltaDays, to: dueAt)
        }
        shifted.userDeltaDays += deltaDays
        shifted.shiftIntent = shiftSoloIntent(
            for: shifted,
            deltaDays: deltaDays,
            intent: intent
        )

        // Guide-wide re-sort: reassign sortOrder from 1 based on windowStart ascending
        return reassignSortOrder(guideId: guideId, allTodos: allTodos, mutations: [target.id: shifted], today: today)
    }

    // MARK: - Shift Custom Todo

    /// 커스텀 todo (guideId 없음) 직접 날짜 변경.
    /// - Parameters:
    ///   - target: 변경할 커스텀 todo
    ///   - newStartDate: 새 windowStart (YYYY-MM-DD)
    /// - Returns: 변경된 todo
    static func shiftCustomTodo(
        target: Todo,
        newStartDate: String
    ) -> Todo {
        let deltaDays = daysBetween(target.windowStart, newStartDate)
        guard deltaDays != 0 else { return target }

        var shifted = target
        shifted.windowStart = newStartDate
        shifted.windowEnd = addDays(deltaDays, to: target.windowEnd)
        if let dueAt = target.dueAt {
            shifted.dueAt = Calendar.current.date(byAdding: .day, value: deltaDays, to: dueAt)
        }
        shifted.userDeltaDays += deltaDays
        shifted.shiftIntent = pinnedIntent(for: shifted)
        return shifted
    }

    // MARK: - Guide-Wide Re-Sort

    /// Reassign sortOrder = 1… for all open set members based on windowStart ascending.
    /// `mutations` maps todo.id → mutated Todo to overlay before sorting.
    /// Returns only todos whose sortOrder actually changed OR that were mutated.
    private static func reassignSortOrder(
        guideId: String,
        allTodos: [Todo],
        mutations: [String: Todo],
        today: String = Date().isoDateString
    ) -> [Todo] {
        var setMembers = allTodos.filter { $0.guideId == guideId && $0.status.isActive }

        // Apply mutations
        for (i, member) in setMembers.enumerated() {
            if let mutated = mutations[member.id] {
                setMembers[i] = mutated
            }
        }

        let sorted = setMembers.sorted(by: windowStartThenCreatedAt)

        // Return the entire open set with reassigned sortOrder (invariant-preserving).
        // Even unchanged members are included so callers can verify the full post-condition,
        // and downstream audit/diffing can observe the complete guide state after shift.
        var results: [Todo] = []
        for (i, member) in sorted.enumerated() {
            var updated = member
            updated.sortOrder = i + 1
            results.append(updated)
        }

        // Post-condition: sortOrder ordering must mirror windowStart ordering
        assert(verifySortOrderMatchesWindowStart(results),
               "Invariant violation: sortOrder does not match windowStart ordering after shift")

        return results
    }

    // MARK: - Post-Condition Invariant

    /// Verifies that sortOrder ordering mirrors windowStart ordering for a set of results.
    /// For any two open todos in the same guide: if A.windowStart < B.windowStart
    /// then A.sortOrder < B.sortOrder. Tie-break uses createdAt ascending.
    /// Returns true when the invariant holds, false otherwise.
    static func verifySortOrderMatchesWindowStart(_ todos: [Todo]) -> Bool {
        // Group by guideId — invariant is per-guide
        let grouped = Dictionary(grouping: todos.filter { $0.guideId != nil && $0.status.isActive },
                                 by: { $0.guideId! })
        for (_, members) in grouped {
            guard members.count > 1 else { continue }

            let sortedByWindow = members.sorted(by: windowStartThenCreatedAt)
            let sortedByOrder = members.sorted { $0.sortOrder < $1.sortOrder }

            // The id sequence must be identical
            if sortedByWindow.map(\.id) != sortedByOrder.map(\.id) {
                return false
            }
        }
        return true
    }

    // MARK: - Read-Time Invariant Diagnostics

    /// Describes a single guide whose sortOrder does not mirror windowStart ordering.
    struct InvariantViolation: Sendable {
        let guideId: String
        let expectedIdOrder: [String]   // ids sorted by windowStart (then createdAt)
        let actualIdOrder: [String]     // ids sorted by sortOrder
    }

    /// Scans todos for sortOrder/windowStart ordering violations.
    /// Returns one `InvariantViolation` per guide that breaks the invariant.
    /// Pure function — no side effects; callers decide how to log.
    static func diagnoseInvariantViolations(_ todos: [Todo]) -> [InvariantViolation] {
        let grouped = Dictionary(grouping: todos.filter { $0.guideId != nil && $0.status.isActive },
                                 by: { $0.guideId! })
        var violations: [InvariantViolation] = []
        for (guideId, members) in grouped {
            guard members.count > 1 else { continue }

            let sortedByWindow = members.sorted(by: windowStartThenCreatedAt)
            let sortedByOrder = members.sorted { $0.sortOrder < $1.sortOrder }

            let expectedIds = sortedByWindow.map(\.id)
            let actualIds = sortedByOrder.map(\.id)

            if expectedIds != actualIds {
                violations.append(InvariantViolation(
                    guideId: guideId,
                    expectedIdOrder: expectedIds,
                    actualIdOrder: actualIds
                ))
            }
        }
        return violations
    }

    // MARK: - Helpers

    /// Sort comparator: windowStart ascending, then createdAt ascending, then id ascending.
    /// Deterministic tie-break — input order does not affect the result.
    /// - Todos with nil createdAt sort after those with a value.
    /// - When windowStart and createdAt both tie, `id` ascending breaks the tie.
    ///   This makes the sort **total** (total order), so callers observing the
    ///   post-shift ordering get identical results regardless of input ordering.
    static func windowStartThenCreatedAt(_ a: Todo, _ b: Todo) -> Bool {
        if a.windowStart != b.windowStart {
            return a.windowStart < b.windowStart
        }
        switch (a.createdAt, b.createdAt) {
        case let (aDate?, bDate?):
            if aDate != bDate { return aDate < bDate }
        case (nil, .some):
            return false  // nil sorts after non-nil
        case (.some, nil):
            return true   // non-nil sorts before nil
        case (nil, nil):
            break  // fall through to id tie-break
        }
        return a.id < b.id
    }

    /// Calculate days between two YYYY-MM-DD date strings.
    static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let fromDate = Date.fromISODateString(from),
              let toDate = Date.fromISODateString(to) else { return 0 }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: fromDate, to: toDate).day ?? 0
    }

    private static func shiftChainIntent(for todo: Todo, deltaDays: Int) -> ShiftIntent {
        let delta = DateComponents(day: deltaDays)
        switch todo.shiftIntent ?? .none {
        case .none:
            return .relativeOffset(delta)
        case .relativeOffset(let existing):
            return .relativeOffset(existing.addingTodoSchedulingFields(delta))
        case .pinned(let start, let end, let precision):
            let shiftedStart = Calendar.current.date(byAdding: .day, value: deltaDays, to: start) ?? start
            let shiftedEnd = Calendar.current.date(byAdding: .day, value: deltaDays, to: end) ?? end
            return .pinned(windowStart: shiftedStart, windowEnd: shiftedEnd, precision: precision)
        }
    }

    private static func shiftSoloIntent(
        for todo: Todo,
        deltaDays: Int,
        intent: SoloIntent
    ) -> ShiftIntent {
        switch intent {
        case .relative:
            return .relativeOffset(DateComponents(day: deltaDays))
        case .pinned:
            return pinnedIntent(for: todo)
        }
    }

    private static func pinnedIntent(for todo: Todo) -> ShiftIntent {
        let start = Date.fromISODateString(todo.windowStart) ?? Date(timeIntervalSince1970: 0)
        let end = Date.fromISODateString(todo.windowEnd) ?? start
        return .pinned(windowStart: start, windowEnd: end, precision: todo.precision)
    }

    /// Add days to a YYYY-MM-DD date string, returning a new YYYY-MM-DD string.
    static func addDays(_ days: Int, to dateString: String) -> String {
        guard let date = Date.fromISODateString(dateString),
              let newDate = Calendar.current.date(byAdding: .day, value: days, to: date)
        else { return dateString }
        return newDate.isoDateString
    }
}
