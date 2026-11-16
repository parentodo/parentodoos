import Foundation

// MARK: - Scheduling and anchor policy

enum AnchorKind: String, Codable, CaseIterable, Sendable {
    case birthDate = "birth_date"
    case dueDate = "due_date"
    case schoolEntryDate = "school_entry_date"
    case weddingDate = "wedding_date"
}

struct AnchorRef: Codable, Equatable, Sendable {
    let ownerMemberId: String
    let kind: AnchorKind
}

/// Strict, timezone-independent Gregorian civil-date policy.
enum CivilDatePolicy {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        guard let timeZone = TimeZone(secondsFromGMT: 0) else {
            return calendar
        }
        calendar.timeZone = timeZone
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    static func parse(_ value: String) -> Date? {
        let scalars = Array(value.unicodeScalars)
        guard scalars.count == 10, scalars[4] == "-", scalars[7] == "-",
              scalars.enumerated().allSatisfy({ index, scalar in
                  index == 4 || index == 7 || (scalar.value >= 48 && scalar.value <= 57)
              }) else { return nil }
        guard let year = Int(value.prefix(4)), let month = Int(value.dropFirst(5).prefix(2)),
              let day = Int(value.dropFirst(8)) else { return nil }
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        guard let date = calendar.date(from: components) else { return nil }
        let actual = calendar.dateComponents([.year, .month, .day], from: date)
        return actual.year == year && actual.month == month && actual.day == day ? date : nil
    }

    static func format(_ date: Date) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d-%02d-%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func isCanonical(_ value: String) -> Bool {
        guard let date = Self.parse(value) else { return false }
        return Self.format(date) == value
    }
}

enum ShiftIntent: Codable, Equatable, Sendable {
    case unchanged
    case relativeOffset(DateComponents)
    case pinned(start: String, end: String, precision: Precision)

    private enum CodingKeys: String, CodingKey {
        case kind
        case offset
        case start
        case end
        case precision
    }
    private enum Kind: String, Codable {
        case empty = "none"
        case relativeOffset
        case pinned
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        switch try container.decode(Kind.self, forKey: .kind) {
        case .empty: self = .unchanged
        case .relativeOffset:
            self = .relativeOffset(try container.decode(DateComponents.self, forKey: .offset))
        case .pinned:
            let start = try container.decode(String.self, forKey: .start)
            let end = try container.decode(String.self, forKey: .end)
            guard
                  CivilDatePolicy.isCanonical(start),
                  CivilDatePolicy.isCanonical(end),
                  start <= end else {
                throw DecodingError.dataCorruptedError(
                    forKey: .start,
                    in: container,
                    debugDescription: "Pinned civil windows are missing, invalid, or disagree"
                )
            }
            self = .pinned(
                start: start,
                end: end,
                precision: try container.decode(Precision.self, forKey: .precision)
            )
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .unchanged:
            try container.encode(Kind.empty, forKey: .kind)
        case .relativeOffset(let offset):
            try container.encode(Kind.relativeOffset, forKey: .kind)
            try container.encode(offset, forKey: .offset)
        case .pinned(let start, let end, let precision):
            guard CivilDatePolicy.isCanonical(start),
                  CivilDatePolicy.isCanonical(end),
                  start <= end else {
                throw EncodingError.invalidValue(
                    self,
                    EncodingError.Context(
                        codingPath: container.codingPath,
                        debugDescription: "Invalid pinned civil window"
                    )
                )
            }
            try container.encode(Kind.pinned, forKey: .kind)
            try container.encode(start, forKey: .start)
            try container.encode(end, forKey: .end)
            try container.encode(precision, forKey: .precision)
        }
    }
}

extension DateComponents {
    static var todoSchedulingComponentNames: [String] { ["year", "month", "weekOfYear", "day"] }

    private static var unsupportedTodoSchedulingComponents: [(String, KeyPath<DateComponents, Int?>)] {
        [("era", \.era), ("hour", \.hour), ("minute", \.minute), ("second", \.second),
         ("nanosecond", \.nanosecond), ("weekday", \.weekday), ("weekdayOrdinal", \.weekdayOrdinal),
         ("quarter", \.quarter), ("weekOfMonth", \.weekOfMonth), ("yearForWeekOfYear", \.yearForWeekOfYear)]
    }

    var unsupportedTodoSchedulingFields: [String] {
        var fields: [String] = []
        if let calendar, calendar.identifier != .gregorian {
            fields.append("calendar")
        }
        if timeZone != nil {
            fields.append("timeZone")
        }
        fields.append(
            contentsOf: Self.unsupportedTodoSchedulingComponents.compactMap { name, keyPath in
                self[keyPath: keyPath] == nil ? nil : name
            }
        )
        return fields
    }

    var usesOnlyTodoSchedulingFields: Bool { unsupportedTodoSchedulingFields.isEmpty }

    func addingTodoSchedulingFields(_ other: DateComponents) -> DateComponents {
        var result = DateComponents()
        result.year = combined(year, other.year)
        result.month = combined(month, other.month)
        result.weekOfYear = combined(weekOfYear, other.weekOfYear)
        result.day = combined(day, other.day)
        return result
    }

    func applyingAsSingleTodoOffset(
        to date: Date,
        calendar: Calendar = CivilDatePolicy.calendar
    ) -> Date? {
        guard usesOnlyTodoSchedulingFields else { return nil }
        return calendar.date(byAdding: self, to: date)
    }

    func applyingAsSingleTodoOffset(
        toWindowEnd end: Date,
        shiftedStart: Date,
        calendar: Calendar = CivilDatePolicy.calendar
    ) -> Date? {
        guard let dayAfter = calendar.date(byAdding: .day, value: 1, to: end),
              let shifted = applyingAsSingleTodoOffset(to: dayAfter, calendar: calendar),
              let last = calendar.date(byAdding: .day, value: -1, to: shifted) else { return nil }
        return max(last, shiftedStart)
    }

