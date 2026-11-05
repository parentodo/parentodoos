import SwiftUI

// MARK: - App Navigation State

@Observable @MainActor
final class AppState {
    var currentFlow: AppFlow = .splash
    var currentUserUID: String?
    var pendingMagicLinkURL: URL?
    var pendingInviteToken: String?

    enum AppFlow {
        case splash
        case start
        case login
        case onboarding
        case tutorial
        case att
        case main
    }
}

// MARK: - Onboarding Profile Draft

struct ChildProfileDraft: Equatable {
    var name = ""
    var birthDate: Date?
    var gender: Child.Gender = .unknown
    var isBorn = true

    static var initial: Self {
        #if DEBUG
        if let debugDate = debugBirthDate {
            return Self(birthDate: debugDate)
        }
        #endif
        return Self()
    }

    var normalizedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var persistedBirthday: String {
        guard let birthDate else { return "" }
        return Self.dateFormatter.string(from: birthDate)
    }

    func validation(referenceDate: Date = Date()) -> ChildProfileValidationError? {
        if normalizedName.isEmpty {
            return .nameRequired
        }
        guard let birthDate else {
            return .dateRequired
        }

        let calendar = Calendar.current
        let selectedDay = calendar.startOfDay(for: birthDate)
        let today = calendar.startOfDay(for: referenceDate)
        if isBorn, selectedDay > today {
            return .birthDateInFuture
        }
        if !isBorn, selectedDay < today {
            return .dueDateInPast
        }
        return nil
    }

    init(
        name: String = "",
        birthDate: Date? = nil,
        gender: Child.Gender = .unknown,
        isBorn: Bool = true
    ) {
        self.name = name
        self.birthDate = birthDate
        self.gender = gender
        self.isBorn = isBorn
    }

    init(child: Child) {
        self.name = child.name
        self.birthDate = Self.dateFormatter.date(from: child.birthday)
        self.gender = child.gender
        self.isBorn = child.isBorn
    }

    private static let dateFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy/MM/dd"
        return formatter
    }()

    #if DEBUG
    private static var debugBirthDate: Date? {
        guard let value = UserDefaults.standard.string(forKey: "debug_childBirthDate") else {
            return nil
        }
        return dateFormatter.date(from: value)
    }
    #endif
}

enum ChildProfileValidationError: Equatable {
    case nameRequired
    case dateRequired
    case birthDateInFuture
    case dueDateInPast

    var message: String {
        switch self {
        case .nameRequired:
            return AppStrings.localized(
                "onboarding.child_profile.error.name_required",
                defaultValue: "Enter a name or nickname."
            )
        case .dateRequired:
            return AppStrings.localized(
                "onboarding.child_profile.error.date_required",
                defaultValue: "Choose a date to continue."
            )
        case .birthDateInFuture:
            return AppStrings.localized(
                "onboarding.child_profile.error.birth_future",
                defaultValue: "A birth date cannot be in the future."
            )
        case .dueDateInPast:
            return AppStrings.localized(
                "onboarding.child_profile.error.due_past",
                defaultValue: "An expected date cannot be in the past."
            )
        }
    }

    var isDateError: Bool {
        switch self {
        case .nameRequired: return false
        case .dateRequired, .birthDateInFuture, .dueDateInPast: return true
        }
    }
}

// MARK: - Onboarding State

@Observable @MainActor
final class OnboardingState {
    var step: OnboardingStep = .childCount
    // Keep the scalar for persistence/test compatibility; `hasSelectedChildCount`
    // distinguishes the initial unselected UI state from the value 1.
    var selectedChildCount: Int = 1
    var hasSelectedChildCount = false
    var isTwins = false
    var children: [Child] = []
    var childDrafts: [ChildProfileDraft] = []
    var currentChildIndex: Int = 0
    var selectedGuides: Set<String> = []

    enum OnboardingStep: Equatable {
        case invitePrompt
        case inviteCodeEntry
        case childCount
        case childProfile
        case guideSelection
    }

    var totalChildrenToRegister: Int {
        isTwins ? 2 : min(max(selectedChildCount, 1), 9)
    }

