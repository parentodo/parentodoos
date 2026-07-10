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

    init(ownerMemberId: String, kind: AnchorKind) {
        self.ownerMemberId = ownerMemberId
        self.kind = kind
    }

    init(memberId: String, kind: AnchorKind) {
        self.init(ownerMemberId: memberId, kind: kind)
    }

    var memberId: String { ownerMemberId }

    private enum CodingKeys: String, CodingKey { case ownerMemberId, memberId, kind }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let owner = try container.decodeIfPresent(String.self, forKey: .ownerMemberId)
        let legacy = try container.decodeIfPresent(String.self, forKey: .memberId)
        guard let id = owner ?? legacy, !id.isEmpty, owner == nil || legacy == nil || owner == legacy else {
            throw DecodingError.dataCorruptedError(
                forKey: .ownerMemberId, in: container,
                debugDescription: "AnchorRef ownerMemberId/memberId are missing or disagree"
            )
        }
        self.ownerMemberId = id
        self.kind = try container.decode(AnchorKind.self, forKey: .kind)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(ownerMemberId, forKey: .ownerMemberId)
        try container.encode(kind, forKey: .kind)
    }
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
    case none
    case relativeOffset(DateComponents)
    case pinned(start: String, end: String, precision: Precision)

    private enum CodingKeys: String, CodingKey {
        case kind
        case offset
        case start
        case end
        case windowStart
        case windowEnd
        case legacyWindowStart = "window_start"
        case legacyWindowEnd = "window_end"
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
        case .empty: self = .none
        case .relativeOffset:
            self = .relativeOffset(try container.decode(DateComponents.self, forKey: .offset))
        case .pinned:
            let canonicalStart = try container.decodeIfPresent(String.self, forKey: .start)
            let legacyStart = try container.decodeIfPresent(String.self, forKey: .windowStart)
            let legacySnakeStart = try container.decodeIfPresent(String.self, forKey: .legacyWindowStart)
            let canonicalEnd = try container.decodeIfPresent(String.self, forKey: .end)
            let legacyEnd = try container.decodeIfPresent(String.self, forKey: .windowEnd)
            let legacySnakeEnd = try container.decodeIfPresent(String.self, forKey: .legacyWindowEnd)
            guard let start = canonicalStart ?? legacyStart ?? legacySnakeStart,
                  let end = canonicalEnd ?? legacyEnd ?? legacySnakeEnd,
                  legacyStart == nil || legacySnakeStart == nil || legacyStart == legacySnakeStart,
                  canonicalStart == nil
                    || (legacyStart ?? legacySnakeStart) == nil
                    || canonicalStart == (legacyStart ?? legacySnakeStart),
                  legacyEnd == nil || legacySnakeEnd == nil || legacyEnd == legacySnakeEnd,
                  canonicalEnd == nil
                    || (legacyEnd ?? legacySnakeEnd) == nil
                    || canonicalEnd == (legacyEnd ?? legacySnakeEnd),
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
        case .none:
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

    private func combined(_ lhs: Int?, _ rhs: Int?) -> Int? {
        let value = (lhs ?? 0) + (rhs ?? 0)
        return value == 0 ? nil : value
    }
}

extension ShiftIntent {
    var isPinned: Bool { if case .pinned = self { return true }; return false }
}
