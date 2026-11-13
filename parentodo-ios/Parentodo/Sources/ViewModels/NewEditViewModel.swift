import Foundation
import Observation

/// ViewModel for New Todo creation screen.
/// DI: concrete FamilyDataStore in init (ScheduleEditViewModel pattern).
@Observable @MainActor
final class NewEditViewModel {
    let store: FamilyDataStore
    let today: Date

    // MARK: - State

    var title = ""
    var selectedGuide: GuideRecord?
    var selectedChip: DateChipCategory = .today
    var selectedPortion: MonthPortionSelection?
    var selectedDate: Date?
    var selectedChildIds: Set<String> = []
    var selectedSubjectKind: SubjectKind = .family
    var extendedMemberLabel = ""
    var extendedMemberError: String?
    var isCreatingExtendedMember = false
    var isSaving = false
    var saveError: String?
    var showCalendarPicker = false
    var showTitleError = false

    // MARK: - Header Formatters

    static let headerDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.setLocalizedDateFormatFromTemplate("Md")
        return f
    }()

    static let headerMonthFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = .current
        f.setLocalizedDateFormatFromTemplate("MMM")
        return f
    }()

    // MARK: - Init

    init(store: FamilyDataStore, today: Date = Date()) {
        self.store = store
        self.today = today
    }
}

// MARK: - DateChipCategory helper

extension DateChipCategory {
    var isMonth: Bool {
        if case .month = self { return true }
        return false
    }
}
