import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Upgrade Emulator Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryGuideUpgradeIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideUpgradeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("approveGuideUpgrade finalizes the subscription and the authoritative listener")
    @MainActor
    func approvedGuideUpgradeReachesAuthoritativeListener() async throws {
        // A civil birth date: windows come from the date the device shows (ADR 0002), so an instant
        // would land on a different day in each host time zone.
        let birthDate = try #require(Date.fromISODateString("2024-01-01"))
        let fixture = try await AuthenticatedFamilyFixture.make(
            prefix: "guide-upgrade", includeChild: true, childBirthDate: birthDate
        )
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-upgrade-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeUpgradeGuideDefinition(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let repo = makeUpgradeRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: birthDate,
            actorMemberId: parentId
        )
        try await drainUpgradeOperations(repo: repo, familyId: familyId)

        try await GuideDocumentFixture.write(guideId: guideId, fields: upgradeGuideDocumentV2(guideId: guideId))
        let support = try ProjectionFixtureSupport(familyId: familyId)
        try await support.merge("guideSubscriptions", subscriptionId, [
            "pending_upgrade_to": 2,
            "pending_upgrade_hash": "v2"
        ])
        let completedAt = Date(timeIntervalSince1970: 1_759_996_800)
        try await support.merge("todos", todoIds[1], [
            "status": TodoStatus.done.rawValue,
            "completed_at": Timestamp(date: completedAt),
            "completed_by": parentId
        ])
        try await support.merge("todos", todoIds[2], [
            "shift_intent": [
                "kind": "pinned",
                "start": "2025-02-01",
                "end": "2025-02-08",
                "precision": Precision.week.rawValue
            ],
            "window_start": "2025-02-01",
            "window_end": "2025-02-08"
        ])

        let record = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        #expect(record.pendingUpgradeTo == 2)
        let beforeApproval = try await repo.fetchTodos(familyId: familyId)
        let movedBefore = try #require(beforeApproval.first { $0.id == todoIds[0] })
        #expect(movedBefore.windowStart == "2024-01-08")
        #expect(movedBefore.windowEnd == "2024-01-14")
        let doneBefore = try #require(beforeApproval.first { $0.id == todoIds[1] })
        let pinnedBefore = try #require(beforeApproval.first { $0.id == todoIds[2] })

        let listener = TodoSnapshotBox()
        let handle = repo.listenToTodos(familyId: familyId) { listener.replace(with: $0) }
        defer { handle?.cancel() }
        try await waitForSnapshot(listener) { $0.count == 3 }

        try await repo.approveGuideUpgrade(familyId: familyId, guide: record, toVersion: 2)

        try await waitForSnapshot(listener) { snapshot in
            snapshot.contains { $0.id == todoIds[0] && $0.guideVersion == 2 }
        }

        let subscription = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(subscription["guide_version"] as? Int == 2)
        #expect(subscription["pending_upgrade_to"] is NSNull)
        #expect(subscription["pending_upgrade_hash"] is NSNull)
        #expect(subscription["active"] as? Bool == true)
        let generation = try #require(subscription["active_generation"] as? [String: Any])
        #expect(generation["operation_id"] as? String != nil)
        #expect(try await persistedOperationTypes(familyId: familyId, subscriptionId: subscriptionId)
            .contains("guideUpgrade"))

        let refreshed = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        #expect(refreshed.pendingUpgradeTo == nil)
        #expect(refreshed.guideVersion == 2)

        let snapshot = listener.latest
        let moved = try #require(snapshot.first { $0.id == todoIds[0] })
        #expect(moved.guideVersion == 2)
        #expect(moved.windowStart == "2024-01-11")
        #expect(moved.windowEnd == "2024-01-17")
        #expect(moved.subjectMemberIdOverride == childId)
        let doneRow = try #require(snapshot.first { $0.id == todoIds[1] })
        #expect(doneRow.guideVersion == 1)
        #expect(doneRow.status == .done)
        #expect(doneRow.completedAt == completedAt)
        #expect(doneRow.windowStart == doneBefore.windowStart)
        #expect(doneRow.windowEnd == doneBefore.windowEnd)
        #expect(doneRow.subjectMemberIdOverride == childId)
        let pinned = try #require(snapshot.first { $0.id == todoIds[2] })
        #expect(pinned.guideVersion == 1)
        #expect(pinned.windowStart == pinnedBefore.windowStart)
        #expect(pinned.windowEnd == pinnedBefore.windowEnd)
        #expect(pinned.shiftIntent == .pinned(start: "2025-02-01", end: "2025-02-08", precision: .week))
        #expect(pinned.subjectMemberIdOverride == childId)

        try? await GuideDocumentFixture.delete(guideId: guideId)
    }
    @Test("approved v2 projection is readable, ordered, and carries the approved subscription state")
    @MainActor func approvedGuideUpgradeProjectionIsReadable() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-projection", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-projection-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let subscriptionId = "\(guideId)__\(childId)"
        let operationId = "upgrade-\(UUID().uuidString)"
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let anchorRef: [String: Any] = ["kind": AnchorKind.birthDate.rawValue, "owner_member_id": childId]

        try await support.patch("guideSubscriptions", subscriptionId, [
            "guide_id": guideId, "guide_document_id": guideId,
            "subject_kind": SubjectKind.member.rawValue, "subject_member_id": childId,
            "anchor_ref": anchorRef,
            "guide_version": 2, "pending_upgrade_to": NSNull(),
            "active_generation": ["operation_id": operationId, "version": 2],
            "active": true, "unsubscribed_at": NSNull(),
            "subscribed_at": Timestamp(date: Date()), "created_at": Timestamp(date: Date()),
            "updated_at": Timestamp(date: Date())
        ])
        for (id, start, end) in [
            ("upgraded-todo", "2026-01-11", "2026-01-18"),
            ("z-tie", "2026-02-01", "2026-02-08"),
            ("a-tie", "2026-02-01", "2026-02-08"),
            ("later", "2026-03-01", "2026-03-08")
        ] {
            try await support.patch("todos", id, [
                "guide_id": guideId, "source_guide_id": guideId,
                "source_guide_item_id": id, "subscription_id": subscriptionId,
                "guide_version": 2, "title": id,
                "subject_kind": SubjectKind.member.rawValue, "subject_member_id": childId,
                "anchor_ref": anchorRef,
                "sort_order": id == "upgraded-todo" ? 5 : 99,
                "window_start": start, "window_end": end,
                "precision": Precision.week.rawValue, "status": TodoStatus.pending.rawValue,
                "task_type": TaskType.preEventCountdown.rawValue,
                "shift_intent": ["kind": "pinned", "start": start, "end": end,
                                 "precision": Precision.week.rawValue],
                "created_at": Timestamp(date: Date()), "updated_at": Timestamp(date: Date()),
                "updated_by": parentId
            ])
        }

        let repo = makeUpgradeRepository()
        let todos = try await repo.fetchTodos(familyId: familyId)
        #expect(todos.map(\.id) == ["upgraded-todo", "a-tie", "z-tie", "later"])
        #expect(todos.map(\.windowStart) == ["2026-01-11", "2026-02-01", "2026-02-01", "2026-03-01"])
        let upgraded = try #require(todos.first { $0.id == "upgraded-todo" })
        #expect(upgraded.guideVersion == 2)
        #expect(upgraded.subscriptionId == subscriptionId)
        #expect(upgraded.sortOrder == 5)
        #expect(upgraded.subjectMemberIdOverride == childId)

        let record = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        #expect(record.guideVersion == 2)
        #expect(record.pendingUpgradeTo == nil)
        #expect(record.subscriptions.first?.id == subscriptionId)
    }
}

@MainActor
private final class TodoSnapshotBox {
    private(set) var latest: [Todo] = []

    func replace(with todos: [Todo]) {
        latest = todos
    }
}

@MainActor
private func waitForSnapshot(
    _ box: TodoSnapshotBox,
    matching predicate: ([Todo]) -> Bool
) async throws {
    let deadline = Date().addingTimeInterval(75)
    while Date() < deadline {
        if predicate(box.latest) { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideUpgradeTimeout()
}
