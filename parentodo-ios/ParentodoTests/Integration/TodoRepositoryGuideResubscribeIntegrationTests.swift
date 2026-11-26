import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Resubscribe Emulator Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryGuideResubscribeEmulatorIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideResubscribeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("unsubscribe keeps Todos and completion history, and resubscribe restores one subscription")
    @MainActor
    func unsubscribeThenResubscribePreservesTodoHistory() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-roundtrip", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-roundtrip-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeResubscribeGuide(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let repo = makeGuideLifecycleRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainGuideOperations(repo: repo, familyId: familyId)

        let support = try ProjectionFixtureSupport(familyId: familyId)
        let completedAt = Date(timeIntervalSince1970: 1_759_996_800)
        try await support.merge("todos", todoIds[0], [
            "status": TodoStatus.done.rawValue,
            "completed_at": Timestamp(date: completedAt),
            "completed_by": parentId,
            "updated_at": Timestamp(date: Date())
        ])

        let record = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        try await repo.unsubscribeGuide(familyId: familyId, guide: record)

        let unsubscribed = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(unsubscribed["unsubscribed_at"] is Timestamp)
        #expect(unsubscribed["active"] as? Bool == false)
        #expect(unsubscribed["guide_version"] as? Int == 1)
        #expect(try await persistedOperationTypes(familyId: familyId, subscriptionId: subscriptionId)
            .contains("guideUnsubscribe"))

        let retained = try await familyRef.collection("todos")
            .getDocuments(source: .server).documents
        #expect(Set(retained.map(\.documentID)) == Set(todoIds))
        let doneRow = try #require(retained.first { $0.documentID == todoIds[0] }?.data())
        #expect(doneRow["status"] as? String == TodoStatus.done.rawValue)
        #expect((doneRow["completed_at"] as? Timestamp)?.dateValue() == completedAt)
        let pendingRow = try #require(retained.first { $0.documentID == todoIds[1] }?.data())
        #expect(pendingRow["status"] as? String == TodoStatus.pending.rawValue)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainGuideOperations(repo: repo, familyId: familyId)

        let resubscribed = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(resubscribed["unsubscribed_at"] is NSNull)
        #expect(resubscribed["active"] as? Bool == true)
        #expect(resubscribed["guide_version"] as? Int == 1)
        let subscriptions = try await familyRef.collection("guideSubscriptions")
            .getDocuments(source: .server).documents
        #expect(subscriptions.map(\.documentID) == [subscriptionId])
        let afterResubscribe = try await familyRef.collection("todos")
            .getDocuments(source: .server).documents
        #expect(Set(afterResubscribe.map(\.documentID)) == Set(todoIds))
        let restoredDone = try #require(afterResubscribe.first { $0.documentID == todoIds[0] }?.data())
        #expect(restoredDone["status"] as? String == TodoStatus.done.rawValue)
        #expect((restoredDone["completed_at"] as? Timestamp)?.dateValue() == completedAt)
        #expect(restoredDone["completed_by"] as? String == parentId)
        let restoredPending = try #require(afterResubscribe.first { $0.documentID == todoIds[1] }?.data())
        #expect(restoredPending["status"] as? String == TodoStatus.pending.rawValue)
    }

    @Test("resubscribing a v2 Guide backfills only the missing Todo at that version")
    @MainActor
    func resubscribingUpgradedGuideBackfillsMissingTodo() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-resub-v2", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-resub-v2-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeResubscribeGuide(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let repo = makeGuideLifecycleRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainGuideOperations(repo: repo, familyId: familyId)

        let support = try ProjectionFixtureSupport(familyId: familyId)
        try await support.merge("guideSubscriptions", subscriptionId, [
            "guide_version": 2,
            "updated_at": Timestamp(date: Date())
        ])
        let record = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        try await repo.unsubscribeGuide(familyId: familyId, guide: record)
        try await support.delete("todos", todoIds[1])

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainGuideOperations(repo: repo, familyId: familyId)

        let resubscribed = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(resubscribed["unsubscribed_at"] is NSNull)
        #expect(resubscribed["guide_version"] as? Int == 2)
        let kept = try #require(try await familyRef.collection("todos")
            .document(todoIds[0]).getDocument(source: .server).data())
        #expect(kept["guide_version"] as? Int == 1)
        let backfilled = try #require(try await familyRef.collection("todos")
            .document(todoIds[1]).getDocument(source: .server).data())
        #expect(backfilled["source_guide_item_id"] as? String == "item-2")
        #expect(backfilled["guide_version"] as? Int == 2)
        #expect(backfilled["status"] as? String == TodoStatus.pending.rawValue)
    }

    @Test("a late snapshot does not re-expose the unsubscribed subscription row")
    @MainActor
    func lateSnapshotKeepsUnsubscribedTodosHidden() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-late-snapshot", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-late-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeResubscribeGuide(id: guideId)
        let todoIds = guide.items.map { "\(guideId)__\(childId)__\($0.id)" }
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let repo = makeGuideLifecycleRepository()
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let markerId = "marker-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        try await support.patch("todos", markerId, customTodoFields(title: "Marker"))

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainGuideOperations(repo: repo, familyId: familyId)

        let store = FamilyDataStore(todoRepo: makeGuideLifecycleRepository())
        await store.loadIfNeeded(uid: fixture.uid)
        let loadedRecord = try await waitForGuideRecord(in: store, guideId: guideId)
        try await waitForTodos(in: store, step: "initial guide and marker rows") {
            Set($0.map(\.id)) == Set(todoIds + [markerId])
        }
        try await store.unsubscribeGuide(loadedRecord)
        #expect(store.activeGuides.first { $0.id == guideId }?.unsubscribedAt != nil)
        #expect(!store.activeGuides.contains { $0.id == guideId && $0.unsubscribedAt == nil })

        try await support.merge("todos", markerId, ["title": "Marker after unsubscribe"])
        try await support.merge("guideSubscriptions", guideId + "__" + childId, [
            "updated_at": Timestamp(date: Date())
        ])
        try await waitForTodos(in: store, step: "late snapshot with the renamed marker") {
            $0.first?.title == "Marker after unsubscribe"
        }
        #expect(store.activeGuides.first { $0.id == guideId }?.unsubscribedAt != nil)

        let lateStore = FamilyDataStore(todoRepo: makeGuideLifecycleRepository())
        await lateStore.loadIfNeeded(uid: fixture.uid)
        _ = try await waitForGuideRecord(in: lateStore, guideId: guideId)
        try await waitForTodos(in: lateStore, step: "late initial snapshot with the renamed marker") {
            $0.first?.title == "Marker after unsubscribe"
        }
        #expect(lateStore.activeGuides.first { $0.id == guideId }?.unsubscribedAt != nil)

        let serverRows = try await familyRef.collection("todos")
            .getDocuments(source: .server).documents
        #expect(Set(serverRows.map(\.documentID)) == Set(todoIds + [markerId]))
    }
}

