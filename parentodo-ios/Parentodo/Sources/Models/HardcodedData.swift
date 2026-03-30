import Foundation

// MARK: - Child Model

struct Child: Identifiable {
    let id = UUID()
    var name: String
    var birthday: String
    var gender: Gender
    var avatarStyle: AvatarStyle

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

    var dateLabel: String? {
        switch self {
        case .today: return "10/16 Wed"
        case .tomorrow: return "10/17 Thu"
        default: return nil
        }
    }
}

// MARK: - Todo Set (Plan Container)

struct TodoSet: Identifiable, Hashable {
    let id = UUID()
    var title: String
    var subtitle: String
    var description: String
    var items: [TodoSetItem]
    var icon: String
    var imageAssetName: String?

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct TodoSetItem: Identifiable {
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
