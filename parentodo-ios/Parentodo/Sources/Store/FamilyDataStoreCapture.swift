import Foundation

extension FamilyDataStore: FuzzyTodoCapturing {
    func prepareForSiriCapture() async {
        guard familyId == nil, let uid = authUid() else { return }
        await loadIfNeeded(uid: uid)
    }

    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        try await createCustomTodos(request: request)
    }
}
