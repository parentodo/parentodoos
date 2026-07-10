import Foundation

// MARK: - ScheduleShiftService

private struct ScheduleValidatedShiftOffset {
    let components: DateComponents

    init(_ rawComponents: DateComponents) throws {
        try ScheduleShiftService.validateShiftOffset(rawComponents)
        components = rawComponents.normalizedTodoSchedulingOffset
    }

    var isZero: Bool {
        components == DateComponents()
    }

    func applying(to date: Date) -> Date? {
        components.applyingAsSingleTodoOffset(
            to: date,
            calendar: ScheduleResolver.gregorianCalendar
        )
    }

    func applying(to dateString: String, field: String) throws -> String {
        let date = try ScheduleShiftService.dateOnlyPayload(from: dateString, field: field)
        guard let shifted = applying(to: date) else {
            throw ScheduleShiftService.ShiftValidationError.invalidDatePayload(
                field: field,
                value: dateString
            )
        }
        return CivilDatePolicy.format(shifted)
    }
}

/// Pure-function engine for shifting todo schedules.
/// No side effects, no dependencies — Foundation only.
/// Mirrors ScheduleResolver pattern: enum + static methods.
enum ScheduleShiftService {

    enum SoloIntent {
        case relative
        case pinned
    }

    enum ShiftValidationError: LocalizedError, Equatable {
        case unsupportedDateComponents(fields: [String])
        case invalidDatePayload(field: String, value: String)
        case invalidWindowOrder(todoId: String, windowStart: String, windowEnd: String)

        var errorDescription: String? {
            switch self {
            case .unsupportedDateComponents(let fields):
                return "Schedule shifts only support year, month, week, and day components. "
                    + "Unsupported fields: \(fields.joined(separator: ", "))."
            case .invalidDatePayload(let field, let value):
                return "Schedule shifts require date-only Gregorian YYYY-MM-DD values. "
                    + "\(field) was '\(value)'."
            case .invalidWindowOrder:
                return "Todo schedule start must be on or before the end date."
            }
        }
    }

    // MARK: - Shift With Chain

