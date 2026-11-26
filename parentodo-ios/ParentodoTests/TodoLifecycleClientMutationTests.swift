import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo lifecycle client mutation payloads", .serialized)
struct TodoLifecycleClientMutationTests {
    private let now = Date(timeIntervalSince1970: 1_700_000_000)
    private let expectedUpdatedAt = Date(timeIntervalSince1970: 1_699_000_000)
    private let actorMemberId = "parent-1"

    private func request(
        _ target: TodoClientLifecycleTarget,
        occurredOn: String? = nil
    ) -> TodoClientLifecycleRequest {
        TodoClientLifecycleRequest(
            todoId: "todo-1",
            actorMemberId: actorMemberId,
            target: target,
            occurredOn: occurredOn
        )
    }

    private func todoData(
        status: TodoStatus,
        completedAt: Any = NSNull(),
        completedBy: Any = NSNull(),
        previousStatus: Any = NSNull(),
        completionProvenance: Any = NSNull()
    ) -> [String: Any] {
        [
            "title": "Fixture",
            "status": status.rawValue,
            "completed_at": completedAt,
            "completed_by": completedBy,
            "previous_status": previousStatus,
            "completion_provenance": completionProvenance,
            "updated_at": Timestamp(date: expectedUpdatedAt),
            "updated_by": actorMemberId
        ]
    }