    var currentChildLabel: String {
        let count = totalChildrenToRegister
        if currentChildIndex >= count {
            return AppStrings.localized(
                "onboarding.child_profile.child",
                defaultValue: "Child's Profile"
            )
        }
        if count == 1 {
            return AppStrings.localized(
                "onboarding.child_profile.child",
                defaultValue: "Child's Profile"
            )
        }
        switch currentChildIndex {
        case 0:
            return AppStrings.localized(
                "onboarding.child_profile.youngest",
                defaultValue: "Youngest Child's Profile"
            )
        case 1 where count == 2:
            return AppStrings.localized(
                "onboarding.child_profile.oldest",
                defaultValue: "Oldest Child's Profile"
            )
        case 1:
            return AppStrings.localized(
                "onboarding.child_profile.middle",
                defaultValue: "Middle Child's Profile"
            )
        case 2 where count == 3:
            return AppStrings.localized(
                "onboarding.child_profile.oldest",
                defaultValue: "Oldest Child's Profile"
            )
        default:
            return AppStrings.format(
                "onboarding.child_profile.position",
                defaultValue: "Child %d of %d",
                currentChildIndex + 1,
                count
            )
        }
    }

    var currentChildProgressLabel: String {
        AppStrings.format(
            "onboarding.child_profile.progress",
            defaultValue: "%d of %d",
            min(currentChildIndex + 1, totalChildrenToRegister),
            totalChildrenToRegister
        )
    }

    var selectedCountLabel: String {
        let count = selectedGuides.count
        if count > 0 {
            return AppStrings.format(
                "onboarding.guides.next_count",
                defaultValue: "Next (%d)",
                count
            )
        }
        return AppStrings.localized("app.action.next", defaultValue: "Next")
    }

    func selectChildCount(_ count: Int, isTwins: Bool) {
        selectedChildCount = min(max(count, 1), 9)
        self.isTwins = isTwins
        hasSelectedChildCount = true
        prepareChildDrafts()
    }

    func prepareChildDrafts() {
        if childDrafts.isEmpty, !children.isEmpty {
            childDrafts = children.map(ChildProfileDraft.init(child:))
        }
        while childDrafts.count < totalChildrenToRegister {
            childDrafts.append(.initial)
        }
        if childDrafts.count > totalChildrenToRegister {
            childDrafts.removeLast(childDrafts.count - totalChildrenToRegister)
        }
        if children.count > totalChildrenToRegister {
            children.removeLast(children.count - totalChildrenToRegister)
        }
    }

    func draft(at index: Int) -> ChildProfileDraft {
        guard childDrafts.indices.contains(index) else { return .initial }
        return childDrafts[index]
    }

    func updateDraft(_ draft: ChildProfileDraft, at index: Int) {
        guard index >= 0 else { return }
        while childDrafts.count <= index {
            childDrafts.append(.initial)
        }
        childDrafts[index] = draft
    }

    func commitChildProfile(at index: Int) {
        let draft = draft(at: index)
        let child = Child(
            name: draft.normalizedName,
            birthday: draft.persistedBirthday,
            gender: draft.gender,
            avatarStyle: draft.gender.childAvatarStyle,
            isBorn: draft.isBorn
        )
        if children.indices.contains(index) {
            children[index] = child
        } else {
            children.append(child)
        }
    }

    func keepOnlyGuides(withIDs guideIDs: Set<String>) {
        selectedGuides.formIntersection(guideIDs)
    }

    func reset() {
        step = .invitePrompt
        selectedChildCount = 1
        hasSelectedChildCount = false
        isTwins = false
        children = []
        childDrafts = []
        currentChildIndex = 0
        selectedGuides = []
    }
}

// MARK: - Main Tab

enum MainTab: Int, CaseIterable {
    case home = 0
    case contents
    case activity
    case status
    case setting

    var title: String {
        switch self {
        case .home: return "Home"
        case .contents: return "Contents"
        case .activity: return "Activity"
        case .status: return "Status"
        case .setting: return "Settings"
        }
    }

    var icon: String {
        switch self {
        case .home: return "house.fill"
        case .contents: return "doc.text.fill"
        case .activity: return "clock.arrow.circlepath"
        case .status: return "chart.bar.fill"
        case .setting: return "gearshape.fill"
        }
    }
}
