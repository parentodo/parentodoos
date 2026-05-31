import Foundation
import Observation

/// ViewModel for New Todo creation screen.
/// DI: concrete FamilyDataStore in init (ScheduleEditViewModel pattern).
@Observable @MainActor
final class NewEditViewModel {
    private let store: FamilyDataStore

    // MARK: - State

    var title = ""
    var selectedGuide: GuideRecord?
    var selectedChip: DateChipCategory = .today
    var selectedPortion: MonthPortionSelection?
    var selectedDate: Date?
    var selectedChildIds: Set<String> = []
    var selectedSubjectKind: SubjectKind = .family
    var isSaving = false
    var saveError: String?
    var showCalendarPicker = false
    var showTitleError = false

    // MARK: - Static Formatters

    private static let todayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d EEE"
        return f
    }()

    // MARK: - Init

    init(store: FamilyDataStore) {
        self.store = store
    }

    // MARK: - Computed (exposed to View)

    var canSave: Bool {
        !title.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty
    }

    var todayDateString: String {
        Self.todayFormatter.string(from: Date())
    }

    var childMembers: [FamilyMemberInfo] {
        store.childMembers
    }

    struct GuideDisplayItem: Identifiable {
        let record: GuideRecord
        let title: String
        let icon: String
        var id: String { record.id }
    }

    var guideDisplayItems: [GuideDisplayItem] {
        store.activeGuides.compactMap { record in
            guard let guide = store.availableGuides.first(
                where: { $0.id == record.sourceGuideId }
            ) else { return nil }
            return GuideDisplayItem(
                record: record,
                title: guide.title,
                icon: guide.icon
            )
        }
    }

    var monthChips: [DateChipCategory] {
        let maxEnd: String? = {
            guard let gid = selectedGuide?.id else { return nil }
            return store.todos
                .filter { $0.guideId == gid && $0.status.isActive }
                .map(\.windowEnd).max()
        }()
        return DateSelection.monthChips(
            guideMaxWindowEnd: maxEnd
        )
    }

    var resolvedWindow: ResolvedWindow {
        DateSelection.resolve(
            chip: selectedChip,
            portion: selectedPortion,
            selectedDate: selectedDate
        )
    }

    var showPortionRow: Bool {
        selectedChip.isMonth
    }

    // MARK: - Actions

    func selectGuide(_ guide: GuideRecord?) {
        selectedGuide = guide
        if let guide {
            selectedChildIds = Set(guide.guideSubscriptions.compactMap(\.subjectMemberId))
            selectedSubjectKind = .member
        }
    }

    func selectFamilySubject() {
        selectedSubjectKind = .family
        selectedChildIds.removeAll()
    }

    func selectUndeterminedSubject() {
        selectedSubjectKind = .undetermined
        selectedChildIds.removeAll()
    }

    func toggleMemberSubject(_ id: String) {
        selectedSubjectKind = .member
        if selectedChildIds.contains(id) {
            selectedChildIds.remove(id)
            if selectedChildIds.isEmpty {
                selectedSubjectKind = .family
            }
        } else {
            selectedChildIds.insert(id)
        }
    }

    func selectChip(_ chip: DateChipCategory) {
        selectedChip = chip
        selectedPortion = nil
        selectedDate = nil
        showCalendarPicker = false
    }

    func selectPortion(_ portion: MonthPortionSelection) {
        selectedPortion = portion
        if portion == .specificDate {
            showCalendarPicker = true
        } else {
            showCalendarPicker = false
        }
    }

    func selectSpecificDate(_ date: Date) {
        selectedDate = date
        // Calendar stays open so user can change date.
        // Dismisses when they pick another chip or portion.
    }

    // MARK: - Validation + Save

    enum SaveValidation {
        case success
        case emptyTitle
        case saveFailed
    }

    func validateAndSave() async -> SaveValidation {
        guard !isSaving else { return .saveFailed }

        let trimmed = title.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if trimmed.isEmpty {
            showTitleError = true
            return .emptyTitle
        }

        isSaving = true
        saveError = nil

        let window = resolvedWindow
        let guideId = selectedGuide?.id
        let memberIds = Array(selectedChildIds)
        let subjectKind: SubjectKind = memberIds.isEmpty ? selectedSubjectKind : .member

        do {
            try await store.createCustomTodos(
                title: trimmed,
                memberIds: memberIds,
                subjectKind: subjectKind,
                guideId: guideId,
                windowStart: window.windowStart,
                windowEnd: window.windowEnd,
                precision: window.precision,
                dueAt: window.dueAt
            )
            isSaving = false
            return .success
        } catch {
            isSaving = false
            saveError = error.localizedDescription
            CrashLogger.debugLog(
                "[NewEditViewModel] save error: \(error)"
            )
            return .saveFailed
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
