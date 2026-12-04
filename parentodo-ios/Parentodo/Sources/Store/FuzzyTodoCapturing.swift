import Foundation

@MainActor
protocol FuzzyTodoCapturing: AnyObject {
    func prepareForSiriCapture() async
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws
    func captureCustomTodoReport(_ request: CustomTodoCreationRequest) async throws -> TodoMutationState
}

@MainActor
extension FuzzyTodoCapturing {
    /// A capture that only enqueues locally must not report a server save.
    func captureCustomTodoReport(
        _ request: CustomTodoCreationRequest
    ) async throws -> TodoMutationState {
        try await captureCustomTodo(request)
        return .queued
    }
}
