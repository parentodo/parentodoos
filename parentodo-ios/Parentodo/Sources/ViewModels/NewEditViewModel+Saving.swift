import Foundation

extension NewEditViewModel {
    enum SaveValidation {
        case success
        case emptyTitle
        case saveFailed
    }

    private struct SaveInput {
        let title: String
        let memberIds: [String]
        let subjectKind: SubjectKind
        let guideId: String?
        let window: ResolvedWindow
    }

    func validateAndSave() async -> SaveValidation {
        guard !isSaving else { return .saveFailed }
        let preparation = prepareSaveInput()
        guard let input = preparation.input else { return preparation.failure }

        isSaving = true
        saveError = nil
        defer { isSaving = false }
        return await save(input)
    }

    private func prepareSaveInput() -> (input: SaveInput?, failure: SaveValidation) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty {
            showTitleError = true
            return (nil, .emptyTitle)
        }

        let window = resolvedWindow
        if blockPendingExtendedMemberLabelIfNeeded() {
            return (nil, .saveFailed)
        }
        if let subjectSelectionError {
            saveError = subjectSelectionError
            return (nil, .saveFailed)
        }

        return (
            SaveInput(
                title: trimmedTitle,
                memberIds: Array(selectedChildIds).sorted(),
                subjectKind: selectedSubjectKind,
                guideId: selectedGuide?.id,
                window: window
            ),
            .success
        )
    }

    private func blockPendingExtendedMemberLabelIfNeeded() -> Bool {
        guard let extendedMemberLabelSaveError else { return false }
        extendedMemberError = extendedMemberLabelSaveError
        saveError = extendedMemberLabelSaveError
        return true
    }

    private func save(_ input: SaveInput) async -> SaveValidation {
        do {
            let request = CustomTodoCreationRequest(
                title: input.title,
                memberIds: input.memberIds,
                subjectKind: input.subjectKind,
                guideId: input.guideId,
                windowStart: input.window.windowStart,
                windowEnd: input.window.windowEnd,
                precision: input.window.precision,
                dueAt: input.window.dueAt
            )
            try await store.createCustomTodos(request: request)
            return .success
        } catch {
            saveError = error.localizedDescription
            CrashLogger.debugLog("[NewEditViewModel] save error: \(error)")
            return .saveFailed
        }
    }
}
