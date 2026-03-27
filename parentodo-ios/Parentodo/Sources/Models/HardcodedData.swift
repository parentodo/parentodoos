// swiftlint:disable file_length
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
        case baby       // 赤ちゃん (white hood)
        case toddlerBoy // 男の子 (blue outfit, brown hair)
        case toddlerGirl // 女の子 (yellow hat)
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
        case mama   // 엄마 - warm brown hair, gentle face
        case papa   // 아빠 - short dark hair
        case baby   // 아기 - white hood
        case toddlerBoy  // 남아 - blue outfit
        case toddlerGirl // 여아 - yellow hat
    }
}

// MARK: - Statistics Models

struct MemberStat {
    let name: String
    let completed: Int
    let total: Int
}

// MARK: - Hardcoded Data

// swiftlint:disable:next type_body_length
enum HardcodedData {

    // MARK: - Children

    static let children: [Child] = [
        Child(name: "Yu", birthday: "2024/03/15", gender: .male, avatarStyle: .toddlerBoy),
        Child(name: "Aki", birthday: "2025/08/20", gender: .female, avatarStyle: .baby)
    ]

    // MARK: - Family Members

    static let adultFamilyMembers: [FamilyMember] = familyMembers.filter { $0.role != .child }

    static let familyMembers: [FamilyMember] = [
        // Figma order: children first, then parents
        FamilyMember(name: "Yu", role: .child, avatarStyle: .toddlerBoy),
        FamilyMember(name: "Aki", role: .child, avatarStyle: .baby),
        FamilyMember(name: "Kotaro", role: .child, avatarStyle: .toddlerGirl),
        FamilyMember(name: "Mom", role: .mama, avatarStyle: .mama),
        FamilyMember(name: "Dad", role: .papa, avatarStyle: .papa)
    ]

    // MARK: - Todo Sets

