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
    /// A fixed start; the injected clock fills it once, on appear.
    @State private var pickedDate = Self.epoch
    private static let epoch = Date(timeIntervalSince1970: 0)
    @State private var entryYearAdjust = 0

    private var availableChildren: [FamilyMemberInfo] {
        store.guides?.eligibleChildren(guideId: guide.id) ?? []
    }

    /// The child cards' date text, formatted by the service in the injected calendar.
    private var childBirthDateTexts: [String: String] {
        guard let guides = store.guides else { return [:] }
        var texts: [String: String] = [:]
        for child in availableChildren {
            if let birthDate = child.birthDate { texts[child.id] = guides.birthDateText(birthDate) }
        }
        return texts
    }

    private var preview: GuidePreview? {
        guard let child = selectedChild else { return nil }
        return store.guides?.preview(
            guideId: guide.id,
            childId: child.id,
            entryYearAdjust: entryYearAdjust,
            pickedBirthDate: showDatePicker ? nil : pickedDate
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
                    preview: preview,
                    birthDateTexts: childBirthDateTexts,
                    latestBirthDate: store.guides?.latestBirthDate ?? store.clock(),
                    isSaving: isSaving,
                    selectedChild: $selectedChild,
                    showDatePicker: $showDatePicker,
                    pickedDate: $pickedDate,
                    entryYearAdjust: $entryYearAdjust,
                    onClose: { dismiss() },
                    onSave: { startGuideSave() }
                )
                .background(DSColor.surfacePage)
                .toolbar(.hidden, for: .navigationBar)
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
        .onAppear {
            if pickedDate == Self.epoch { pickedDate = store.guides?.latestBirthDate ?? store.clock() }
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
        guard let child = selectedChild,
              let guides = store.guides,
              store.familyId != nil,
              preview?.canSave == true else { return }

        isSaving = true
        defer { isSaving = false }

        do {
            let results = try await guides.add(
                guideId: guide.id,
                for: [child.id],
                entryYearAdjust: entryYearAdjust,
                pickedBirthDate: showDatePicker ? nil : pickedDate
            )
            saveState.recordSuccess(savedCount: results.map(\.createdCount).reduce(0, +))
        } catch {
            saveState.recordFailure(message: error.localizedDescription)
            CrashLogger.debugLog("[ContentsView] save error: \(error)")
        }
    }
}
