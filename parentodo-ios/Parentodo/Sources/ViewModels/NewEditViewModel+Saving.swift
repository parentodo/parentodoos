import Foundation

extension NewEditViewModel {
    enum SaveValidation {
        case success
        case emptyTitle
        case saveFailed
    }

    private struct SaveInput {
        let title: String
        let memo: String?
        let memberIds: [String]
        let subjectKind: SubjectKind
        let guideId: String?
        let window: ResolvedWindow
        let selection: TodoDateSelection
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

        if isSpecificDateSelectionIncomplete {
            saveError = AppStrings.todos(
                "newedit.error.specific_date_missing",
                defaultValue: "Pick a day in the selected month before saving."
            )
            return (nil, .saveFailed)
        }

        let window = resolvedWindow
        if blockPendingExtendedMemberLabelIfNeeded() {
            return (nil, .saveFailed)
        }
        guard let selection = saveSelection() else {
            saveError = AppStrings.todos(
                "newedit.error.specific_date_missing",
                defaultValue: "Pick a day in the selected month before saving."
            )
            return (nil, .saveFailed)
        }
        if let blockingError = subjectSelectionError ?? pastWindowError(window) {
            saveError = blockingError
            return (nil, .saveFailed)
        }

        let trimmedMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        return (
            SaveInput(
                title: trimmedTitle,
                memo: trimmedMemo.isEmpty ? nil : trimmedMemo,
                memberIds: Array(selectedChildIds).sorted(),
                subjectKind: selectedSubjectKind,
                // A custom todo owns no schedule rule or anchor, so it must not claim a guide.
                guideId: nil,
                window: window,
                selection: selection
            ),
            .success
        )
    }

    private func saveSelection() -> TodoDateSelection? {
        switch selectedChip {
        case .today:
            return TodoDateSelection(kind: .today)
        case .tomorrow:
            return TodoDateSelection(kind: .tomorrow)
        case .thisWeek:
            return TodoDateSelection(kind: .thisWeek)
        case .nextWeek:
            return TodoDateSelection(kind: .nextWeek)
        case .month(let year, let month):
            switch selectedPortion {
            case .early:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .early)
            case .mid:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .mid)
            case .late:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .late)
            case .specificDate:
                guard let selectedDate, let monthScope, monthScope.contains(selectedDate) else {
                    return nil
                }
                let picked = calendar.dateComponents([.year, .month, .day], from: selectedDate)
                guard let pickedYear = picked.year, let pickedMonth = picked.month, let pickedDay = picked.day else {
                    return nil
                }
                return TodoDateSelection(
                    kind: .month,
                    year: pickedYear,
                    month: pickedMonth,
                    portion: .date,
                    day: pickedDay
                )
            case .whole, nil:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .all)
            }
        }
    }

    /// SR-074 (Q-01): a new or changed window must not end before today (`DateSelection.refusesWindow`).
    private func pastWindowError(_ window: ResolvedWindow) -> String? {
        if editingTodo != nil, scheduleLocked { return nil }
        let stored = editingTodo.map {
            DateSelection.WindowKey(start: $0.windowStart, end: $0.windowEnd, precision: $0.precision.rawValue)
        }
        let key = DateSelection.WindowKey(
            start: window.windowStart, end: window.windowEnd, precision: window.precision.rawValue
        )
        guard DateSelection.refusesWindow(key, stored: stored, today: todayCivil) else { return nil }
        return editingTodo == nil ? ErrorText.customTodoCreateScheduleInPast : ErrorText.lifecycleScheduleInPast
    }

    private func blockPendingExtendedMemberLabelIfNeeded() -> Bool {
        guard let extendedMemberLabelSaveError else { return false }
        extendedMemberError = extendedMemberLabelSaveError
        saveError = extendedMemberLabelSaveError
        return true
    }

    private func save(_ input: SaveInput) async -> SaveValidation {
        if let todo = editingTodo {
            return await update(todo, input: input)
        }
        do {
            let request = CustomTodoCreationRequest(
                title: input.title,
                memberIds: input.memberIds,
                subjectKind: input.subjectKind,
                guideId: input.guideId,
                windowStart: input.window.windowStart,
                windowEnd: input.window.windowEnd,
                precision: input.window.precision,
                dueAt: input.window.dueAt,
                selection: input.selection,
                today: todayCivil,
                firstWeekday: calendar.firstWeekday
            )
            try await store.createCustomTodos(request: request)
            return .success
        } catch {
            saveError = error.localizedDescription
            CrashLogger.debugLog("[NewEditViewModel] save error: \(error)")
            return .saveFailed
        }
    }

    private func update(_ todo: Todo, input: SaveInput) async -> SaveValidation {
        let window: TodoDetailsWindow? = scheduleLocked
            ? nil
            : TodoDetailsWindow(
                start: input.window.windowStart,
                end: input.window.windowEnd,
                precision: input.window.precision,
                dueAt: input.window.dueAt,
                today: todayCivil
            )
        guard let mutation = store.updateTodoDetails(
            todo.id,
            title: input.title,
            memo: input.memo,
            window: window,
            subject: TodoDetailsSubject(kind: input.subjectKind, memberId: input.memberIds.first)
        ) else {
            saveError = store.lastError
            return .saveFailed
        }
        await mutation.value
        if let error = store.lastError {
            saveError = error
            return .saveFailed
        }
        return .success
    }
}