    static let todoSets: [TodoSet] = [
        TodoSet(
            title: "Prenatal Checkup",
            subtitle: "Pregnancy checkup schedule",
            description: "A summary of the checkup schedule from early pregnancy to delivery. " +
                "Review what tests are needed at each stage.",
            items: [
                TodoSetItem(title: "First Checkup", period: "Week 8"),
                TodoSetItem(title: "Blood Test", period: "Week 10"),
                TodoSetItem(title: "Ultrasound", period: "Week 12"),
                TodoSetItem(title: "Prenatal Checkup (2nd)", period: "Week 16"),
                TodoSetItem(title: "Gender Check", period: "Week 20")
            ],
            icon: "stethoscope",
            imageAssetName: "todoset_prenatal"
        ),
        TodoSet(
            title: "Birth Preparation",
            subtitle: "Pre-birth preparation checklist",
            description: "Are you ready to welcome your baby? " +
                "A checklist from buying baby supplies to hospital bag prep.",
            items: [
                TodoSetItem(title: "Buy Crib", period: "By Week 28"),
                TodoSetItem(title: "Pack Hospital Bag", period: "By Week 36"),
                TodoSetItem(title: "Install Car Seat", period: "By Week 37"),
                TodoSetItem(title: "Check Route to Hospital", period: "By Week 38")
            ],
            icon: "bag.fill",
            imageAssetName: "todoset_birth_prep"
        ),
        TodoSet(
            title: "Postpartum Depression Care",
            subtitle: "Postpartum mental health care",
            description: "Postpartum depression can happen to anyone. " +
                "Key care points including daily mood checks and support resources.",
            items: [
                TodoSetItem(title: "Mood Check", period: "Daily"),
                TodoSetItem(title: "Sleep Log", period: "Daily"),
                TodoSetItem(title: "Check Support Resources", period: "1 Week After Birth"),
                TodoSetItem(title: "Postpartum Checkup", period: "1 Month After Birth")
            ],
            icon: "heart.fill",
            imageAssetName: "todoset_postpartum"
        ),
        TodoSet(
            title: "Vaccinations",
            subtitle: "Child vaccination schedule",
            description: "Vaccination schedule starting from 2 months. Keep track so you don't miss any doses.",
            items: [
                TodoSetItem(title: "Hepatitis B (1st)", period: "2 Months"),
                TodoSetItem(title: "Rotavirus (1st)", period: "2 Months"),
                TodoSetItem(title: "Hib (1st)", period: "2 Months"),
                TodoSetItem(title: "PCV (1st)", period: "2 Months"),
                TodoSetItem(title: "DTaP-IPV (1st)", period: "3 Months"),
                TodoSetItem(title: "BCG", period: "5 Months")
            ],
            icon: "syringe",
            imageAssetName: "todoset_vaccination"
        ),
        TodoSet(
            title: "Post-Birth Paperwork",
            subtitle: "Filing and application deadlines",
            description: "A summary of post-birth paperwork including birth registration, " +
                "health insurance, and child allowance.",
            items: [
                TodoSetItem(title: "Birth Registration", period: "Within 14 Days"),
                TodoSetItem(title: "Health Insurance Enrollment", period: "Immediately"),
                TodoSetItem(title: "Child Allowance Application", period: "Within 15 Days")
            ],
            icon: "doc.text.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Postpartum Recovery",
            subtitle: "Postpartum recovery plan",
            description: "A schedule for postpartum recovery and healthy fitness.",
            items: [
                TodoSetItem(title: "Start Postpartum Exercise", period: "1 Month Postpartum"),
                TodoSetItem(title: "Use Pelvic Belt", period: "Immediately")
            ],
            icon: "figure.walk",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Child Milestones",
            subtitle: "Important milestone list",
            description: "Milestones like first meal ceremony, first festival, " +
                "and birthdays to celebrate your child's growth.",
            items: [
                TodoSetItem(title: "First Meal Ceremony", period: "100 Days"),
                TodoSetItem(title: "First Festival", period: "First Seasonal Festival"),
                TodoSetItem(title: "1st Birthday", period: "Age 1")
            ],
            icon: "gift.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Baby Food (Weaning)",
            subtitle: "Age-based weaning food guide",
            description: "Weaning food schedule from 5 months. Guides you through early, middle, and late stages.",
            items: [
                TodoSetItem(title: "Start Weaning (Rice Porridge)", period: "5 Months"),
                TodoSetItem(title: "Start Vegetable Puree", period: "6 Months"),
                TodoSetItem(title: "Start Protein", period: "7 Months")
            ],
            icon: "fork.knife",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Baby Supplies",
            subtitle: "Essential baby supplies checklist",
            description: "A checklist of essential childcare items needed from the newborn stage.",
            items: [
                TodoSetItem(title: "Stroller", period: "Before Birth"),
                TodoSetItem(title: "Baby Carrier", period: "1 Month"),
                TodoSetItem(title: "Baby Bath", period: "Before Birth")
            ],
            icon: "cart.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Daycare/Preschool Prep",
            subtitle: "Daycare & preschool preparation",
            description: "A checklist of items and procedures needed for enrollment.",
            items: [
                TodoSetItem(title: "Enrollment Application", period: "Fall Before Enrollment"),
                TodoSetItem(title: "Buy Uniform", period: "2 Months Before"),
                TodoSetItem(title: "Label Everything", period: "1 Month Before")
            ],
            icon: "building.2.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Elementary School Prep",
            subtitle: "Pre-enrollment preparation list",
            description: "Everything needed for elementary school from backpack to school supplies.",
            items: [
                TodoSetItem(title: "Buy School Backpack", period: "Summer Before 1st Grade"),
                TodoSetItem(title: "Buy School Supplies", period: "2 Months Before"),
                TodoSetItem(title: "Check School Route", period: "1 Month Before")
            ],
            icon: "backpack.fill",
            imageAssetName: nil
        ),
        TodoSet(
            title: "Shichi-Go-San Prep",
            subtitle: "Shichi-Go-San celebration preparation",
            description: "Preparation for Shichi-Go-San from kimono rental to photo studio booking.",
            items: [
                TodoSetItem(title: "Book Kimono Rental", period: "3 Months Before"),
                TodoSetItem(title: "Book Photo Studio", period: "2 Months Before"),
                TodoSetItem(title: "Book Shrine Visit", period: "1 Month Before")
            ],
            icon: "sparkles",
            imageAssetName: nil
        )
    ]