/// The fixtures anchor on 2024-01-01, so the drain is sent on that day: SR-029 drops items
/// whose window ended before the send day.
@MainActor
private func makeGuideLifecycleRepository() -> TodoRepository {
    let repository = TodoRepository(lifecycleAPI: TodoLifecycleAPIClientRepository(clock: .device))
    repository.operationDrainClock = { Date(timeIntervalSince1970: 1_704_067_200) }
    return repository
}

private func makeResubscribeGuide(id: String) -> Guide {
    Guide(
        id: id,
        anchorType: .birthDate,
        schoolSystem: nil,
        title: "Resubscribe guide",
        subtitle: "Integration",
        icon: "calendar",
        items: [
            GuideItem(
                id: "item-1",
                title: "Completed milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 1),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 1,
                taskType: nil
            ),
            GuideItem(
                id: "item-2",
                title: "Pending milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 14),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 2,
                taskType: nil
            )
        ]
    )
}

@MainActor
private func waitForGuideRecord(in store: FamilyDataStore, guideId: String) async throws -> GuideRecord {
    let deadline = Date().addingTimeInterval(75)
    while Date() < deadline {
        if let record = store.activeGuides.first(where: { $0.id == guideId }) { return record }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideResubscribeTimeout()
}

@MainActor
private func waitForTodos(in store: FamilyDataStore, step: String, where predicate: ([Todo]) -> Bool) async throws {
    let deadline = Date().addingTimeInterval(150)
    while Date() < deadline {
        if predicate(store.todos) { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideResubscribeTimeout(step: step, observed: store.todos.map(\.id).sorted())
}

private func customTodoFields(title: String) -> [String: Any] {
    [
        "title": title,
        "subject_kind": SubjectKind.family.rawValue,
        "subject_member_id": NSNull(),
        "guide_id": NSNull(),
        "source_guide_id": NSNull(),
        "source_guide_item_id": NSNull(),
        "subscription_id": NSNull(),
        "guide_version": NSNull(),
        "anchor_ref": NSNull(),
        "anchor_offset": NSNull(),
        "schedule_rule": NSNull(),
        "shift_intent": ["kind": "none"],
        "sort_order": 1,
        "window_start": "2026-11-01",
        "window_end": "2026-11-07",
        "precision": Precision.week.rawValue,
        "status": TodoStatus.pending.rawValue,
        "memo": NSNull(),
        "completed_at": NSNull(),
        "completed_by": NSNull(),
        "archived_at": NSNull(),
        "archived_by": NSNull(),
        "deleted_at": NSNull(),
        "pending_purge_at": NSNull(),
        "previous_status": NSNull(),
        "task_type": NSNull(),
        "created_at": Timestamp(date: Date()),
        "updated_at": Timestamp(date: Date()),
        "updated_by": NSNull()
    ]
}

// createFromGuide starts a detached drain, so an explicit drain can lose the
// lock race and return with the operation still queued.
@MainActor
private func drainGuideOperations(repo: TodoRepository, familyId: String) async throws {
    let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
    let deadline = Date().addingTimeInterval(150)
    while Date() < deadline {
        await repo.drainOperations(familyId: familyId)
        let queued = try await familyRef.collection("operations")
            .getDocuments(source: .server).documents
            .contains { $0.data()["state"] as? String == TodoMutationState.queued.rawValue }
        if !queued { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideResubscribeTimeout()
}

private struct GuideResubscribeTimeout: Error, CustomStringConvertible {
    let step: String
    let observed: [String]?

    init(step: String = "guide operation drain", observed: [String]? = nil) {
        self.step = step
        self.observed = observed
    }

    var description: String {
        "Guide resubscribe timed out waiting for \(step); observed Todos: \(observed ?? [])"
    }
}

private struct GuideResubscribeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide resubscribe integration tests"
}
