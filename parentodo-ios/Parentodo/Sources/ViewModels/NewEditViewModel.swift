import Foundation
import Observation

/// ViewModel for New Todo creation screen.
/// DI: concrete FamilyDataStore in init (ScheduleEditViewModel pattern).
@Observable @MainActor
final class NewEditViewModel {
    let store: FamilyDataStore
    private(set) var today: Date
    let calendar: Calendar
    let editingTodo: Todo?

    // MARK: - State

    var title = ""
    var memo = ""
    var selectedGuide: GuideSubscriptionSummary?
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

    let headerDayFormatter: DateFormatter
    let headerMonthFormatter: DateFormatter

    static func headerFormatter(template: String, calendar: Calendar) -> DateFormatter {
        let f = DateFormatter()
        f.locale = calendar.locale ?? .current
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.setLocalizedDateFormatFromTemplate(template)
        return f
    }

    // MARK: - Init

    var isEditing: Bool { editingTodo != nil }

    init(store: FamilyDataStore, today: Date = Date(), calendar: Calendar = .current) {
        self.store = store
        self.today = today
        self.calendar = Calendar.gregorian(matching: calendar)
        headerDayFormatter = Self.headerFormatter(template: "Md", calendar: self.calendar)
        headerMonthFormatter = Self.headerFormatter(template: "MMM", calendar: self.calendar)
        self.editingTodo = nil
    }

    init(store: FamilyDataStore, todo: Todo, today: Date = Date(), calendar: Calendar = .current) {
        self.store = store
        self.today = today
        self.calendar = Calendar.gregorian(matching: calendar)
        headerDayFormatter = Self.headerFormatter(template: "Md", calendar: self.calendar)
        headerMonthFormatter = Self.headerFormatter(template: "MMM", calendar: self.calendar)
        self.editingTodo = todo
        title = todo.title
        memo = todo.memo ?? ""
        selectedSubjectKind = todo.subjectKind
        selectedChildIds = todo.subjectMemberId.map { Set([$0]) } ?? []
        if let prefill = Self.prefillDateSelection(for: todo, today: today, calendar: self.calendar) {
            selectedChip = prefill.chip
            selectedPortion = prefill.portion
            selectedDate = prefill.date
        } else {
            scheduleLocked = true
        }
    }

    /// True when the stored window has no chip representation. The date is then shown as stored and
    /// the save leaves the window untouched, so editing a title cannot reschedule the Todo.
    private(set) var scheduleLocked = false

    /// Edit mode keeps the day the stored window was matched against, so the prefilled chip keeps
    /// resolving to the stored window and a save after midnight cannot reschedule the Todo.
    func refreshToday(_ now: Date) {
        guard !isEditing else { return }
        today = now
    }

    var lockedWindowText: String {
        guard let editingTodo else { return "" }
        return WindowDisplayFormatter.format(
            windowStart: editingTodo.windowStart,
            windowEnd: editingTodo.windowEnd,
            precision: editingTodo.precision
        )
    }
}

// MARK: - DateChipCategory helper

extension DateChipCategory {
    var isMonth: Bool {
        if case .month = self { return true }
        return false
    }
}
