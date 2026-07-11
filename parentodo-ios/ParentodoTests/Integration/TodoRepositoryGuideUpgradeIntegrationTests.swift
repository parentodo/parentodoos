import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Upgrade Projection Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideUpgradeIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideUpgradeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("Guide upgrade projection is readable after server finalization (transport/live-JS owns mutation execution)")
    @MainActor func approvedGuideUpgradeProjectionIsReadable() async throws {
        let db = UserRepository.firestoreDB
        let familyId = "integ-guide-upgrade-\(UUID().uuidString.prefix(8))"
        let memberId = "child-\(UUID().uuidString.prefix(8))"
        let guideId = "guide-\(UUID().uuidString.prefix(8))"
        let subscriptionId = "\(guideId)__\(memberId)"
        let operationId = "upgrade-\(UUID().uuidString)"
        let familyRef = db.collection("family").document(familyId)

        try await familyRef.setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await familyRef.collection("members").document(memberId).setData([
            "name": "Ren",
            "role": MemberRole.child.rawValue,
            "gender": "Boy",
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_767_225_600)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await familyRef.collection("guideSubscriptions").document(subscriptionId).setData([
            "guide_id": guideId,
            "guide_document_id": guideId,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": memberId],
            "guide_version": 2,
            "pending_upgrade_to": NSNull(),
            "active_generation": ["operation_id": operationId, "version": 2],
            "subscribed_at": FieldValue.serverTimestamp(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await familyRef.collection("todos").document("upgraded-todo").setData([
            "guide_id": guideId,
            "source_guide_id": guideId,
            "source_guide_item_id": "restamp",
            "subscription_id": subscriptionId,
            "guide_version": 2,
            "title": "Upgraded Todo",
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": memberId],
            "sort_order": 5,
            "window_start": "2026-01-11",
            "window_end": "2026-01-18",
            "precision": Precision.week.rawValue,
            "status": TodoStatus.pending.rawValue,
            "task_type": TaskType.preEventCountdown.rawValue,
            "shift_intent": [
                "kind": "pinned",
                "start": "2026-01-11",
                "end": "2026-01-18",
                "precision": Precision.week.rawValue
            ],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": "parent-actor"
        ])
        try await familyRef.collection("activities").document("upgrade-activity").setData([
            "action": TodoActivityAction.guideUpgradeApplied.rawValue,
            "created_by": "parent-actor",
            "target_todo_ids": ["upgraded-todo"],
            "created_at": FieldValue.serverTimestamp()
        ])

        // Projection-only contract: callable transport/live-JS owns mutation execution and
        // server finalization; this suite seeds the resulting Firestore projection only.
        for (id, start, end) in [
            ("z-tie", "2026-02-01", "2026-02-08"),
            ("a-tie", "2026-02-01", "2026-02-08"),
            ("later", "2026-03-01", "2026-03-08")
        ] {
            try await familyRef.collection("todos").document(id).setData([
                "guide_id": guideId, "source_guide_id": guideId,
                "source_guide_item_id": id, "subscription_id": subscriptionId,
                "guide_version": 2, "title": id,
                "subject_kind": SubjectKind.member.rawValue, "subject_member_id": memberId,
                "anchor_ref": ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": memberId],
                "sort_order": 99, "window_start": start, "window_end": end,
                "precision": Precision.week.rawValue, "status": TodoStatus.pending.rawValue,
                "task_type": TaskType.preEventCountdown.rawValue,
                "shift_intent": ["kind": "pinned", "start": start, "end": end,
                                 "precision": Precision.week.rawValue],
                "created_at": FieldValue.serverTimestamp(), "updated_at": FieldValue.serverTimestamp(),
                "updated_by": "parent-actor"
            ])
        }
        let repo = TodoRepository()
        let todo = try #require(try await repo.fetchTodos(familyId: familyId).first)
        #expect(todo.id == "upgraded-todo")
        #expect(todo.guideId == guideId)
        #expect(todo.subscriptionId == subscriptionId)
        #expect(todo.guideVersion == 2)
        #expect(todo.windowStart == "2026-01-11")
        #expect(try await repo.fetchTodos(familyId: familyId).map(\.id) == [
            "upgraded-todo", "a-tie", "z-tie", "later"
        ])
        #expect(try await repo.fetchTodos(familyId: familyId).map(\.windowStart) == [
            "2026-01-11", "2026-02-01", "2026-02-01", "2026-03-01"
        ])
        #expect(todo.sortOrder == 5)
        try todo.persistenceContract.validatePersistence()

        let subscription = try #require(
            try await familyRef.collection("guideSubscriptions").document(subscriptionId).getDocument().data()
        )
        #expect(subscription["guide_version"] as? Int == 2)
        #expect(subscription["pending_upgrade_to"] is NSNull)
        let activeGeneration = try #require(subscription["active_generation"] as? [String: Any])
        #expect(activeGeneration["operation_id"] as? String == operationId)
    }
}

private struct GuideUpgradeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide upgrade integration tests"
}
