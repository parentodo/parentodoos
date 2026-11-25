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
            calendar: CivilDatePolicy.calendar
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

    func applying(toWindowEnd end: Date, shiftedStart: Date) -> Date? {
        components.applyingAsSingleTodoOffset(
            toWindowEnd: end,
            shiftedStart: shiftedStart,
            calendar: CivilDatePolicy.calendar
        )
    }

    func applying(toWindowEnd end: String, shiftedStart: String) throws -> String {
        let endDate = try ScheduleShiftService.dateOnlyPayload(from: end, field: "windowEnd")
        let startDate = try ScheduleShiftService.dateOnlyPayload(from: shiftedStart, field: "windowStart")
        guard let shifted = applying(toWindowEnd: endDate, shiftedStart: startDate) else {
            throw ScheduleShiftService.ShiftValidationError.invalidDatePayload(field: "windowEnd", value: end)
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
        case missingSubscriptionScope(todoId: String)
        case targetNotPending(todoId: String)

        var errorDescription: String? {
            switch self {
            case .unsupportedDateComponents(let fields):
                return "Schedule shifts only support year, month, week, and day components. "
                    + "Unsupported fields: \(fields.joined(separator: ", "))."
            case .invalidDatePayload(let field, let value):
                return "Schedule shifts require date-only Gregorian YYYY-MM-DD values. "
                    + "\(field) was '\(value)'."
            case .invalidWindowOrder:
                return ErrorText.startAfterEnd
            case .missingSubscriptionScope:
                return ErrorText.shiftMissingSubscriptionScope
            case .targetNotPending:
                return ErrorText.shiftTargetNotPending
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
    ///   active todo만 이동 대상. 서버 `commitChainShift`와 같이 pending이 아닌 대상은
    ///   거부하고, Custom Todo 대상은 그 하나만 pinned로 옮긴다.
    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        anchorDates: [String: Date] = [:],
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        let validatedOffset = try ScheduleValidatedShiftOffset(offset)
        try requirePending(target)
        guard let guideId = target.guideId else {
            try validateWindowOrder(target)
            return [try customMove(target, to: validatedOffset.applying(to: target.windowStart, field: "windowStart"))]
        }
        guard let scopeSubscriptionId = target.subscriptionId else {
            throw ShiftValidationError.missingSubscriptionScope(todoId: target.id)
        }

        // Past items in the same guide MUST shift too — rescheduling is a whole-chain
        // operation. Excluding past items causes the target itself to be skipped when
        // the user is shifting a past item, which breaks the expected UX.
        let subsequent = allTodos.filter {
            $0.guideId == guideId
                && $0.status.isActive
                && isAtOrAfterTarget($0, target: target)
                && $0.subscriptionId == scopeSubscriptionId
                && $0.subjectMemberId == target.subjectMemberId
        }

        var mutations: [String: Todo] = [:]
        for todo in subsequent {
            try validateWindowOrder(todo)
            var shifted = todo
            let resolvedIntent = try shiftChainIntent(for: todo, offset: validatedOffset)
            shifted.shiftIntent = resolvedIntent
            try applyShiftWindow(
                &shifted, storedIntent: todo.shiftIntent,
                intent: resolvedIntent,
                offset: validatedOffset.components,
                anchorDates: anchorDates
            )
            try validateWindowOrder(shifted)
            mutations[todo.id] = shifted
        }

        let changed = Array(mutations.values)

        // sortOrder is a subscription sequence axis, independent from window.
        // Chain shift only changes the shifted windows and shiftIntent.
        return changed.sorted(by: windowStartThenSortOrder)
    }

    static func shiftWithChain(
        target: Todo,
        allTodos: [Todo],
        deltaDays: Int,
        anchorDates: [String: Date] = [:],
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        try shiftWithChain(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: deltaDays),
            anchorDates: anchorDates,
            today: today
        )
    }

    /// Chain scope is target plus items at or after the target in guide order.
    /// Same-window siblings are ordered by sortOrder/id, so a chain shift from the
    /// first same-window item moves the whole same-window run while a later
    /// same-window target leaves earlier siblings unchanged.
    private static func isAtOrAfterTarget(_ candidate: Todo, target: Todo) -> Bool {
        candidate.id == target.id || !windowStartThenSortOrder(candidate, target)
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
    ///   서버와 같이 pending이 아닌 대상은 거부한다(SR-045).
    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        intent: SoloIntent = .relative,
        anchorDates: [String: Date] = [:],
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        let validatedOffset = try ScheduleValidatedShiftOffset(offset)
        try requirePending(target)
        guard target.guideId != nil else { return [] }

        guard !validatedOffset.isZero else { return [] }
        try validateWindowOrder(target)

        var shifted = target
        switch intent {
        case .pinned:
            shifted = try pinnedMove(target, by: validatedOffset)
        case .relative:
            let resolvedIntent = try shiftSoloIntent(
                for: target,
                offset: validatedOffset.components,
                anchorDates: anchorDates
            )
            shifted.shiftIntent = resolvedIntent
            try applyShiftWindow(
                &shifted, storedIntent: target.shiftIntent,
                intent: resolvedIntent,
                offset: validatedOffset.components,
                anchorDates: anchorDates
            )
        }
        try validateWindowOrder(shifted)

        // sortOrder is intentionally preserved; mixed views sort by window separately.
        return [shifted]
    }

    static func shiftSolo(
        target: Todo,
        allTodos: [Todo],
        newStartDate: String,
        intent: SoloIntent = .relative,
        anchorDates: [String: Date] = [:],
        today: String = Date().isoDateString
    ) throws -> [Todo] {
        let deltaDays = try daysBetween(target.windowStart, newStartDate)
        return try shiftSolo(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: deltaDays),
            intent: intent,
            anchorDates: anchorDates,
            today: today
        )
    }

    // MARK: - Shift Custom Todo

    /// 커스텀 todo (guideId 없음) 직접 날짜 변경. 끝은 customWindowEnd(SR-075)가 정한다.
    /// - Parameters:
    ///   - target: 변경할 커스텀 todo (pending이어야 한다, SR-045)
    ///   - newStartDate: 새 windowStart (YYYY-MM-DD)
    /// - Returns: 변경된 todo
    static func shiftCustomTodo(
        target: Todo,
        newStartDate: String
    ) throws -> Todo {
        _ = try dateOnlyPayload(from: target.windowStart, field: "windowStart")
        _ = try dateOnlyPayload(from: target.windowEnd, field: "windowEnd")
        _ = try dateOnlyPayload(from: newStartDate, field: "newStartDate")
        try requirePending(target)
        guard try daysBetween(target.windowStart, newStartDate) != 0 else { return target }
        return try customMove(target, to: newStartDate)
    }

    // MARK: - Post-Condition Invariant

    // MARK: - Helpers

    /// Sort comparator: windowStart ascending, then sortOrder ascending, then id ascending.
    /// `sortOrder` defaults to `Int.max` when absent, so missing values sort last.
    /// `id` keeps the order total and deterministic; `createdAt` does not decide chain scope.
    static func windowStartThenSortOrder(_ a: Todo, _ b: Todo) -> Bool {
        if a.windowStart != b.windowStart {
            return a.windowStart < b.windowStart
        }
        if a.sortOrder != b.sortOrder {
            return a.sortOrder < b.sortOrder
        }
        return a.id < b.id
    }

    /// Calculate days between two YYYY-MM-DD date strings.
    static func daysBetween(_ from: String, _ to: String) throws -> Int {
        let fromDate = try dateOnlyPayload(from: from, field: "from")
        let toDate = try dateOnlyPayload(from: to, field: "to")
        guard let days = CivilDatePolicy.calendar.dateComponents([.day], from: fromDate, to: toDate).day else {
            throw ShiftValidationError.invalidDatePayload(field: "to", value: to)
        }
        return days
    }

    private static func shiftChainIntent(for todo: Todo, offset: ScheduleValidatedShiftOffset) throws -> ShiftIntent {
        switch todo.shiftIntent ?? .unchanged {
        case .unchanged:
            return .relativeOffset(offset.components)
        case .relativeOffset(let existing):
            return .relativeOffset(existing.addingTodoSchedulingFields(offset.components))
        case .pinned(let start, let end, let precision):
            guard let startDate = CivilDatePolicy.parse(start),
                  let endDate = CivilDatePolicy.parse(end),
                  let shiftedStart = offset.applying(to: startDate),
                  let shiftedEnd = offset.applying(toWindowEnd: endDate, shiftedStart: shiftedStart) else {
                throw ShiftValidationError.invalidDatePayload(field: "shiftIntent.pinned", value: "\(start)-\(end)")
            }
            return .pinned(
                start: CivilDatePolicy.format(shiftedStart),
                end: CivilDatePolicy.format(shiftedEnd),
                precision: precision
            )
        }
    }

}

