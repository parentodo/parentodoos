import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Upgrade Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideUpgradeIntegrationTests {
    private let anchorDate: Date
    private let currentGuide: Guide
    private let approvedGuide: Guide

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideUpgradeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
        anchorDate = try #require(Date.fromISODateString("2026-01-01"))
        currentGuide = Self.makeGuide(versionSuffix: "v1", restampDistance: 0, customDistance: 1, removed: true)
        approvedGuide = Self.makeGuide(versionSuffix: "v2", restampDistance: 10, customDistance: 20, removed: false)
    }

    @Test("approveGuideUpgrade migrates eligible rule todos from approved payload")
    @MainActor func approveGuideUpgradeMigratesEligibleRuleTodos() async throws {
        let repo = TodoRepository()
        TodoRepositoryGuideUpgradePayloadProvider.load = { _, version in version == 1 ? currentGuide : approvedGuide }
        defer { TodoRepositoryGuideUpgradePayloadProvider.load = { guideId, _ in GuideLoader.load(id: guideId) } }
        let fixture = try await seedMigrationFixture(repo: repo)

        try await repo.approveGuideUpgrade(familyId: fixture.familyId, guide: fixture.guideRecord, toVersion: 2)

        let subscriptionData = try #require(try await fixture.subscriptionRef.getDocument().data())
        #expect(subscriptionData["guide_version"] as? Int == 2)
        #expect(subscriptionData["pending_upgrade_to"] is NSNull)
        try await assertMigratedTodos(repo: repo, familyRef: fixture.familyRef)
        try await assertGuideUpgradeActivity(familyRef: fixture.familyRef, actorMemberId: fixture.memberId)
    }

    @MainActor
    private func seedMigrationFixture(repo: TodoRepository) async throws -> MigrationFixture {
        let familyId = "integ-guide-upgrade-\(UUID().uuidString.prefix(8))"
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        try await seedFamily(familyRef)
        let memberId = try await seedMember(familyRef)
        let subscriptionRef = familyRef.collection("guideSubscriptions").document("sub-\(UUID().uuidString.prefix(8))")
        let anchorRef = AnchorRef(memberId: memberId, kind: .birthDate)
        try await seedSubscription(repo: repo, subscriptionRef: subscriptionRef, memberId: memberId, anchorRef: anchorRef)
        try await seedTodos(repo: repo, familyRef: familyRef, subscriptionId: subscriptionRef.documentID, memberId: memberId)
        return MigrationFixture(
            familyId: familyId,
            familyRef: familyRef,
            subscriptionRef: subscriptionRef,
            guideRecord: GuideRecord(
                id: currentGuide.id,
                sourceGuideId: currentGuide.id,
                anchorType: .birthDate,
                guideVersion: 1,
                pendingUpgradeTo: 2,
                subscriptions: [GuideSubscription(
                    id: subscriptionRef.documentID,
                    guideId: currentGuide.id,
                    subjectMemberId: memberId,
                    anchorRef: anchorRef,
                    guideVersion: 1,
                    startedAt: anchorDate,
                    pendingUpgradeTo: 2
                )]
            ),
            memberId: memberId
        )
    }

    @MainActor
    private func assertMigratedTodos(repo: TodoRepository, familyRef: DocumentReference) async throws {
        let restamp = try #require(try await familyRef.collection("todos").document("restamp").getDocument().data())
        #expect(restamp["guide_version"] as? Int == 2)
        #expect(restamp["window_start"] as? String == "2026-01-11")
        #expect(restamp["sort_order"] as? Int == 5)
        let restampRule = try #require(repo.decodeScheduleRule(restamp["schedule_rule"]))
        #expect(restampRule == approvedGuide.items.first { $0.id == "restamp" }?.scheduleRule)

        let customOrder = try #require(try await familyRef.collection("todos").document("custom-order").getDocument().data())
        #expect(customOrder["guide_version"] as? Int == 2)
        #expect(customOrder["window_start"] as? String == "2026-01-21")
        #expect(customOrder["sort_order"] as? Int == 77)

        let modified = try #require(try await familyRef.collection("todos").document("modified-title").getDocument().data())
        #expect(modified["guide_version"] as? Int == 1)
        #expect(modified["title"] as? String == "Parent custom title")
        #expect(modified["window_start"] as? String == "2026-01-08")

        let removed = try #require(try await familyRef.collection("todos").document("removed").getDocument().data())
        #expect(removed["status"] as? String == TodoStatus.archived.rawValue)
        #expect(removed["previous_status"] as? String == TodoStatus.pending.rawValue)
        #expect(removed["archive_reason"] == nil)

        let removedModified = try #require(
            try await familyRef.collection("todos").document("removed-modified").getDocument().data()
        )
        #expect(removedModified["guide_version"] as? Int == 1)
        #expect(removedModified["status"] as? String == TodoStatus.pending.rawValue)
        #expect(removedModified["title"] as? String == "Keep this custom removed rule")
        #expect(removedModified["archive_reason"] == nil)

        let pinned = try #require(try await familyRef.collection("todos").document("pinned").getDocument().data())
        #expect(pinned["guide_version"] as? Int == 1)
        #expect(pinned["window_start"] as? String == "2026-01-04")

        let terminal = try #require(try await familyRef.collection("todos").document("terminal").getDocument().data())
        #expect(terminal["guide_version"] as? Int == 1)
        #expect(terminal["status"] as? String == TodoStatus.done.rawValue)
    }

    @MainActor
    private func assertGuideUpgradeActivity(familyRef: DocumentReference, actorMemberId: String) async throws {
        let docs = try await familyRef.collection("activities").getDocuments().documents
        let activities = docs
            .map { $0.data() }
            .filter { $0["action"] as? String == TodoActivityAction.guideUpgradeApplied.rawValue }
        #expect(activities.count == 1)
        let activity = try #require(activities.first)
        #expect(activity["created_by"] as? String == actorMemberId)
        #expect(activity["target_todo_ids"] as? [String] == ["custom-order", "removed", "restamp"])

        let before = try #require(activity["before_snapshot"] as? [[String: Any]])
        let after = try #require(activity["after_snapshot"] as? [[String: Any]])
        #expect(before.count == 3)
        #expect(after.count == 3)
        #expect(before.compactMap { $0["guide_version"] as? Int }.allSatisfy { $0 == 1 })
        #expect(after.first { $0["todo_id"] as? String == "restamp" }?["guide_version"] as? Int == 2)
        #expect(after.first { $0["todo_id"] as? String == "custom-order" }?["guide_version"] as? Int == 2)
        #expect(after.first { $0["todo_id"] as? String == "removed" }?["status"] as? String == TodoStatus.archived.rawValue)
    }

    private func seedFamily(_ familyRef: DocumentReference) async throws {
        try await familyRef.setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    private func seedMember(_ familyRef: DocumentReference) async throws -> String {
        let ref = familyRef.collection("members").document()
        try await ref.setData([
            "name": "Ren",
            "role": "child",
            "gender": "Boy",
            "is_born": true,
            "birth_date": Timestamp(date: anchorDate),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    private func seedSubscription(
        repo: TodoRepository,
        subscriptionRef: DocumentReference,
        memberId: String,
        anchorRef: AnchorRef
    ) async throws {
        try await subscriptionRef.setData([
            "guide_id": currentGuide.id,
            "guide_document_id": currentGuide.id,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": repo.encodeAnchorRef(anchorRef),
            "guide_version": 1,
            "started_at": FieldValue.serverTimestamp(),
            "unsubscribed_at": NSNull(),
            "pending_upgrade_to": 2,
            "approved_at": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
    }

    private func seedTodos(
        repo: TodoRepository,
        familyRef: DocumentReference,
        subscriptionId: String,
        memberId: String
    ) async throws {
        try await seedTodo(repo, familyRef, "restamp", subscriptionId, memberId, try item("restamp"))
        try await seedTodo(
            repo,
            familyRef,
            "custom-order",
            subscriptionId,
            memberId,
            try item("custom-order"),
            sortOrder: 77
        )
        try await seedTodo(
            repo,
            familyRef,
            "modified-title",
            subscriptionId,
            memberId,
            try item("modified-title"),
            title: "Parent custom title"
        )
        try await seedTodo(repo, familyRef, "removed", subscriptionId, memberId, try item("removed"))
        try await seedTodo(
            repo,
            familyRef,
            "removed-modified",
            subscriptionId,
            memberId,
            try item("removed-modified"),
            title: "Keep this custom removed rule"
        )
        try await seedTodo(
            repo,
            familyRef,
            "pinned",
            subscriptionId,
            memberId,
            try item("pinned"),
            shiftIntent: repo.encodeShiftIntent(.pinned(
                windowStart: anchorDate,
                windowEnd: anchorDate,
                precision: .day
            ))
        )
        try await seedTodo(repo, familyRef, "terminal", subscriptionId, memberId, try item("terminal"), status: .done)
    }

    private func seedTodo(
        _ repo: TodoRepository,
        _ familyRef: DocumentReference,
        _ id: String,
        _ subscriptionId: String,
        _ memberId: String,
        _ item: GuideItem,
        title: String? = nil,
        sortOrder: Int? = nil,
        shiftIntent: [String: Any]? = nil,
        status: TodoStatus = .pending
    ) async throws {
        let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
        try await familyRef.collection("todos").document(id).setData([
            "guide_id": currentGuide.id,
            "source_guide_id": currentGuide.id,
            "source_guide_item_id": item.id,
            "subscription_id": subscriptionId,
            "guide_version": 1,
            "title": title ?? item.title,
            "subject_kind": SubjectKind.member.rawValue,
            "subject_member_id": memberId,
            "anchor_ref": repo.encodeAnchorRef(AnchorRef(memberId: memberId, kind: .birthDate)),
            "anchor_offset": NSNull(),
            "sort_order": sortOrder ?? item.sortOrder,
            "window_start": window.windowStart,
            "window_end": window.windowEnd,
            "precision": window.precision.rawValue,
            "status": status.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "completed_by": NSNull(),
            "shift_intent": shiftIntent ?? repo.encodeShiftIntent(.none),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": item.taskType?.rawValue as Any? ?? NSNull(),
            "schedule_rule": repo.encodeScheduleRule(item.scheduleRule) ?? NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": "parent-actor"
        ])
    }

    private func item(_ id: String) throws -> GuideItem {
        try #require(currentGuide.items.first { $0.id == id })
    }

    private static func makeGuide(
        versionSuffix: String,
        restampDistance: Int,
        customDistance: Int,
        removed: Bool
    ) -> Guide {
        var items = [
            guideItem("restamp", versionSuffix, restampDistance, 5, .annualCalendarEvent),
            guideItem("custom-order", versionSuffix, customDistance, 6, .preEventCountdown),
            guideItem("modified-title", versionSuffix, 7, 7, .annualCalendarEvent),
            guideItem("pinned", versionSuffix, 3, 4, .annualCalendarEvent),
            guideItem("terminal", versionSuffix, 4, 5, .annualCalendarEvent)
        ]
        if removed {
            items.insert(guideItem("removed", versionSuffix, 2, 3, .preEventCountdown), at: 2)
            items.insert(guideItem("removed-modified", versionSuffix, 8, 8, .preEventCountdown), at: 3)
            items[0] = guideItem("restamp", versionSuffix, restampDistance, 1, .annualCalendarEvent)
            items[1] = guideItem("custom-order", versionSuffix, customDistance, 2, .preEventCountdown)
        }
        return Guide(
            id: "migration-guide",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Migration \(versionSuffix)",
            subtitle: "Guide migration fixture",
            icon: "calendar",
            items: items
        )
    }

    private static func guideItem(
        _ id: String,
        _ versionSuffix: String,
        _ day: Int,
        _ sortOrder: Int,
        _ taskType: TaskType
    ) -> GuideItem {
        GuideItem(
            id: id,
            title: "\(id)-\(versionSuffix)",
            scheduleRule: ScheduleRule(distance: DateComponents(day: day)),
            sortOrder: sortOrder,
            taskType: taskType
        )
    }
}

private struct MigrationFixture {
    let familyId: String
    let familyRef: DocumentReference
    let subscriptionRef: DocumentReference
    let guideRecord: GuideRecord
    let memberId: String
}

private struct GuideUpgradeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