    /// 연동 이동: 대상 todo + 같은 가이드의 후속 open todo 일괄 이동.
    /// - Parameters:
    ///   - target: 이동할 기준 todo
    ///   - allTodos: 전체 todo 배열
    ///   - offset: 이동할 DateComponents (양수=미래, 음수=과거)
    /// - Returns: 변경된 todo 배열 (대상 + 후속 open todo들)
    /// - Note: guideId로 같은 세트 필터링 (마스터 문서의 setId = 코드의 guideId).
    ///   active todo만 이동 대상.
    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        let validatedOffset = try ScheduleValidatedShiftOffset(offset)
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
            shifted.windowStart = try validatedOffset.applying(to: todo.windowStart, field: "windowStart")
            shifted.windowEnd = try validatedOffset.applying(to: todo.windowEnd, field: "windowEnd")
            shifted.shiftIntent = try shiftChainIntent(for: todo, offset: validatedOffset)
            try validateWindowOrder(shifted)
            mutations[todo.id] = shifted
        }

        let changed = Array(mutations.values)
        try ScheduleIntervalValidator.validate(changedTodos: changed, against: allTodos)

        // sortOrder is a subscription sequence axis, independent from window.
        // Chain shift only changes the shifted windows and shiftIntent.
        return changed.sorted(by: windowStartThenCreatedAt)
    }

    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        deltaDays: Int,
        today: String = Date().isoDateString
    ) -> [Todo] {
        (try? shiftWithChain(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: deltaDays),
            today: today
        )) ?? []
    }

    /// Chain scope is target plus items at or after the target in guide order.
    /// Same-day siblings are ordered by createdAt/id, so a chain shift from the
    /// first same-window item moves the whole same-window run while a later
    /// same-window target leaves earlier siblings unchanged.
    private static func isAtOrAfterTarget(_ candidate: Todo, target: Todo) -> Bool {
        candidate.id == target.id || !windowStartThenCreatedAt(candidate, target)
    }

    // MARK: - Shift Solo

    /// 단독 이동: 대상만 이동하고 subscription sequence(sortOrder)는 보존.
    /// - Parameters:
    ///   - target: 이동할 todo
    ///   - allTodos: 전체 todo 배열
    ///   - offset: 이동할 DateComponents (양수=미래, 음수=과거)
    /// - Returns: 변경된 todo 배열 (대상 todo만)
    /// - Note: windowStart/windowEnd both receive the same offset.
    ///   sortOrder는 구독 내 순서 축이므로 날짜 이동 시 재정렬하지 않음.
    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        intent: SoloIntent = .relative,
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        let validatedOffset = try ScheduleValidatedShiftOffset(offset)
        guard target.guideId != nil else { return [] }

        guard !validatedOffset.isZero else { return [] }

        // Move the target
        var shifted = target
        shifted.windowStart = try validatedOffset.applying(to: target.windowStart, field: "windowStart")
        shifted.windowEnd = try validatedOffset.applying(to: target.windowEnd, field: "windowEnd")
        shifted.shiftIntent = try shiftSoloIntent(
            for: shifted,
            offset: validatedOffset,
            intent: intent
        )
        try validateWindowOrder(shifted)

        try ScheduleIntervalValidator.validate(changedTodos: [shifted], against: allTodos)

        // sortOrder is intentionally preserved; mixed views sort by window separately.
        return [shifted]
    }

    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        newStartDate: String,
        intent: SoloIntent = .relative,
        today: String = Date().isoDateString
    ) -> [Todo] {
        let deltaDays = daysBetween(target.windowStart, newStartDate)
        return (try? shiftSolo(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: deltaDays),
            intent: intent,
            today: today
        )) ?? []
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
    ) throws -> Todo {
        _ = try dateOnlyPayload(from: target.windowStart, field: "windowStart")
        _ = try dateOnlyPayload(from: target.windowEnd, field: "windowEnd")
        _ = try dateOnlyPayload(from: newStartDate, field: "newStartDate")
        let deltaDays = daysBetween(target.windowStart, newStartDate)
        guard deltaDays != 0 else { return target }

        var shifted = target
        shifted.windowStart = newStartDate
        shifted.windowEnd = addDays(deltaDays, to: target.windowEnd)
        shifted.shiftIntent = try pinnedIntent(for: shifted)
        try validateWindowOrder(shifted)
        return shifted
    }

    // MARK: - Post-Condition Invariant

    /// Legacy diagnostic: sortOrder/windowStart matching is no longer an invariant.
    /// Kept as a no-op compatibility shim while old callers/tests are removed.
    static func verifySortOrderMatchesWindowStart(_ todos: [Todo]) -> Bool {
        true
    }

    // MARK: - Read-Time Invariant Diagnostics

    /// Legacy diagnostic payload retained for compatibility while callers/tests migrate.
    struct InvariantViolation: Sendable {
        let guideId: String
        let expectedIdOrder: [String]   // ids sorted by windowStart (then createdAt)
        let actualIdOrder: [String]     // ids sorted by sortOrder
    }

    /// No-op: sortOrder/windowStart matching is not a data-model invariant.
    static func diagnoseInvariantViolations(_ todos: [Todo]) -> [InvariantViolation] {
        []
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
        guard let fromDate = CivilDatePolicy.parse(from),
              let toDate = CivilDatePolicy.parse(to) else { return 0 }
        return CivilDatePolicy.calendar.dateComponents([.day], from: fromDate, to: toDate).day ?? 0
    }

    private static func shiftChainIntent(for todo: Todo, offset: ScheduleValidatedShiftOffset) throws -> ShiftIntent {
        switch todo.shiftIntent ?? .none {
        case .none:
            return .relativeOffset(offset.components)
        case .relativeOffset(let existing):
            return .relativeOffset(existing.addingTodoSchedulingFields(offset.components))
        case .pinned(let start, let end, let precision):
            guard let startDate = CivilDatePolicy.parse(start),
                  let endDate = CivilDatePolicy.parse(end),
                  let shiftedStart = offset.applying(to: startDate),
                  let shiftedEnd = offset.applying(to: endDate) else {
                throw ShiftValidationError.invalidDatePayload(
                    field: "shiftIntent.pinned",
                    value: "\(start)-\(end)"
                )
            }
            return .pinned(
                start: CivilDatePolicy.format(shiftedStart),
                end: CivilDatePolicy.format(shiftedEnd),
                precision: precision
            )
        }
    }

    private static func shiftSoloIntent(
        for todo: Todo,
        offset: ScheduleValidatedShiftOffset,
        intent: SoloIntent
    ) throws -> ShiftIntent {
        switch intent {
        case .relative:
            return .relativeOffset(offset.components)
        case .pinned:
            return try pinnedIntent(for: todo)
        }
    }

    private static func pinnedIntent(for todo: Todo) throws -> ShiftIntent {
        guard CivilDatePolicy.isCanonical(todo.windowStart),
              CivilDatePolicy.isCanonical(todo.windowEnd),
              todo.windowStart <= todo.windowEnd else {
            throw ShiftValidationError.invalidDatePayload(
                field: "window",
                value: "\(todo.windowStart)-\(todo.windowEnd)"
            )
        }
        return .pinned(start: todo.windowStart, end: todo.windowEnd, precision: todo.precision)
    }

}

extension ScheduleShiftService {
    static func validateShiftOffset(_ offset: DateComponents) throws {
        let unsupportedFields = offset.unsupportedTodoSchedulingFields
        if !unsupportedFields.isEmpty {
            throw ShiftValidationError.unsupportedDateComponents(fields: unsupportedFields)
        }
    }

    static func dateOnlyPayload(from value: String, field: String) throws -> Date {
        guard let date = CivilDatePolicy.parse(value) else {
            throw ShiftValidationError.invalidDatePayload(field: field, value: value)
        }
        return date
    }

    static func validateWindowOrder(_ todo: Todo) throws {
        let start = try dateOnlyPayload(from: todo.windowStart, field: "windowStart")
        let end = try dateOnlyPayload(from: todo.windowEnd, field: "windowEnd")
        guard start <= end else {
            throw ShiftValidationError.invalidWindowOrder(
                todoId: todo.id,
                windowStart: todo.windowStart,
                windowEnd: todo.windowEnd
            )
        }
    }

    /// Add days to a YYYY-MM-DD date string, returning a new YYYY-MM-DD string.
    static func addDays(_ days: Int, to dateString: String) -> String {
        addOffset(DateComponents(day: days), to: dateString)
    }

    static func addOffset(_ offset: DateComponents, to dateString: String) -> String {
        guard let validatedOffset = try? ScheduleValidatedShiftOffset(offset) else { return dateString }
        return (try? validatedOffset.applying(to: dateString, field: "date")) ?? dateString
    }
}

private extension DateComponents {
    var isZeroTodoSchedulingOffset: Bool {
        normalizedTodoSchedulingOffset == DateComponents()
    }

    var normalizedTodoSchedulingOffset: DateComponents {
        DateComponents().addingTodoSchedulingFields(self)
    }
}