extension ScheduleShiftService {
    private static func pinnedMove(_ target: Todo, by offset: ScheduleValidatedShiftOffset) throws -> Todo {
        var shifted = target
        shifted.windowStart = try offset.applying(to: target.windowStart, field: "windowStart")
        shifted.windowEnd = try offset.applying(toWindowEnd: target.windowEnd, shiftedStart: shifted.windowStart)
        shifted.shiftIntent = try pinnedIntent(for: shifted)
        return shifted
    }

    private static func customMove(_ target: Todo, to newStart: String) throws -> Todo {
        var shifted = target
        shifted.windowStart = newStart
        shifted.windowEnd = try customWindowEnd(start: target.windowStart, end: target.windowEnd, newStart: newStart)
        shifted.shiftIntent = try pinnedIntent(for: shifted)
        return shifted
    }

    /// SR-045: a move starts only from a pending Todo, as the server's commitChainShift requires.
    static func requirePending(_ target: Todo) throws {
        guard target.status == .pending else {
            throw ShiftValidationError.targetNotPending(todoId: target.id)
        }
    }

    private static func pinnedIntent(for todo: Todo) throws -> ShiftIntent {
        guard CivilDatePolicy.isCanonical(todo.windowStart),
              CivilDatePolicy.isCanonical(todo.windowEnd) else {
            throw ShiftValidationError.invalidDatePayload(
                field: "window",
                value: "\(todo.windowStart)-\(todo.windowEnd)"
            )
        }
        try validateWindowOrder(todo)
        return .pinned(start: todo.windowStart, end: todo.windowEnd, precision: todo.precision)
    }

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
    static func addDays(_ days: Int, to dateString: String) throws -> String {
        try addOffset(DateComponents(day: days), to: dateString)
    }

    static func addOffset(_ offset: DateComponents, to dateString: String, field: String = "date") throws -> String {
        let validatedOffset = try ScheduleValidatedShiftOffset(offset)
        return try validatedOffset.applying(to: dateString, field: field)
    }

    static func addOffset(_ offset: DateComponents, toWindowEnd end: String, shiftedStart: String) throws -> String {
        try ScheduleValidatedShiftOffset(offset).applying(toWindowEnd: end, shiftedStart: shiftedStart)
    }
}

extension DateComponents {
    var normalizedTodoSchedulingOffset: DateComponents {
        DateComponents().addingTodoSchedulingFields(self)
    }
}
