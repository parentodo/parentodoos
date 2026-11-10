import Foundation

// MARK: - Hardcoded Data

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

    static let guides: [SampleGuide] = [
        SampleGuide(
            title: "Prenatal Checkup",
            subtitle: "Pregnancy checkup schedule",
            description: "A summary of the checkup schedule from early pregnancy to delivery. " +
                "Review what tests are needed at each stage.",
            items: [
                SampleGuideItem(title: "First Checkup", period: "Week 8"),
                SampleGuideItem(title: "Blood Test", period: "Week 10"),
                SampleGuideItem(title: "Ultrasound", period: "Week 12"),
                SampleGuideItem(title: "Prenatal Checkup (2nd)", period: "Week 16"),
                SampleGuideItem(title: "Gender Check", period: "Week 20")
            ],
            icon: "stethoscope",
            imageAssetName: "todoset_prenatal"
        ),
        SampleGuide(
            title: "Birth Preparation",
            subtitle: "Pre-birth preparation checklist",
            description: "Are you ready to welcome your baby? " +
                "A checklist from buying baby supplies to hospital bag prep.",
            items: [
                SampleGuideItem(title: "Buy Crib", period: "By Week 28"),
                SampleGuideItem(title: "Pack Hospital Bag", period: "By Week 36"),
                SampleGuideItem(title: "Install Car Seat", period: "By Week 37"),
                SampleGuideItem(title: "Check Route to Hospital", period: "By Week 38")
            ],
            icon: "bag.fill",
            imageAssetName: "todoset_birth_prep"
        ),
        SampleGuide(
            title: "Postpartum Depression Care",
            subtitle: "Postpartum mental health care",
            description: "Postpartum depression can happen to anyone. " +
                "Key care points including daily mood checks and support resources.",
            items: [
                SampleGuideItem(title: "Mood Check", period: "Daily"),
                SampleGuideItem(title: "Sleep Log", period: "Daily"),
                SampleGuideItem(title: "Check Support Resources", period: "1 Week After Birth"),
                SampleGuideItem(title: "Postpartum Checkup", period: "1 Month After Birth")
            ],
            icon: "heart.fill",
            imageAssetName: "todoset_postpartum"
        ),
        SampleGuide(
            title: "Vaccinations",
            subtitle: "Child vaccination schedule",
            description: "Vaccination schedule starting from 2 months. Keep track so you don't miss any doses.",
            items: [
                SampleGuideItem(title: "Hepatitis B (1st)", period: "2 Months"),
                SampleGuideItem(title: "Rotavirus (1st)", period: "2 Months"),
                SampleGuideItem(title: "Hib (1st)", period: "2 Months"),
                SampleGuideItem(title: "PCV (1st)", period: "2 Months"),
                SampleGuideItem(title: "DTaP-IPV (1st)", period: "3 Months"),
                SampleGuideItem(title: "BCG", period: "5 Months")
            ],
            icon: "syringe",
            imageAssetName: "todoset_vaccination"
        ),
        SampleGuide(
            title: "Post-Birth Paperwork",
            subtitle: "Filing and application deadlines",
            description: "A summary of post-birth paperwork including birth registration, " +
                "health insurance, and child allowance.",
            items: [
                SampleGuideItem(title: "Birth Registration", period: "Within 14 Days"),
                SampleGuideItem(title: "Health Insurance Enrollment", period: "Immediately"),
                SampleGuideItem(title: "Child Allowance Application", period: "Within 15 Days")
            ],
            icon: "doc.text.fill",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Postpartum Recovery",
            subtitle: "Postpartum recovery plan",
            description: "A schedule for postpartum recovery and healthy fitness.",
            items: [
                SampleGuideItem(title: "Start Postpartum Exercise", period: "1 Month Postpartum"),
                SampleGuideItem(title: "Use Pelvic Belt", period: "Immediately")
            ],
            icon: "figure.walk",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Child Milestones",
            subtitle: "Important milestone list",
            description: "Milestones like first meal ceremony, first festival, " +
                "and birthdays to celebrate your child's growth.",
            items: [
                SampleGuideItem(title: "First Meal Ceremony", period: "100 Days"),
                SampleGuideItem(title: "First Festival", period: "First Seasonal Festival"),
                SampleGuideItem(title: "1st Birthday", period: "Age 1")
            ],
            icon: "gift.fill",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Baby Food (Weaning)",
            subtitle: "Age-based weaning food guide",
            description: "Weaning food schedule from 5 months. Guides you through early, middle, and late stages.",
            items: [
                SampleGuideItem(title: "Start Weaning (Rice Porridge)", period: "5 Months"),
                SampleGuideItem(title: "Start Vegetable Puree", period: "6 Months"),
                SampleGuideItem(title: "Start Protein", period: "7 Months")
            ],
            icon: "fork.knife",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Baby Supplies",
            subtitle: "Essential baby supplies checklist",
            description: "A checklist of essential childcare items needed from the newborn stage.",
            items: [
                SampleGuideItem(title: "Stroller", period: "Before Birth"),
                SampleGuideItem(title: "Baby Carrier", period: "1 Month"),
                SampleGuideItem(title: "Baby Bath", period: "Before Birth")
            ],
            icon: "cart.fill",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Daycare/Preschool Prep",
            subtitle: "Daycare & preschool preparation",
            description: "A checklist of items and procedures needed for enrollment.",
            items: [
                SampleGuideItem(title: "Enrollment Application", period: "Fall Before Enrollment"),
                SampleGuideItem(title: "Buy Uniform", period: "2 Months Before"),
                SampleGuideItem(title: "Label Everything", period: "1 Month Before")
            ],
            icon: "building.2.fill",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Elementary School Prep",
            subtitle: "Pre-enrollment preparation list",
            description: "Everything needed for elementary school from backpack to school supplies.",
            items: [
                SampleGuideItem(title: "Buy School Backpack", period: "Summer Before 1st Grade"),
                SampleGuideItem(title: "Buy School Supplies", period: "2 Months Before"),
                SampleGuideItem(title: "Check School Route", period: "1 Month Before")
            ],
            icon: "backpack.fill",
            imageAssetName: nil
        ),
        SampleGuide(
            title: "Shichi-Go-San Prep",
            subtitle: "Shichi-Go-San celebration preparation",
            description: "Preparation for Shichi-Go-San from kimono rental to photo studio booking.",
            items: [
                SampleGuideItem(title: "Book Kimono Rental", period: "3 Months Before"),
                SampleGuideItem(title: "Book Photo Studio", period: "2 Months Before"),
                SampleGuideItem(title: "Book Shrine Visit", period: "1 Month Before")
            ],
            icon: "sparkles",
            imageAssetName: nil
        )
    ]
}

// MARK: - Active & Sample Data

extension HardcodedData {

    static let activeGuides: [SampleGuide] = guides.filter {
        ["Birth Preparation", "Postpartum Depression Care", "Vaccinations"].contains($0.title)
    }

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
}

// MARK: - Statistics

extension HardcodedData {

    static let totalTodos = 159
    static let completedTodos = 34
    static let deletedTodos = 8
    static var completionPercentage: Int { completedTodos * 100 / totalTodos }

    static let memberStats: [MemberStat] = [
        // Figma order: children first, then parents
        MemberStat(id: .member(MemberID(raw: "Yu")), name: "Yu", completed: 34, total: 159),
        MemberStat(id: .member(MemberID(raw: "Aki")), name: "Aki", completed: 34, total: 159),
        MemberStat(id: .member(MemberID(raw: "Kotaro")), name: "Kotaro", completed: 34, total: 159),
        MemberStat(id: .member(MemberID(raw: "Mom")), name: "Mom", completed: 20, total: 85),
        MemberStat(id: .member(MemberID(raw: "Dad")), name: "Dad", completed: 14, total: 74)
    ]
}

// MARK: - Avatar Helper

extension HardcodedData {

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
