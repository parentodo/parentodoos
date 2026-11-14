import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Upgrade Emulator Integration", .serialized, .tags(.integration))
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
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-upgrade", includeChild: true)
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
            anchorDate: Date(timeIntervalSince1970: 1_704_067_200),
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

        let refreshed = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        #expect(refreshed.pendingUpgradeTo == nil)
        #expect(refreshed.guideVersion == 2)

        let snapshot = listener.latest
        let moved = try #require(snapshot.first { $0.id == todoIds[0] })
        #expect(moved.guideVersion == 2)
        #expect(moved.windowStart == "2024-01-11")
        #expect(moved.windowEnd == "2024-01-18")
        #expect(moved.subjectMemberIdOverride == childId)
        let doneRow = try #require(snapshot.first { $0.id == todoIds[1] })
        #expect(doneRow.guideVersion == 1)
        #expect(doneRow.status == .done)
        #expect(doneRow.completedAt == completedAt)
        #expect(doneRow.windowStart == "2024-01-15")
        #expect(doneRow.windowEnd == "2024-01-22")
        #expect(doneRow.subjectMemberIdOverride == childId)
        let pinned = try #require(snapshot.first { $0.id == todoIds[2] })
        #expect(pinned.guideVersion == 1)
        #expect(pinned.windowStart == "2025-02-01")
        #expect(pinned.windowEnd == "2025-02-08")
        #expect(pinned.shiftIntent == .pinned(start: "2025-02-01", end: "2025-02-08", precision: .week))
        #expect(pinned.subjectMemberIdOverride == childId)

        try await repo.approveGuideUpgrade(familyId: familyId, guide: refreshed, toVersion: 2)

        let retried = try await familyRef.collection("todos").getDocuments(source: .server).documents
        #expect(Set(retried.map(\.documentID)) == Set(todoIds))
        let retriedSubscription = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(retriedSubscription["guide_version"] as? Int == 2)

        try? await GuideDocumentFixture.delete(guideId: guideId)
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
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
        if predicate(box.latest) { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideUpgradeTimeout()
}
