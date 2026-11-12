import Foundation
import Observation

enum TodoEditValidationError: LocalizedError, Equatable {
    case emptyTitle
    case titleTooLong

    var errorDescription: String? {
        switch self {
        case .emptyTitle:
            return "Enter a Todo title before saving."
        case .titleTooLong:
            return "Keep the Todo title to 200 characters or fewer."
        }
    }
}

@Observable @MainActor
final class TodoEditViewModel {
    /// Mirrors the create-path limit in `TodoCreateMutationValidator`.
    static let maxTitleLength = 200

    let todo: Todo
    let store: FamilyDataStore

    var title: String
    var memo: String
    var errorMessage: String?
    var isSaving = false
    var isDismissed = false

    init(todo: Todo, store: FamilyDataStore) {
        self.todo = todo
        self.store = store
        title = todo.title
        memo = todo.memo ?? ""
    }

    static func validatedFields(title: String, memo: String) throws -> (title: String, memo: String?) {
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { throw TodoEditValidationError.emptyTitle }
        guard trimmedTitle.count <= maxTitleLength else { throw TodoEditValidationError.titleTooLong }
        let trimmedMemo = memo.trimmingCharacters(in: .whitespacesAndNewlines)
        return (trimmedTitle, trimmedMemo.isEmpty ? nil : trimmedMemo)
    }

    var isSaveDisabled: Bool {
        isSaving || title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func save() async {
        guard !isSaving else { return }
        let fields: (title: String, memo: String?)
        do {
            fields = try Self.validatedFields(title: title, memo: memo)
        } catch {
            errorMessage = error.localizedDescription
            return
        }

        errorMessage = nil
        isSaving = true
        defer { isSaving = false }

        guard let mutation = store.updateTodoDetails(todo.id, title: fields.title, memo: fields.memo) else {
            errorMessage = store.lastError
            return
        }
        await mutation.value
        if let lastError = store.lastError {
            errorMessage = lastError
        } else {
            isDismissed = true
        }
    }
}
