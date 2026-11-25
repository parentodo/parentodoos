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

        var displayName: String {
            switch self {
            case .male:
                return AppStrings.onboarding("onboarding.child_profile.gender.boy", defaultValue: "Boy")
            case .unknown:
                return AppStrings.onboarding("onboarding.child_profile.gender.unknown", defaultValue: "Not specified")
            case .female:
                return AppStrings.onboarding("onboarding.child_profile.gender.girl", defaultValue: "Girl")
            }
        }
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

    var displayName: String {
        switch self {
        case .reschedule: AppStrings.home("time.category.rescheduled", defaultValue: rawValue)
        case .today: AppStrings.home("time.category.today", defaultValue: rawValue)
        case .tomorrow: AppStrings.home("time.category.tomorrow", defaultValue: rawValue)
        case .thisWeek: AppStrings.home("time.category.this_week", defaultValue: rawValue)
        case .nextWeek: AppStrings.home("time.category.next_week", defaultValue: rawValue)
        case .thisMonth: AppStrings.home("time.category.this_month", defaultValue: rawValue)
        case .nextMonth: AppStrings.home("time.category.next_month", defaultValue: rawValue)
        case .thisYear: AppStrings.home("time.category.this_year", defaultValue: rawValue)
        case .future: AppStrings.home("time.category.future", defaultValue: rawValue)
        }
    }

    private static let dateLabelFormatter = dateLabelFormatter(deviceCalendar: .current)

    static func dateLabelFormatter(deviceCalendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        let calendar = Calendar.gregorian(matching: deviceCalendar)
        f.locale = calendar.locale ?? .current
        f.calendar = calendar
        f.setLocalizedDateFormatFromTemplate("MdEEE")
        return f
    }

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

    /// Compute TimeCategory from a schedule window relative to today.
    /// Ongoing windows that already started but still contain today belong in
    /// `.today`, not `.reschedule`.
    /// `calendar` carries the device's current time zone: a civil date parsed in an
    /// earlier zone buckets into yesterday's section after a flight.
    static func from(
        windowStart: String,
        windowEnd: String? = nil,
        today: Date = Date(),
        calendar cal: Calendar = .current
    ) -> Self {
        guard let startDate = cal.civilNoon(from: windowStart) else { return .future }
        let todayDay = cal.startOfDay(for: today)
        let startDay = cal.startOfDay(for: startDate)
        let endDay = windowEnd.flatMap { cal.civilNoon(from: $0) }
            .map { cal.startOfDay(for: $0) } ?? startDay

        if startDay <= todayDay && todayDay <= endDay {
            return .today
        }

        let dayDiff = cal.dateComponents([.day], from: todayDay, to: startDay).day ?? 0

        switch dayDiff {
        case ..<0:  return .reschedule
        case 0:     return .today
        case 1:     return .tomorrow
        default:    return categorize(startDay, relativeTo: today, cal: cal)
        }
    }

    private static func categorize(_ startDate: Date, relativeTo today: Date, cal: Calendar) -> Self {
        let todayDay = cal.startOfDay(for: today)
        let checks: [(Calendar.Component, Date?)] = [
            (.weekOfYear, nil), (.weekOfYear, cal.date(byAdding: .weekOfYear, value: 1, to: todayDay)),
            (.month, nil), (.month, cal.addingCivilMonths(1, to: todayDay)),
            (.year, nil)
        ]
        let results: [Self] = [.thisWeek, .nextWeek, .thisMonth, .nextMonth, .thisYear]

        for (i, check) in checks.enumerated() {
            let ref = check.1 ?? today
            if cal.isDate(startDate, equalTo: ref, toGranularity: check.0) { return results[i] }
        }
        return .future
    }
}

private extension Calendar {
    /// Parse "YYYY-MM-DD" at noon in this calendar's time zone, always Gregorian so a
    /// Buddhist or Islamic device calendar cannot shift the year.
    func civilNoon(from value: String) -> Date? {
        let parts = value.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var gregorian = Calendar(identifier: .gregorian)
        gregorian.timeZone = timeZone
        return gregorian.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12))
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
    let id: StatSubject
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
