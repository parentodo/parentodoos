import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

/// Characterises issue #108 at 07fa0805: a queued Todo create that Firestore Rules deny during the drain.
/// The client classifies the raw PERMISSION_DENIED as `.network`, so the op stays queued, retries on every
/// drain and blocks every op behind it. The fix for #108 flips these assertions.
@Suite("Issue #108: Rules-denied create in the drain", .serialized, .tags(.integration))
struct CustomTodoRulesDeniedDrainEmulatorTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw RulesDeniedDrainSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("issue #108: a Rules-denied custom todo create stays queued as network and blocks the op behind it")
    @MainActor func rulesDeniedCreateRetriesAndBlocksTheQueue() async throws {
        let family = try await AuthenticatedFamilyFixture.make(prefix: "integ-rules-denied-drain")
        defer { family.signOut() }
        let familyId = family.familyId
        let fixture = try ProjectionFixtureSupport(familyId: familyId)
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)

        // The client accepts a receipt that expires after its pinned drain clock; Rules compare
        // expires_at with request.time, so a receipt that expired in 2023 is the denial.
        let drainNow = Date(timeIntervalSince1970: 1_700_000_000)
        let expiredAt = Date(timeIntervalSince1970: 1_700_000_100)
        let liveUntil = Date(timeIntervalSince1970: 4_102_444_800)
        let retryDelays = RetryDelayRecorder()
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { family.uid }
        repo.operationDrainClock = { drainNow }
        repo.operationDrainRetryWait = { delay in
            retryDelays.delays.append(delay)
            throw CancellationError()
        }

        let denied = customTodoOperation("operation-a-denied", title: "Denied", family: family, createdAt: 1_700_000_000)
        let behind = customTodoOperation("operation-b-behind", title: "Behind", family: family, createdAt: 1_700_000_100)
        let deniedTodoId = CustomTodoDocumentBuilder.todoId(operationId: denied.id, subjectMemberId: nil)
        let behindTodoId = CustomTodoDocumentBuilder.todoId(operationId: behind.id, subjectMemberId: nil)
        try await fixture.patch("customTodoReceipts", deniedTodoId, receiptFields(family, expiresAt: expiredAt))
        try await fixture.patch("customTodoReceipts", behindTodoId, receiptFields(family, expiresAt: liveUntil))
        try await familyRef.collection("operations").document(denied.id)
            .setData(TodoRepository.operationDocumentData(denied))
        try await familyRef.collection("operations").document(behind.id)
            .setData(TodoRepository.operationDocumentData(behind))

        let drains = 3
        for attempt in 1...drains {
            await repo.drainOperations(familyId: familyId)

            let deniedData = try await fixture.read("operations", denied.id)
            #expect(deniedData["state"] as? String == TodoMutationState.queued.rawValue, "drain \(attempt)")
            #expect(deniedData["last_error_code"] as? String == TodoMutationErrorCode.network.rawValue, "drain \(attempt)")
            #expect(deniedData["attempt_count"] as? Int == attempt, "drain \(attempt)")
            let behindData = try await fixture.read("operations", behind.id)
            #expect(behindData["state"] as? String == TodoMutationState.queued.rawValue, "drain \(attempt)")
            #expect(behindData["attempt_count"] as? Int == 0, "drain \(attempt)")
            #expect(try await fixture.documentIDs("todos").isEmpty, "drain \(attempt)")
        }
        #expect(retryDelays.delays == [.seconds(1), .seconds(2), .seconds(4)])

        // The same todo document written outside the drain proves the refusal is Rules PERMISSION_DENIED.
        let deniedPayload = try #require(denied.customTodoCreatePayload)
        let plan = try #require(CustomTodoDocumentBuilder.plans(
            operationId: denied.id, payload: deniedPayload, window: dayWindow
        ).first)
        var directWriteError: NSError?
        do {
            try await familyRef.collection("todos").document(deniedTodoId)
                .setData(TodoRepository.customTodoDocumentData(plan, actorMemberId: family.parentMemberId))
        } catch {
            directWriteError = error as NSError
        }
        #expect(directWriteError?.domain == FirestoreErrorDomain)
        #expect(directWriteError?.code == FirestoreErrorCode.permissionDenied.rawValue)

        // Control: with the receipt live again, the same two ops drain, so only the denial blocked them.
        try await fixture.merge("customTodoReceipts", deniedTodoId, ["expires_at": Timestamp(date: liveUntil)])
        await repo.drainOperations(familyId: familyId)
        #expect(try await fixture.read("operations", denied.id)["state"] as? String == TodoMutationState.acknowledged.rawValue)
        #expect(try await fixture.read("operations", behind.id)["state"] as? String == TodoMutationState.acknowledged.rawValue)
        #expect(Set(try await fixture.documentIDs("todos")) == [deniedTodoId, behindTodoId])
    }

    @Test("issue #108: an op doc that Rules deny shows in the cache, then is silently reverted")
    @MainActor func rulesDeniedOperationDocumentIsRevertedFromTheCache() async throws {
        let family = try await AuthenticatedFamilyFixture.make(prefix: "integ-rules-denied-opdoc")
        defer { family.signOut() }
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { family.uid }
        // Rules require actor_uid == request.auth.uid; the client's persistence check does not.
        let foreign = TodoMutationOperation(
            id: "operation-foreign-actor",
            familyId: family.familyId,
            actorUID: "not-\(family.uid)",
            payload: .customTodoCreate(customTodoPayload(title: "Foreign", family: family)),
            createdAt: Date(timeIntervalSince1970: 1_700_000_000)
        )

        try repo.enqueue(foreign)
        let beforeAck = try await repo.loadOperations(familyId: family.familyId)
        #expect(beforeAck.map(\.id) == [foreign.id])

        try? await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            UserRepository.firestoreDB.waitForPendingWrites { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
        let afterAck = try await repo.loadOperations(familyId: family.familyId)
        #expect(afterAck.isEmpty)
        let server = try await UserRepository.firestoreDB.collection("family").document(family.familyId)
            .collection("operations").document(foreign.id).getDocument(source: .server)
        #expect(!server.exists)
    }

    private var dayWindow: CustomTodoResolvedWindow {
        CustomTodoResolvedWindow(windowStart: "2026-12-01", windowEnd: "2026-12-01", precision: .day, dueAt: nil)
    }

    @MainActor private func customTodoPayload(title: String, family: AuthenticatedFamilyFixture) -> TodoCustomTodoCreatePayload {
        TodoCustomTodoCreatePayload(
            title: title,
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: "2026-12-01",
            windowEnd: "2026-12-01",
            precision: .day,
            dueAt: nil,
            actorMemberId: family.parentMemberId
        )
    }

    @MainActor private func customTodoOperation(
        _ id: String, title: String, family: AuthenticatedFamilyFixture, createdAt: TimeInterval
    ) -> TodoMutationOperation {
        TodoMutationOperation(
            id: id,
            familyId: family.familyId,
            actorUID: family.uid,
            payload: .customTodoCreate(customTodoPayload(title: title, family: family)),
            createdAt: Date(timeIntervalSince1970: createdAt)
        )
    }

    @MainActor private func receiptFields(_ family: AuthenticatedFamilyFixture, expiresAt: Date) -> [String: Any] {
        [
            "actor_member_id": family.parentMemberId,
            "subject_kind": SubjectKind.family.rawValue,
            "subject_member_id": NSNull(),
            "window_start": "2026-12-01",
            "window_end": "2026-12-01",
            "precision": Precision.day.rawValue,
            "due_at": NSNull(),
            "created_at": Timestamp(date: Date(timeIntervalSince1970: 1_699_999_000)),
            "expires_at": Timestamp(date: expiresAt)
        ]
    }
}

@MainActor
private final class RetryDelayRecorder {
    var delays: [Duration] = []
}

private struct RulesDeniedDrainSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
