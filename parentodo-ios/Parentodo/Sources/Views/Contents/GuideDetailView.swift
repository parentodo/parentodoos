import SwiftUI

struct ResolvedGuideEntry {
    let item: GuideItem
    let window: ResolvedWindow
    let isPast: Bool
}
struct GuideSaveState {
    var failureMessage: String?
    var savedCount: Int?

    mutating func recordFailure(message: String) {
        failureMessage = message
    }

    mutating func clearFailure() {
        failureMessage = nil
    }

    mutating func recordSuccess(savedCount: Int) {
        failureMessage = nil
        self.savedCount = savedCount
    }
}

struct GuideDetailView: View {
    private enum Step {
        case todoTitlePreview
        case assignment
    }

    let guide: Guide
    @Environment(FamilyDataStore.self) private var store
    @Environment(\.dismiss) private var dismiss

    @State private var step: Step = .todoTitlePreview
    @State private var selectedChild: FamilyMemberInfo?
    @State private var isSaving = false
    @State private var saveState = GuideSaveState()
    @State private var showDatePicker = false
    @State private var pickedDate = Date.now
    @State private var entryYearAdjust = 0

    private var availableChildren: [FamilyMemberInfo] {
        let assignedIds = Set(
            store.activeGuides
                .filter { $0.sourceGuideId == guide.id }
                .flatMap(\.guideSubscriptions)
                .filter(\.isActive)
                .compactMap(\.subjectMemberId)
        )
        return store.childMembers.filter { !assignedIds.contains($0.id) }
    }

    private var isSchoolGuide: Bool {
        guide.anchorType == .schoolEntryDate
    }

    private var baseEntryYear: Int? {
        let birthDate = selectedChild?.birthDate ?? (showDatePicker ? nil : pickedDate)
        guard isSchoolGuide, let birthDate else { return nil }
        let birthYear = Calendar.current.component(.year, from: birthDate)
        let offset = guide.schoolSystem?.birthYearOffset ?? 6
        return birthYear + offset
    }

    private var adjustedEntryYear: Int? {
        guard let baseEntryYear else { return nil }
        return baseEntryYear + entryYearAdjust
    }

    private var resolvedAnchorDate: Date? {
        guard let child = selectedChild else { return nil }
        let birthDate = child.birthDate ?? pickedDate
        guard child.birthDate != nil || !showDatePicker else { return nil }
        return ScheduleResolver.resolveAnchorDate(
            anchorType: guide.anchorType,
            birthDate: birthDate,
            isBorn: child.isBorn,
            schoolSystem: guide.schoolSystem,
            schoolEntryYearOverride: isSchoolGuide ? adjustedEntryYear : nil
        )
    }

    private var resolvedItems: [ResolvedGuideEntry] {
        guard let anchorDate = resolvedAnchorDate else { return [] }
        let today = Date.now.isoDateString
        return guide.items.map { item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            let isPast = window.windowStart < today
            return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
        }.sorted { $0.item.sortOrder < $1.item.sortOrder }
    }

    private var futureItemCount: Int {
        resolvedItems.count { !$0.isPast }
    }

    private var entryYearDisplay: String? {
        guard let entryYear = adjustedEntryYear else { return nil }
        let monthName = Self.monthName(guide.schoolSystem?.entryMonth ?? 9)
        return String(
            format: AppStrings.localized(
                "content.assignment.entry_year.value",
                defaultValue: "%2$@ %1$d"
            ),
            entryYear,
            monthName
        )
    }

    private var entryYearAdjustmentDisplay: String {
        let signedAdjustment = entryYearAdjust > 0 ? "+\(entryYearAdjust)" : "\(entryYearAdjust)"
        return String(
            format: AppStrings.localized(
                "content.assignment.entry_year.adjusted",
                defaultValue: "Adjusted %@ years from automatic calculation"
            ),
            signedAdjustment
        )
    }

    var body: some View {
        NavigationStack {
            if step == .todoTitlePreview {
                GuideTodoTitlePreview(
                    guide: guide,
                    primaryTitle: AppStrings.localized("app.action.confirm", defaultValue: "Confirm"),
                    primaryIdentifier: "contents-guide-preview-confirm",
                    closeTitle: AppStrings.localized("app.action.cancel", defaultValue: "Cancel"),
                    closeIdentifier: "contents-guide-preview-cancel",
                    onPrimary: { step = .assignment },
                    onClose: { dismiss() }
                )
                .navigationBarTitleDisplayMode(.inline)
            } else {
                GuideAssignmentView(
                    guide: guide,
                    availableChildren: availableChildren,
                    isSchoolGuide: isSchoolGuide,
                    entryYearDisplay: entryYearDisplay,
                    entryYearAdjustmentDisplay: entryYearAdjustmentDisplay,
                    resolvedItems: resolvedItems,
                    isSaving: isSaving,
                    selectedChild: $selectedChild,
                    showDatePicker: $showDatePicker,
                    pickedDate: $pickedDate,
                    entryYearAdjust: $entryYearAdjust,
                    onClose: { dismiss() },
                    onSave: { startGuideSave() }
                )
                .background(Color.parentodoBg)
                .navigationBarTitleDisplayMode(.inline)
                .alert(saveConfirmationMessage, isPresented: saveConfirmationBinding) {
                    Button(AppStrings.localized("app.action.confirm", defaultValue: "Confirm")) {
                        saveState.savedCount = nil
                        dismiss()
                    }
                }
                .alert(
                    AppStrings.localized("app.alert.error", defaultValue: "Error"),
                    isPresented: saveErrorBinding
                ) {
                    Button(AppStrings.localized("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                        saveState.clearFailure()
                    }
                    Button(AppStrings.localized("app.action.retry", defaultValue: "Retry")) {
                        startGuideSave()
                    }
                } message: {
                    Text(saveState.failureMessage ?? "")
                }
            }
        }
    }
    private func startGuideSave() {
        saveState.clearFailure()
        Task { await saveGuide() }
    }

    private var saveConfirmationMessage: String {
        String(
            format: AppStrings.localized(
                "content.assignment.save_success",
                defaultValue: "%d todos\nwere added."
            ),
            saveState.savedCount ?? 0
        )
    }

    private var saveConfirmationBinding: Binding<Bool> {
        Binding(
            get: { saveState.savedCount != nil },
            set: { isPresented in
                guard !isPresented else { return }
                saveState.savedCount = nil
                dismiss()
            }
        )
    }
    private var saveErrorBinding: Binding<Bool> {
        Binding(
            get: { saveState.failureMessage != nil },
            set: { isPresented in
                guard !isPresented else { return }
                saveState.clearFailure()
            }
        )
    }

    private func saveGuide() async {
        guard let child = selectedChild,
              store.familyId != nil,
              let anchorDate = resolvedAnchorDate else { return }
        let savedItemCount = futureItemCount

        isSaving = true
        defer { isSaving = false }

        do {
            try await store.createFromGuide(
                guide: guide,
                memberId: child.id,
                anchorDate: anchorDate
            )
            saveState.recordSuccess(savedCount: savedItemCount)
        } catch {
            saveState.recordFailure(message: error.localizedDescription)
            CrashLogger.debugLog("[ContentsView] save error: \(error)")
        }
    }

    private static func monthName(_ month: Int) -> String {
        guard month >= 1 && month <= 12 else { return "\(month)" }
        guard let date = Calendar(identifier: .gregorian).date(
            from: DateComponents(year: 2_000, month: month, day: 1)
        ) else {
            return "\(month)"
        }
        return date.formatted(.dateTime.month(.wide))
    }
}