    private func combined(_ lhs: Int?, _ rhs: Int?) -> Int? {
        let value = (lhs ?? 0) + (rhs ?? 0)
        return value == 0 ? nil : value
    }
}

extension ShiftIntent {
    var isPinned: Bool { if case .pinned = self { return true }; return false }
}

extension ScheduleShiftService {
    static func missingAnchorTodoIds(in todos: [Todo], anchorDates: [String: Date]) -> [String] {
        todos
            .filter { $0.scheduleRule != nil && $0.anchorRef != nil && anchorDates[$0.id] == nil }
            .map(\.id)
    }

    static func shiftSoloIntent(
        for todo: Todo,
        offset: DateComponents,
        anchorDates: [String: Date]
    ) throws -> ShiftIntent {
        if case .relativeOffset(let existing) = todo.shiftIntent ?? .unchanged {
            return .relativeOffset(existing.addingTodoSchedulingFields(offset))
        }
        if case .pinned = todo.shiftIntent ?? .unchanged,
           let bridged = try relativeIntentFromAnchor(todo: todo, offset: offset, anchorDates: anchorDates) {
            return bridged
        }
        return .relativeOffset(offset)
    }

    static func applyShiftWindow(
        _ todo: inout Todo,
        storedIntent: ShiftIntent?,
        intent: ShiftIntent,
        offset: DateComponents,
        anchorDates: [String: Date]
    ) throws {
        if case .relativeOffset(let components) = intent,
           replaysStoredWindow(todo, storedIntent: storedIntent, anchorDates: anchorDates),
           let window = shiftWindowFromAnchor(todo: todo, offset: components, anchorDates: anchorDates) {
            todo.windowStart = window.windowStart
            todo.windowEnd = window.windowEnd
            return
        }
        let shiftedStart = try addOffset(offset, to: todo.windowStart, field: "windowStart")
        todo.windowEnd = try addOffset(offset, toWindowEnd: todo.windowEnd, shiftedStart: shiftedStart)
        todo.windowStart = shiftedStart
    }

    /// Mirrors functions/src/lifecycle-shift.js replaysStoredWindow: only a window the anchor replay produced is
    /// replayed again. One stored under the base-month target alignment or from a pre-civil anchor moves from where
    /// it is. A pinned bridge measures its offset from the replay baseline, so it always replays.
    private static func replaysStoredWindow(
        _ todo: Todo,
        storedIntent: ShiftIntent?,
        anchorDates: [String: Date]
    ) -> Bool {
        let stored: DateComponents
        switch storedIntent ?? .unchanged {
        case .pinned: return true
        case .unchanged: stored = DateComponents()
        case .relativeOffset(let components): stored = components
        }
        return shiftWindowFromAnchor(todo: todo, offset: stored, anchorDates: anchorDates)?.windowStart
            == todo.windowStart
    }

    private static func relativeIntentFromAnchor(
        todo: Todo,
        offset: DateComponents,
        anchorDates: [String: Date]
    ) throws -> ShiftIntent? {
        guard let anchor = anchorDates[todo.id], let rule = todo.scheduleRule else { return nil }
        let baseline = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
        guard let currentStart = CivilDatePolicy.parse(todo.windowStart),
              let targetStart = offset.applyingAsSingleTodoOffset(
                to: currentStart,
                calendar: CivilDatePolicy.calendar
              ) else {
            throw ShiftValidationError.invalidDatePayload(field: "windowStart", value: todo.windowStart)
        }
        let days = try daysBetween(baseline.windowStart, CivilDatePolicy.format(targetStart))
        return .relativeOffset(DateComponents(day: days))
    }

    private static func shiftWindowFromAnchor(
        todo: Todo,
        offset: DateComponents,
        anchorDates: [String: Date]
    ) -> ResolvedWindow? {
        guard let anchor = anchorDates[todo.id], let rule = todo.scheduleRule else { return nil }
        let calendar = CivilDatePolicy.calendar
        let baseline = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
        if let portion = rule.windowDuration?.monthPortion {
            guard let baselineStart = CivilDatePolicy.parse(baseline.windowStart),
                  let shiftedMonth = calendar.date(
                    byAdding: DateComponents(year: offset.year, month: offset.month),
                    to: baselineStart
                  ) else { return nil }
            let (portionStart, portionEnd) = ScheduleResolver.resolveMonthPortion(
                portion: portion,
                baseDate: shiftedMonth,
                calendar: calendar
            )
            let dayShift = DateComponents(day: (offset.day ?? 0) + (offset.weekOfYear ?? 0) * 7)
            guard let start = calendar.date(byAdding: dayShift, to: portionStart),
                  let end = calendar.date(byAdding: dayShift, to: portionEnd) else { return nil }
            return ResolvedWindow(
                windowStart: CivilDatePolicy.format(start),
                windowEnd: CivilDatePolicy.format(end),
                precision: .monthPortion,
                dueAt: nil
            )
        }
        guard let startBase = CivilDatePolicy.parse(baseline.windowStart),
              let endBase = CivilDatePolicy.parse(baseline.windowEnd),
              let start = offset.applyingAsSingleTodoOffset(to: startBase, calendar: calendar),
              let end = offset.applyingAsSingleTodoOffset(
                toWindowEnd: endBase,
                shiftedStart: start,
                calendar: calendar
              ) else {
            return nil
        }
        return ResolvedWindow(
            windowStart: CivilDatePolicy.format(start),
            windowEnd: CivilDatePolicy.format(end),
            precision: baseline.precision,
            dueAt: baseline.precision == .day ? start : nil
        )
    }
}
