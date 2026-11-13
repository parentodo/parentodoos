import Foundation
import Observation

/// ViewModel for New Todo creation screen.
/// DI: concrete FamilyDataStore in init (ScheduleEditViewModel pattern).
@Observable @MainActor
final class NewEditViewModel {
    let store: FamilyDataStore
    let today: Date
    let editingTodo: Todo?

    // MARK: - State

    var title = ""
    var memo = ""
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

    var isEditing: Bool { editingTodo != nil }

    init(store: FamilyDataStore, today: Date = Date()) {
        self.store = store
        self.today = today
        self.editingTodo = nil
    }

    init(store: FamilyDataStore, todo: Todo, today: Date = Date()) {
        self.store = store
        self.today = today
        self.editingTodo = todo
        title = todo.title
        memo = todo.memo ?? ""
        selectedSubjectKind = todo.subjectKind
        selectedChildIds = todo.subjectMemberId.map { Set([$0]) } ?? []
        let prefill = Self.prefillDateSelection(for: todo, today: today)
        selectedChip = prefill.chip
        selectedPortion = prefill.portion
        selectedDate = prefill.date
    }
}

// MARK: - DateChipCategory helper

extension DateChipCategory {
    var isMonth: Bool {
        if case .month = self { return true }
        return false
    }
}
