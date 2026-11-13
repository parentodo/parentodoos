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
    }

    /// Edit mode changes text only, so the schedule is shown read-only from the stored window
    /// rather than re-derived into chips that could disagree with it.
    var storedWindowText: String {
        guard let editingTodo else { return "" }
        return WindowDisplayFormatter.format(
            windowStart: editingTodo.windowStart,
            windowEnd: editingTodo.windowEnd,
            precision: editingTodo.precision
        )
    }

    var storedSubjectText: String {
        guard let editingTodo else { return "" }
        if let memberId = editingTodo.subjectMemberId,
           let member = subjectMembers.first(where: { $0.id == memberId }) {
            return member.name
        }
        switch editingTodo.subjectKind {
        case .family: return AppStrings.todos("new_edit.subject.family", defaultValue: "Family")
        case .undetermined: return AppStrings.todos("new_edit.subject.undetermined", defaultValue: "Undetermined")
        case .member: return AppStrings.todos("new_edit.subject.member", defaultValue: "Member")
        }
    }
}

// MARK: - DateChipCategory helper

extension DateChipCategory {
    var isMonth: Bool {
        if case .month = self { return true }
        return false
    }
}
