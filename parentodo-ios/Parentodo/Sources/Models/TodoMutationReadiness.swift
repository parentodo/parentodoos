import Foundation

enum TodoMutationReadiness: Equatable, Sendable {
    case ready
    case saving
    case unavailable

    var isReady: Bool { self == .ready }
    var isSaving: Bool { self == .saving }
}

extension FamilyDataStore {
    static let todoUnavailableMessage = "The selected Todo is no longer available."

    func mutationReadiness(for todoId: String) -> TodoMutationReadiness {
        guard familyId != nil, todos.contains(where: { $0.id == todoId }) else { return .unavailable }
        let hasGuideProjection = mutationOperations.contains { operation in
            operation.projectsGuideTodos
                && operation.guideCreatePayload?.todoCreates.contains(where: { $0.id == todoId }) == true
        }
        guard hasGuideProjection else { return .ready }
        let hasCommittedRevision = authoritativeTodos.contains {
            $0.id == todoId && $0.updatedAt != nil
        }
        return hasCommittedRevision ? .ready : .saving
    }

    func requireMutationReadiness(for todoIds: [String]) -> Bool {
        let readiness = todoIds.map { mutationReadiness(for: $0) }
        if readiness.contains(.saving) {
            lastError = "This Todo is still saving. Please wait until it has been saved."
            return false
        }
        if readiness.contains(.unavailable) {
            lastError = Self.todoUnavailableMessage
            return false
        }
        return true
    }
}
