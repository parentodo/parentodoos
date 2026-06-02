import Foundation

// MARK: - Precision

/// Derived from windowDuration — controls UI surfacing behavior.
/// day = exact date, week/period/month/year = fuzzy window.
enum Precision: String, Codable, Sendable {
    case day
    case week
    case period
    case month
    case monthPortion
    case year
}

// MARK: - MonthPortion

/// Sub-month granularity: early (1–10), mid (11–20), late (21–end).
enum MonthPortion: String, Codable, Equatable, Sendable {
    case early, mid, late
}

// MARK: - WindowDuration

/// Either a DateComponents-based duration or a month portion (early/mid/late).
/// JSON examples: `{ "day": 10 }`, `{ "month": 1 }`, `"early"`, `"mid"`, `"late"`
enum WindowDuration: Codable, Equatable, Sendable {
    case components(DateComponents)
    case portion(MonthPortion)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let str = try? container.decode(String.self),
           let portion = MonthPortion(rawValue: str) {
            self = .portion(portion)
        } else {
            let comps = try container.decode(DateComponents.self)
            self = .components(comps)
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .portion(let p):
            try container.encode(p.rawValue)
        case .components(let c):
            try container.encode(c)
        }
    }

    /// Convenience: extract DateComponents if this is a components case.
    var dateComponents: DateComponents? {
        if case .components(let c) = self { return c }
        return nil
    }

    /// Convenience: extract MonthPortion if this is a portion case.
    var monthPortion: MonthPortion? {
        if case .portion(let p) = self { return p }
        return nil
    }
}

// MARK: - AnchorType

/// Determines which date field on a family member is used as the resolve anchor.
enum AnchorType: String, Codable, Sendable {
    case birthDate = "birth_date"
    case dueDate = "due_date"
    case schoolEntryDate = "school_entry_date"
    case weddingDate = "wedding_date"
}

// MARK: - ScheduleRule

/// Immutable guide rule that describes *when* a todo should appear
/// relative to an anchor date. Stored on each todo; never mutated after creation.
///
/// - `calendar`: Which calendar system to use (.gregorian, .chinese, etc.)
/// - `distance`: DateComponents distance from anchor (e.g., year:8, month:-1 = 7y11m after).
///   For school_entry_date anchors, month is relative distance from entry_month.
///   For birth_date/due_date anchors, month stays in target (absolute calendar position).
/// - `target`: Optional alignment within the distance month (e.g., day:15, weekOfMonth:2)
/// - `windowDuration`: Fuzzy range duration. nil = exact day.
/// - `minIntervalFromPrevious`: Minimum gap from the previous todo in the same guide chain.
struct ScheduleRule: Codable, Equatable, Sendable {
    let calendar: Calendar.Identifier
    let distance: DateComponents
    let target: DateComponents?
    let windowDuration: WindowDuration?
    let minIntervalFromPrevious: DateComponents?

    init(
        calendar: Calendar.Identifier = .gregorian,
        distance: DateComponents,
        target: DateComponents? = nil,
        windowDuration: WindowDuration? = nil,
        minIntervalFromPrevious: DateComponents? = nil
    ) {
        self.calendar = calendar
        self.distance = distance
        self.target = target
        self.windowDuration = windowDuration
        self.minIntervalFromPrevious = minIntervalFromPrevious
    }

    // Custom Codable: encode/decode calendar as plain string ("gregorian")
    // instead of Foundation's default {"gregorian":{}} format.
    // This makes JSON files human-editable by non-developers.

    private enum CodingKeys: String, CodingKey {
        case calendar, distance, target, windowDuration, minIntervalFromPrevious
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let calString = try container.decode(String.self, forKey: .calendar)
        self.calendar = Self.calendarIdentifier(from: calString)
        self.distance = try container.decode(DateComponents.self, forKey: .distance)
        self.target = try container.decodeIfPresent(DateComponents.self, forKey: .target)
        self.windowDuration = try container.decodeIfPresent(WindowDuration.self, forKey: .windowDuration)
        self.minIntervalFromPrevious = try container.decodeIfPresent(
            DateComponents.self,
            forKey: .minIntervalFromPrevious
        )
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.calendarString(from: calendar), forKey: .calendar)
        try container.encode(distance, forKey: .distance)
        try container.encodeIfPresent(target, forKey: .target)
        try container.encodeIfPresent(windowDuration, forKey: .windowDuration)
        try container.encodeIfPresent(minIntervalFromPrevious, forKey: .minIntervalFromPrevious)
    }

    private static let calendarMap: [(String, Calendar.Identifier)] = [
        ("gregorian", .gregorian), ("chinese", .chinese), ("islamic", .islamic),
        ("japanese", .japanese), ("hebrew", .hebrew), ("persian", .persian),
        ("buddhist", .buddhist), ("iso8601", .iso8601)
    ]

    private static func calendarIdentifier(from string: String) -> Calendar.Identifier {
        calendarMap.first { $0.0 == string }?.1 ?? .gregorian
    }

    private static func calendarString(from id: Calendar.Identifier) -> String {
        calendarMap.first { $0.1 == id }?.0 ?? "gregorian"
    }
}

// MARK: - ResolvedWindow

/// The computed result of applying a ScheduleRule to an anchor date.
/// Contains civil date strings (timezone-independent) and derived precision.
struct ResolvedWindow: Equatable, Sendable {
    let windowStart: String   // "YYYY-MM-DD"
    let windowEnd: String     // "YYYY-MM-DD"
    let precision: Precision
    let dueAt: Date?          // non-nil only when precision == .day
}
