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
    var extendedMemberLabel = ""
    var extendedMemberError: String?
    var isCreatingExtendedMember = false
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
        && extendedMemberLabelSaveError == nil
        && subjectSelectionError == nil
    }

    var canCreateExtendedMember: Bool {
        !extendedMemberLabel.trimmingCharacters(
            in: .whitespacesAndNewlines
        ).isEmpty
        && !isCreatingExtendedMember
    }

    var todayDateString: String {
        Self.todayFormatter.string(from: Date())
    }

    var childMembers: [FamilyMemberInfo] {
        store.childMembers
    }

    var subjectMembers: [FamilyMemberInfo] {
        store.subjectMembers
    }

    struct SubjectPickerOption: Identifiable {
        enum Category: String {
            case family
            case undetermined
            case member
            case extended
        }

        let id: String
        let label: String
        let category: Category
        let member: FamilyMemberInfo?

        var memberId: String? { member?.id }

        static let family = Self(
            id: "subject-family",
            label: "Family",
            category: .family,
            member: nil
        )

        static let undetermined = Self(
            id: "subject-undetermined",
            label: "Undetermined",
            category: .undetermined,
            member: nil
        )
    }

    var subjectPickerOptions: [SubjectPickerOption] {
        [
            .family,
            .undetermined
        ] + subjectMembers.map { member in
            SubjectPickerOption(
                id: "subject-member-\(member.id)",
                label: member.name,
                category: member.memberRole == .extended ? .extended : .member,
                member: member
            )
        }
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
                title: guide.displayTitle,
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

    private var subjectSelectionError: String? {
        switch selectedSubjectKind {
        case .member:
            guard !selectedChildIds.isEmpty else {
                return "Choose a member, Family, or Undetermined before saving."
            }
            let selectableMemberIds = Set(subjectMembers.map(\.id))
            guard selectedChildIds.allSatisfy({ selectableMemberIds.contains($0) }) else {
                return "Choose an active family member before saving."
            }
            return nil
        case .family:
            return selectedChildIds.isEmpty
                ? nil
                : "Family Todos cannot include selected members."
        case .undetermined:
            return selectedChildIds.isEmpty
                ? nil
                : "Undetermined Todos cannot include selected members."
        }
    }

    private var extendedMemberLabelSaveError: String? {
        guard !extendedMemberLabel.isEmpty else { return nil }
        let label = extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            return "Enter a label before adding an extended member."
        }
        return "Add the extended member label or clear it before saving."
    }

    private func blockPendingExtendedMemberLabelIfNeeded() -> Bool {
        guard let extendedMemberLabelSaveError else { return false }
        extendedMemberError = extendedMemberLabelSaveError
        saveError = extendedMemberLabelSaveError
        return true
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
        } else {
            selectedChildIds.insert(id)
        }
    }

    func selectSubjectOption(_ option: SubjectPickerOption) {
        switch option.category {
        case .family:
            selectFamilySubject()
        case .undetermined:
            selectUndeterminedSubject()
        case .member, .extended:
            guard let memberId = option.memberId else { return }
            toggleMemberSubject(memberId)
        }
    }

    func isSubjectOptionSelected(_ option: SubjectPickerOption) -> Bool {
        switch option.category {
        case .family:
            selectedSubjectKind == .family && selectedChildIds.isEmpty
        case .undetermined:
            selectedSubjectKind == .undetermined && selectedChildIds.isEmpty
        case .member, .extended:
            selectedSubjectKind == .member
                && (option.memberId.map(selectedChildIds.contains) ?? false)
        }
    }

    func createAndSelectExtendedMember() async {
        guard !isCreatingExtendedMember else { return }
        let label = extendedMemberLabel.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !label.isEmpty else {
            extendedMemberError = "Enter a label before adding an extended member."
            return
        }

        isCreatingExtendedMember = true
        extendedMemberError = nil
        do {
            let member = try await store.createExtendedMember(label: label)
            selectedSubjectKind = .member
            selectedChildIds = [member.id]
            extendedMemberLabel = ""
        } catch {
            extendedMemberError = error.localizedDescription
        }
        isCreatingExtendedMember = false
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

        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            showTitleError = true
            return .emptyTitle
        }

        let window = resolvedWindow
        let guideId = selectedGuide?.id
        if blockPendingExtendedMemberLabelIfNeeded() {
            return .saveFailed
        }
        if let subjectSelectionError {
            saveError = subjectSelectionError
            return .saveFailed
        }

        let memberIds = Array(selectedChildIds).sorted()
        let subjectKind = selectedSubjectKind
        isSaving = true
        saveError = nil
        defer { isSaving = false }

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
            return .success
        } catch {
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
