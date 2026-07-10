import Foundation
import FirebaseFirestore

extension TodoRepository {
    /// Archive through the authenticated lifecycle API. The server owns the
    /// status transition and append-only activity write; no local Firestore
    /// mutation is performed.
    func softDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await archiveTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func archiveTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try validateActorMemberId(actorMemberId)
        let expected = try await lifecycleUpdatedAt(familyId: familyId, todoId: todoId)
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        _ = try await api.archiveTodo(familyId: familyId, todoId: todoId, expectedUpdatedAt: expected)
        markMutationPersistenceStartedForTesting()
    }

    func restoreTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try validateActorMemberId(actorMemberId)
        let expected = try await lifecycleUpdatedAt(familyId: familyId, todoId: todoId)
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        _ = try await api.restoreTodo(familyId: familyId, todoId: todoId, expectedUpdatedAt: expected)
        markMutationPersistenceStartedForTesting()
    }

    func undoDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try await restoreTodo(familyId: familyId, todoId: todoId, actorMemberId: actorMemberId)
    }

    func permanentlyDeleteTodo(familyId: String, todoId: String, actorMemberId: String) async throws {
        try validateActorMemberId(actorMemberId)
        let expected = try await lifecycleUpdatedAt(familyId: familyId, todoId: todoId)
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        _ = try await api.hardDeleteExpiredTodo(familyId: familyId, todoId: todoId, expectedUpdatedAt: expected)
        markMutationPersistenceStartedForTesting()
    }

    private func lifecycleUpdatedAt(familyId: String, todoId: String) async throws -> Date {
        let snapshot = try await db.collection("family").document(familyId)
            .collection("todos").document(todoId).getDocument(source: .server)
        guard let timestamp = snapshot.data()?["updated_at"] as? Timestamp else {
            throw TodoLifecycleAPIError.schema("Todo updated_at is missing")
        }
        return timestamp.dateValue()
    }
}
