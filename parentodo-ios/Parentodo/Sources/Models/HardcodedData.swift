import Foundation

// MARK: - Child Model

struct Child: Identifiable {
    let id = UUID()
    var name: String
    var birthday: String
    var gender: Gender
    var avatarStyle: AvatarStyle
    var isBorn: Bool = true

    enum Gender: String, CaseIterable {
        case male = "Boy"
        case unknown = "Unknown"
        case female = "Girl"
    }

    enum AvatarStyle: String, Equatable {
        case baby       // white hood
        case toddlerBoy // blue outfit, brown hair
        case toddlerGirl // yellow hat
    }
}

// MARK: - Todo Item

struct TodoItem: Identifiable {
    let id = UUID()
    var title: String
    var timeCategory: TimeCategory
    var label: String?
    var assignee: String?
    var isCompleted: Bool = false
    var repeatOption: String?
    var reminder: String?
    var dateString: String?   // e.g. "10/16 Wed"
    var timeString: String?   // e.g. "8:30"
    var hasCalendarSync: Bool = false
}

// MARK: - Time Category

enum TimeCategory: String, CaseIterable, Identifiable {
    case reschedule = "Rescheduled"
    case today = "Today"
    case tomorrow = "Tomorrow"
    case thisWeek = "This Week"
    case nextWeek = "Next Week"
    case thisMonth = "This Month"
    case nextMonth = "Next Month"
    case thisYear = "This Year"
    case future = "Future"

    var id: String { rawValue }

    var displayName: String { rawValue }

    private static let dateLabelFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d EEE"
        return f
    }()

    var dateLabel: String? {
        let cal = Calendar.current
        switch self {
        case .today:
            return Self.dateLabelFormatter.string(from: Date())
        case .tomorrow:
            guard let tomorrow = cal.date(byAdding: .day, value: 1, to: Date()) else { return nil }
            return Self.dateLabelFormatter.string(from: tomorrow)
        default: return nil
        }
    }

    /// Compute TimeCategory from a window_start date string relative to today.
    static func from(windowStart: String, today: Date = Date()) -> TimeCategory {
        guard let startDate = Date.fromISODateString(windowStart) else { return .future }
        let cal = Calendar.current
        let startDay = cal.startOfDay(for: startDate)
        let todayDay = cal.startOfDay(for: today)

        let dayDiff = cal.dateComponents([.day], from: todayDay, to: startDay).day ?? 0

        if dayDiff < 0 { return .reschedule }
        if dayDiff == 0 { return .today }
        if dayDiff == 1 { return .tomorrow }

        // This week: within the current week
        if cal.isDate(startDate, equalTo: today, toGranularity: .weekOfYear) {
            return .thisWeek
        }

        // Next week
        if let nextWeekStart = cal.date(byAdding: .weekOfYear, value: 1, to: todayDay),
           cal.isDate(startDate, equalTo: nextWeekStart, toGranularity: .weekOfYear) {
            return .nextWeek
        }

        // This month
        if cal.isDate(startDate, equalTo: today, toGranularity: .month) {
            return .thisMonth
        }

        // Next month
        if let nextMonthStart = cal.date(byAdding: .month, value: 1, to: todayDay),
           cal.isDate(startDate, equalTo: nextMonthStart, toGranularity: .month) {
            return .nextMonth
        }

        // This year
        if cal.isDate(startDate, equalTo: today, toGranularity: .year) {
            return .thisYear
        }

        return .future
    }
}

// MARK: - Guide (Plan Container)

struct SampleGuide: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var description: String
    var items: [SampleGuideItem]
    var icon: String
    var imageAssetName: String?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct SampleGuideItem: Identifiable {
    let id = UUID()
    var title: String
    var period: String
}

// MARK: - Family Member

struct FamilyMember: Identifiable {
    let id = UUID()
    var name: String
    var role: FamilyRole
    var avatarStyle: FamilyAvatarStyle

    enum FamilyRole: String {
        case mama = "Mom"
        case papa = "Dad"
        case child = "Child"
    }

    enum FamilyAvatarStyle: Equatable {
        case mama
        case papa
        case baby
        case toddlerBoy
        case toddlerGirl
    }
}

// MARK: - Statistics Models

struct MemberStat {
    let name: String
    let completed: Int
    let total: Int
}

// MARK: - Child.Gender Avatar Mapping

extension Child.Gender {
    var familyAvatarStyle: FamilyMember.FamilyAvatarStyle {
        switch self {
        case .male: return .toddlerBoy
        case .female: return .toddlerGirl
        case .unknown: return .baby
        }
    }

    var childAvatarStyle: Child.AvatarStyle {
        switch self {
        case .male: return .toddlerBoy
        case .female: return .toddlerGirl
        case .unknown: return .baby
        }
    }
}