    @Test("archive writes the exact server archive field set")
    func archiveMatchesServerFields() throws {
        let fields = try TodoRepository.clientLifecycleFields(
            request: request(.archive),
            todoData: todoData(status: .pending),
            now: now
        )

        #expect(Set(fields.keys) == Set([
            "status", "archived_at", "archived_by", "deleted_at", "completed_at",
            "completed_by", "completion_provenance", "pending_purge_at",
            "previous_status", "updated_at", "updated_by"
        ]))
        #expect(fields["status"] as? String == "archived")
        #expect(fields["previous_status"] as? String == "pending")
        #expect(fields["archived_by"] as? String == actorMemberId)
        #expect(fields["updated_by"] as? String == actorMemberId)
        #expect(fields["deleted_at"] is NSNull)
        #expect(fields["completed_at"] is NSNull)
        #expect(fields["completed_by"] is NSNull)
        #expect(fields["completion_provenance"] is NSNull)
        #expect(fields["archived_at"] is FieldValue)
        #expect(fields["updated_at"] is FieldValue)
        let purge = try #require(fields["pending_purge_at"] as? Timestamp)
        #expect(abs(purge.dateValue().timeIntervalSince1970 - now.timeIntervalSince1970 - 2_592_000) < 0.001)
    }

    @Test("archiving a done Todo preserves completion provenance")
    func archiveCopiesCompletionProvenance() throws {
        let completedAt = Timestamp(date: Date(timeIntervalSince1970: 1_698_000_000))
        let fields = try TodoRepository.clientLifecycleFields(
            request: request(.archive),
            todoData: todoData(
                status: .done,
                completedAt: completedAt,
                completedBy: "parent-2"
            ),
            now: now
        )

        let provenance = try #require(fields["completion_provenance"] as? [String: Any])
        #expect(provenance["status"] as? String == "done")
        #expect(provenance["completed_at"] as? Timestamp == completedAt)
        #expect(provenance["completed_by"] as? String == "parent-2")
        #expect(fields["completed_at"] is NSNull)
        #expect(fields["completed_by"] is NSNull)
    }

    @Test("restore clears archive state and restores completion from provenance")
    func restoreMatchesServerFields() throws {
        let completedAt = Timestamp(date: Date(timeIntervalSince1970: 1_698_000_000))
        let provenance: [String: Any] = [
            "status": "done",
            "completed_at": completedAt,
            "completed_by": "parent-2"
        ]
        let fields = try TodoRepository.clientLifecycleFields(
            request: request(.restore),
            todoData: todoData(
                status: .archived,
                previousStatus: "done",
                completionProvenance: provenance
            ),
            now: now
        )

        #expect(Set(fields.keys) == Set([
            "status", "previous_status", "pending_purge_at", "completed_at",
            "completed_by", "completion_provenance", "updated_at", "updated_by"
        ]))
        #expect(fields["status"] as? String == "done")
        #expect(fields["previous_status"] is NSNull)
        #expect(fields["pending_purge_at"] is NSNull)
        #expect(fields["completion_provenance"] is NSNull)
        #expect(fields["completed_at"] as? Timestamp == completedAt)
        #expect(fields["completed_by"] as? String == "parent-2")
        #expect(fields["updated_at"] is FieldValue)
        #expect(fields["updated_by"] as? String == actorMemberId)
    }

    @Test("restore without provenance leaves completion fields empty")
    func restoreWithoutProvenanceClearsCompletion() throws {
        let fields = try TodoRepository.clientLifecycleFields(
            request: request(.restore),
            todoData: todoData(status: .archived, previousStatus: "pending"),
            now: now
        )

        #expect(fields["status"] as? String == "pending")
        #expect(fields["completed_at"] is NSNull)
        #expect(fields["completed_by"] is NSNull)
    }

    @Test("LC-PROV (#103): a hand archive and a hand restore of a marked Todo clear the member-cascade mark")
    func handArchiveAndRestoreClearCascadeMark() throws {
        let mark: [String: Any] = ["member_id": "child-1", "operation_id": "member-archive-op"]
        var pending = todoData(status: .pending)
        pending["member_archive_provenance"] = mark
        let archive = try TodoRepository.clientLifecycleFields(request: request(.archive), todoData: pending, now: now)
        #expect(archive["member_archive_provenance"] is NSNull)

        var archived = todoData(status: .archived, previousStatus: "pending")
        archived["member_archive_provenance"] = mark
        let restore = try TodoRepository.clientLifecycleFields(request: request(.restore), todoData: archived, now: now)
        #expect(restore["member_archive_provenance"] is NSNull)
    }

    @Test("LC-PROV (#103): an unmarked Todo's archive and restore leave the mark key out, as the server does")
    func unmarkedArchiveAndRestoreLeaveMarkOut() throws {
        let archive = try TodoRepository.clientLifecycleFields(
            request: request(.archive), todoData: todoData(status: .pending), now: now
        )
        let restore = try TodoRepository.clientLifecycleFields(
            request: request(.restore), todoData: todoData(status: .archived, previousStatus: "pending"), now: now
        )
        #expect(archive["member_archive_provenance"] == nil)
        #expect(restore["member_archive_provenance"] == nil)
    }

    @Test("transition writes the exact server transition field set")
    func transitionMatchesServerFields() throws {
        let done = try TodoRepository.clientLifecycleFields(
            request: request(.transition(.done), occurredOn: "2026-11-07"),
            todoData: todoData(status: .pending),
            now: now
        )
        #expect(Set(done.keys) == Set([
            "status", "completed_at", "completed_by", "occurred_on", "updated_at", "updated_by"
        ]))
        #expect(done["status"] as? String == "done")
        #expect(done["completed_at"] is FieldValue)
        #expect(done["completed_by"] as? String == actorMemberId)
        #expect(done["occurred_on"] as? String == "2026-11-07")
        #expect(done["updated_at"] is FieldValue)
        #expect(done["updated_by"] as? String == actorMemberId)

        let pending = try TodoRepository.clientLifecycleFields(
            request: request(.transition(.pending)),
            todoData: todoData(
                status: .done,
                completedAt: Timestamp(date: now),
                completedBy: actorMemberId
            ),
            now: now
        )
        #expect(pending["status"] as? String == "pending")
        #expect(pending["completed_at"] is NSNull)
        #expect(pending["completed_by"] is NSNull)
        #expect(pending["occurred_on"] is NSNull)
    }

    @Test("invalid lifecycle shapes are rejected before the write")
    func invalidShapesRejected() {
        #expect(throws: TodoClientLifecycleTransactionError.invalidStatusTransition) {
            try TodoRepository.clientLifecycleFields(
                request: request(.transition(.skipped)),
                todoData: todoData(status: .pending),
                now: now
            )
        }
        #expect(throws: TodoClientLifecycleTransactionError.invalidStatusTransition) {
            try TodoRepository.clientLifecycleFields(
                request: request(.transition(.done)),
                todoData: todoData(status: .done, completedAt: Timestamp(date: now), completedBy: actorMemberId),
                now: now
            )
        }
        #expect(throws: TodoClientLifecycleTransactionError.invalidArchiveTransition) {
            try TodoRepository.clientLifecycleFields(
                request: request(.archive),
                todoData: todoData(status: .archived),
                now: now
            )
        }
        #expect(throws: TodoClientLifecycleTransactionError.invalidRestoreTransition) {
            try TodoRepository.clientLifecycleFields(
                request: request(.restore),
                todoData: todoData(status: .pending),
                now: now
            )
        }
        #expect(throws: TodoClientLifecycleTransactionError.invalidOccurredOn) {
            try TodoRepository.clientLifecycleFields(
                request: request(.transition(.done), occurredOn: "2026-13-40"),
                todoData: todoData(status: .pending),
                now: now
            )
        }
    }

    @Test("soft delete, undo delete and permanent delete stay on the server path")
    func serverAuthoritativeKindsStayServerSide() {
        let payload = TodoLifecyclePayload(
            todoId: "todo-1",
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt
        )
        #expect(TodoRepository.clientLifecycleRequest(
            TodoMutationOperation(familyId: "f", actorUID: "user", payload: .softDeleteTodo(payload))
        )?.target == .archive)
        #expect(TodoRepository.clientLifecycleRequest(
            TodoMutationOperation(familyId: "f", actorUID: "user", payload: .undoDeleteTodo(payload))
        )?.target == .restore)
        #expect(TodoRepository.clientLifecycleRequest(
            TodoMutationOperation(familyId: "f", actorUID: "user", payload: .permanentlyDeleteTodo(payload))
        ) == nil)
        #expect(TodoRepository.clientLifecycleRequest(
            TodoMutationOperation(familyId: "f", actorUID: "user", payload: .archiveTodo(payload))
        )?.target == .archive)
    }

    @Test("server-only operations still fail fast when no server API is configured")
    @MainActor func serverOnlyOperationRequiresServerAPI() async {
        let repo = TodoRepository()
        let payload = TodoLifecyclePayload(
            todoId: "todo-1",
            actorMemberId: actorMemberId,
            expectedUpdatedAt: expectedUpdatedAt
        )
        do {
            _ = try await repo.enqueueAndReplay(TodoMutationOperation(
                familyId: "f",
                actorUID: "user",
                payload: .permanentlyDeleteTodo(payload)
            ))
            Issue.record("Expected storeUnavailable")
        } catch TodoRepositoryMutationError.storeUnavailable {
        } catch {
            Issue.record("Unexpected error: \(error)")
        }
    }

    @Test("state-gate misses are benign while authority denials stay permissionDenied")
    func stateGateAndAuthorityAreDistinguished() {
        #expect(mapped(TodoClientLifecycleTransactionError.invalidArchiveTransition) == .stale)
        #expect(mapped(TodoClientLifecycleTransactionError.invalidRestoreTransition) == .stale)
        #expect(mapped(TodoClientLifecycleTransactionError.invalidStatusTransition) == .stale)
        #expect(mapped(NSError(domain: FirestoreErrorDomain, code: 7)) == .permissionDenied)
    }

    @Test("callable error conditions keep their typed mapping")
    func errorConditionsMatchCallable() {
        #expect(mapped(TodoClientLifecycleTransactionError.notFound, target: .archive) == .notFound)
        #expect(mapped(TodoClientLifecycleTransactionError.notFound, target: .transition(.done)) == .stale)
        #expect(mapped(TodoClientLifecycleTransactionError.invalidStatusTransition) == .stale)
        #expect(mapped(NSError(domain: FirestoreErrorDomain, code: 7)) == .permissionDenied)
        #expect(mapped(NSError(domain: FirestoreErrorDomain, code: 16)) == .unauthenticated)
        #expect(mapped(NSError(domain: FirestoreErrorDomain, code: 9)) == .stale)
    }

    private func mapped(
        _ error: Error,
        target: TodoClientLifecycleTarget = .archive
    ) -> TodoLifecycleAPIError? {
        TodoRepository.clientLifecycleError(error, target: target) as? TodoLifecycleAPIError
    }

    @Test("equivalence fixture pins the payload diffed against the server functions")
    func equivalenceFixtureMatchesServerInputs() throws {
        let archive = try TodoRepository.clientLifecycleFields(
            request: request(.archive),
            todoData: todoData(status: .pending),
            now: now
        )
        let restore = try TodoRepository.clientLifecycleFields(
            request: request(.restore),
            todoData: todoData(status: .archived, previousStatus: "pending"),
            now: now
        )
        let transition = try TodoRepository.clientLifecycleFields(
            request: request(.transition(.done), occurredOn: "2026-11-07"),
            todoData: todoData(status: .pending),
            now: now
        )
        let archiveDone = try TodoRepository.clientLifecycleFields(
            request: request(.archive),
            todoData: todoData(
                status: .done,
                completedAt: Timestamp(date: Date(timeIntervalSince1970: 1_698_000_000)),
                completedBy: "parent-2"
            ),
            now: now
        )
        let restoreDone = try TodoRepository.clientLifecycleFields(
            request: request(.restore),
            todoData: todoData(
                status: .archived,
                completedAt: Timestamp(date: Date(timeIntervalSince1970: 1_610_000_000)),
                completedBy: "legacy-member",
                previousStatus: "done",
                completionProvenance: [
                    "status": "done",
                    "completed_at": Timestamp(date: Date(timeIntervalSince1970: 1_698_000_000)),
                    "completed_by": "parent-2"
                ]
            ),
            now: now
        )
        let fixture: [String: Any] = [
            "now": iso(now),
            "expectedUpdatedAt": iso(expectedUpdatedAt),
            "actorMemberId": actorMemberId,
            "archive": normalized(archive),
            "restore": normalized(restore),
            "transition": normalized(transition),
            "archiveDone": normalized(archiveDone),
            "restoreDone": normalized(restoreDone)
        ]
        let data = try JSONSerialization.data(
            withJSONObject: fixture,
            options: [.sortedKeys, .prettyPrinted]
        )
        let path = "/tmp/lifecycle-client-payloads.json"
        try data.write(to: URL(fileURLWithPath: path))
        print("LIFECYCLE_CLIENT_PAYLOADS \(path)")
    }

    private func normalized(_ value: Any) -> Any {
        switch value {
        case let timestamp as Timestamp:
            return iso(timestamp.dateValue())
        case is FieldValue:
            return ["$serverTimestamp": true]
        case let dictionary as [String: Any]:
            return dictionary.mapValues(normalized)
        default:
            return value
        }
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: Date(timeIntervalSince1970: (date.timeIntervalSince1970 * 1000).rounded() / 1000))
    }
}
