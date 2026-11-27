import SwiftUI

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
    @State private var pickedDate: Date?
    @State private var entryYearAdjust = 0

    private var availableChildren: [FamilyMemberInfo] {
        store.guides?.eligibleChildren(guideId: guide.id) ?? []
    }

    private var isSchoolGuide: Bool {
        guide.anchorType == .schoolEntryDate
    }

    /// Only a child picked without a birth date sends one: if the stored child loses its birth date while
    /// this sheet is open, the preview then has no anchor instead of anchoring on the picker's default.
    private var pickedBirthDate: Date? {
        guard selectedChild?.birthDate == nil, !showDatePicker else { return nil }
        return pickedDate
    }

    private var pickedDateBinding: Binding<Date> {
        Binding(get: { pickedDate ?? preview?.latestBirthDate ?? .distantPast }, set: { pickedDate = $0 })
    }

    private var preview: GuidePreview? {
        guard let child = selectedChild else { return nil }
        return store.guides?.preview(
            guideId: guide.id,
            childId: child.id,
            entryYearAdjust: entryYearAdjust,
            pickedBirthDate: pickedBirthDate
        )
    }

    private var entryYearDisplay: String? {
        guard let entryYear = preview?.entryYear else { return nil }
        let monthName = store.calendar().gregorianMonthName(guide.schoolSystem?.entryMonth ?? 9)
        return String(
            format: AppStrings.guides("content.assignment.entry_year.value", defaultValue: "%2$@ %1$d"),
            entryYear,
            monthName
        )
    }

    private var entryYearAdjustmentDisplay: String {
        let signedAdjustment = entryYearAdjust > 0 ? "+\(entryYearAdjust)" : "\(entryYearAdjust)"
        return String(
            format: AppStrings.guides(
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
                    primaryTitle: AppStrings.common("app.action.confirm", defaultValue: "Confirm"),
                    primaryIdentifier: "contents-guide-preview-confirm",
                    closeTitle: AppStrings.common("app.action.cancel", defaultValue: "Cancel"),
                    closeIdentifier: "contents-guide-preview-cancel",
                    onPrimary: { step = .assignment },
                    onClose: { dismiss() }
                )
                .toolbar(.hidden, for: .navigationBar)
            } else {
                GuideAssignmentView(
                    guide: guide,
                    availableChildren: availableChildren,
                    isSchoolGuide: isSchoolGuide,
                    entryYearDisplay: entryYearDisplay,
                    entryYearAdjustmentDisplay: entryYearAdjustmentDisplay,
                    preview: preview,
                    isSaving: isSaving,
                    selectedChild: $selectedChild,
                    showDatePicker: $showDatePicker,
                    pickedDate: pickedDateBinding,
                    entryYearAdjust: $entryYearAdjust,
                    onClose: { dismiss() },
                    onSave: { startGuideSave() }
                )
                .background(DSColor.surfacePage)
                .toolbar(.hidden, for: .navigationBar)
                .onChange(of: showDatePicker) { _, isShowing in
                    // The picker's default is fixed when it first opens, so the preview and the save share one anchor.
                    if isShowing, pickedDate == nil { pickedDate = preview?.latestBirthDate }
                }
                .alert(saveConfirmationMessage, isPresented: saveConfirmationBinding) {
                    Button(AppStrings.common("app.action.confirm", defaultValue: "Confirm")) {
                        saveState.savedCount = nil
                        dismiss()
                    }
                    .accessibilityIdentifier("contents-guide-save-confirm")
                }
                .alert(
                    AppStrings.common("app.alert.error", defaultValue: "Error"),
                    isPresented: saveErrorBinding
                ) {
                    Button(AppStrings.common("app.action.cancel", defaultValue: "Cancel"), role: .cancel) {
                        saveState.clearFailure()
                    }
                    Button(AppStrings.common("app.action.retry", defaultValue: "Retry")) {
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
            format: AppStrings.guides("content.assignment.save_success", defaultValue: "%d todos were added."),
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
        guard let child = selectedChild, let guides = store.guides else { return }
        isSaving = true
        defer { isSaving = false }

        do {
            let result = try await guides.add(
                guideId: guide.id,
                childId: child.id,
                entryYearAdjust: entryYearAdjust,
                pickedBirthDate: pickedBirthDate
            )
            if case let .added(createdCount) = result {
                saveState.recordSuccess(savedCount: createdCount)
            }
        } catch {
            saveState.recordFailure(message: error.localizedDescription)
            CrashLogger.debugLog("[ContentsView] save error: \(error)")
        }
    }
}
