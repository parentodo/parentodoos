import Foundation

// MARK: - ScheduleShiftService

/// Pure-function engine for shifting todo schedules.
/// No side effects, no dependencies — Foundation only.
/// Mirrors ScheduleResolver pattern: enum + static methods.
enum ScheduleShiftService {

    // MARK: - Shift With Chain

    /// 연동 이동: 대상 todo + 같은 가이드의 후속 open todo 일괄 이동.
    /// - Parameters:
    ///   - target: 이동할 기준 todo
    ///   - allTodos: 전체 todo 배열
    ///   - deltaDays: 이동할 일수 (양수=미래, 음수=과거)
    /// - Returns: 변경된 todo 배열 (대상 + 후속 open todo들)
    /// - Note: guideId로 같은 세트 필터링 (마스터 문서의 setId = 코드의 guideId).
    ///   status == .open인 todo만 이동 대상.
    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        deltaDays: Int
    ) -> [Todo] {
        guard let guideId = target.guideId else { return [] }

        let subsequent = allTodos.filter {
            $0.guideId == guideId
                && $0.sortOrder >= target.sortOrder
                && $0.status == .open
        }

        return subsequent.map { todo in
            var shifted = todo
            shifted.windowStart = addDays(deltaDays, to: todo.windowStart)
            shifted.windowEnd = addDays(deltaDays, to: todo.windowEnd)
            if let dueAt = todo.dueAt {
                shifted.dueAt = Calendar.current.date(byAdding: .day, value: deltaDays, to: dueAt)
            }
            shifted.userDeltaDays += deltaDays
            return shifted
        }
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
    ///   세트 내 모든 todo (open+done+deleted) sortOrder 재정렬 by windowStart.
    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        newStartDate: String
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

        // Re-sort entire set by windowStart to reassign sortOrder
        var setMembers = allTodos.filter { $0.guideId == guideId }

        // Replace target in set with shifted version
        if let idx = setMembers.firstIndex(where: { $0.id == target.id }) {
            setMembers[idx] = shifted
        }

        let sorted = setMembers.sorted { a, b in
            a.windowStart < b.windowStart
        }

        var results: [Todo] = []
        for (i, member) in sorted.enumerated() {
            let newOrder = i + 1
            if member.id == shifted.id {
                var updated = shifted
                updated.sortOrder = newOrder
                results.append(updated)
            } else if member.sortOrder != newOrder {
                var updated = member
                updated.sortOrder = newOrder
                results.append(updated)
            }
        }

        return results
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
        return shifted
    }

    // MARK: - Helpers

    /// Calculate days between two YYYY-MM-DD date strings.
    static func daysBetween(_ from: String, _ to: String) -> Int {
        guard let fromDate = Date.fromISODateString(from),
              let toDate = Date.fromISODateString(to) else { return 0 }
        let cal = Calendar.current
        return cal.dateComponents([.day], from: fromDate, to: toDate).day ?? 0
    }

    /// Add days to a YYYY-MM-DD date string, returning a new YYYY-MM-DD string.
    static func addDays(_ days: Int, to dateString: String) -> String {
        guard let date = Date.fromISODateString(dateString),
              let newDate = Calendar.current.date(byAdding: .day, value: days, to: date)
        else { return dateString }
        return newDate.isoDateString
    }
}
