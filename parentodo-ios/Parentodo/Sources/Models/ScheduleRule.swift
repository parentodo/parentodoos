import Foundation

// MARK: - Precision

/// Derived from windowDuration — controls UI surfacing behavior.
/// day = exact date, week/period/month/year = fuzzy window.
enum Precision: String, Codable, Sendable {
    case day
    case week
    case period
    case month
    case year
}

// MARK: - AnchorType

/// Determines which date field on a family member is used as the resolve anchor.
enum AnchorType: String, Codable, Sendable {
    case birthDate = "birth_date"
    case dueDate = "due_date"
    case schoolEntryDate = "school_entry_date"
}

// MARK: - ScheduleRule

/// Immutable template rule that describes *when* a todo should appear
/// relative to an anchor date. Stored on each todo; never mutated after creation.
///
/// - `calendar`: Which calendar system to use (.gregorian, .chinese, etc.)
/// - `offset`: DateComponents offset from anchor (e.g., week: -9 = 9 weeks before)
/// - `target`: Optional alignment to a calendar position (e.g., month:11, day:15)
/// - `windowDuration`: Fuzzy range duration. nil = exact day.
struct ScheduleRule: Codable, Equatable, Sendable {
    let calendar: Calendar.Identifier
    let offset: DateComponents
    let target: DateComponents?
    let windowDuration: DateComponents?

    init(
        calendar: Calendar.Identifier = .gregorian,
        offset: DateComponents,
        target: DateComponents? = nil,
        windowDuration: DateComponents? = nil
    ) {
        self.calendar = calendar
        self.offset = offset
        self.target = target
        self.windowDuration = windowDuration
    }

    // Custom Codable: encode/decode calendar as plain string ("gregorian")
    // instead of Foundation's default {"gregorian":{}} format.
    // This makes JSON files human-editable by non-developers.

    private enum CodingKeys: String, CodingKey {
        case calendar, offset, target, windowDuration
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let calString = try container.decode(String.self, forKey: .calendar)
        self.calendar = Self.calendarIdentifier(from: calString)
        self.offset = try container.decode(DateComponents.self, forKey: .offset)
        self.target = try container.decodeIfPresent(DateComponents.self, forKey: .target)
        self.windowDuration = try container.decodeIfPresent(DateComponents.self, forKey: .windowDuration)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(Self.calendarString(from: calendar), forKey: .calendar)
        try container.encode(offset, forKey: .offset)
        try container.encodeIfPresent(target, forKey: .target)
        try container.encodeIfPresent(windowDuration, forKey: .windowDuration)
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