    // MARK: - Active Todo Sets (for Settings display)

    static let activeTodoSets: [TodoSet] = todoSets.filter {
        ["Birth Preparation", "Postpartum Depression Care", "Vaccinations"].contains($0.title)
    }

    // MARK: - Sample Todos

    static let sampleTodos: [TodoItem] = [
        // Rescheduled items
        TodoItem(title: "Check milk supply", timeCategory: .reschedule, label: "Shopping", assignee: "Dad"),
        TodoItem(title: "Review Yu's bedtime routine", timeCategory: .reschedule, assignee: "Mom"),
        TodoItem(title: "Review insurance", timeCategory: .reschedule, assignee: "Dad"),
        TodoItem(title: "Research weaning recipes", timeCategory: .reschedule, label: "Weaning", assignee: "Mom"),
        TodoItem(title: "Clean car seat", timeCategory: .reschedule, assignee: "Dad"),
        TodoItem(title: "Backup photos", timeCategory: .reschedule),
        TodoItem(title: "Tidy up toys", timeCategory: .reschedule, assignee: "Mom"),
        TodoItem(title: "Sterilize bottles", timeCategory: .reschedule, assignee: "Dad"),
        TodoItem(title: "Wash baby clothes", timeCategory: .reschedule, assignee: "Mom"),
        // Today
        TodoItem(title: "School orientation", timeCategory: .today, assignee: "Mom", timeString: "8:30"),
        TodoItem(title: "Meeting", timeCategory: .today, assignee: "Dad", timeString: "8:30"),
        TodoItem(title: "Class visit", timeCategory: .today, assignee: "Mom", hasCalendarSync: true),
        // Tomorrow
        TodoItem(title: "Meeting", timeCategory: .tomorrow, assignee: "Dad", timeString: "8:30"),
        // This Week
        TodoItem(
            title: "Class visit", timeCategory: .thisWeek,
            assignee: "Mom", dateString: "10.16 Wed", timeString: "8:30"
        ),
        TodoItem(title: "Play at the park", timeCategory: .thisWeek, assignee: "Dad"),
        TodoItem(title: "Sort baby clothes", timeCategory: .thisWeek, assignee: "Mom"),
        // Next Week
        TodoItem(title: "Aki's 3-month checkup", timeCategory: .nextWeek, label: "Checkup", assignee: "Mom"),
        // This Month
        TodoItem(title: "Organize photos", timeCategory: .thisMonth),
        // Next Month
        TodoItem(title: "Daycare visit", timeCategory: .nextMonth, assignee: "Dad"),
        // This Year
        TodoItem(title: "Passport application", timeCategory: .thisYear),
        // Future
        TodoItem(title: "Shichi-Go-San prep", timeCategory: .future)
    ]

    // MARK: - Statistics

    static let totalTodos = 159
    static let completedTodos = 34
    static let deletedTodos = 8
    static var completionPercentage: Int { completedTodos * 100 / totalTodos }

    static let memberStats: [MemberStat] = [
        // Figma order: children first, then parents
        MemberStat(name: "Yu", completed: 34, total: 159),
        MemberStat(name: "Aki", completed: 34, total: 159),
        MemberStat(name: "Kotaro", completed: 34, total: 159),
        MemberStat(name: "Mom", completed: 20, total: 85),
        MemberStat(name: "Dad", completed: 14, total: 74)
    ]

    // MARK: - Avatar helper

    static func avatarStyleForAssignee(_ name: String?) -> FamilyMember.FamilyAvatarStyle {
        guard let name else { return .baby }
        switch name {
        case "Mom": return .mama
        case "Dad": return .papa
        case "Yu": return .toddlerBoy
        case "Aki": return .baby
        case "Kotaro": return .toddlerGirl
        default: return .baby
        }
    }
}
