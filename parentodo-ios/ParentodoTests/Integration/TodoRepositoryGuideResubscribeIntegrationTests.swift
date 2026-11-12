import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Resubscribe Emulator Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideResubscribeEmulatorIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideResubscribeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("resubscribing clears unsubscribed_at and backfills missing Todos")
    @MainActor
    func resubscribingClearsUnsubscribedAtAndBackfillsTodos() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-resub", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        let guideId = "guide-resub-\(suffix)"
        let guide = Guide(
            id: guideId,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Resubscribe guide",
            subtitle: "Integration",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "item-1",
                    title: "Kept milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: nil
                ),
                GuideItem(
                    id: "item-2",
                    title: "Backfilled milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 14),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )
        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let repo = TodoRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        await repo.drainOperations(familyId: familyId)
        let created = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(created["unsubscribed_at"] is NSNull)

        // Server unsubscribe marks the subscription and keeps the Todos (H7b).
        // One Todo is then absent, as a gap item would be at resubscribe time.
        let support = try ProjectionFixtureSupport(familyId: familyId)
        var unsubscribed = try await support.read("guideSubscriptions", subscriptionId)
        unsubscribed["unsubscribed_at"] = Timestamp(date: Date())
        unsubscribed["active"] = false
        unsubscribed["updated_at"] = Timestamp(date: Date())
        try await support.patch("guideSubscriptions", subscriptionId, unsubscribed)
        try await support.delete("todos", todoIds[1])

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        await repo.drainOperations(familyId: familyId)

        let resubscribed = try #require(try await subscriptionRef.getDocument(source: .server).data())
        #expect(resubscribed["unsubscribed_at"] is NSNull)
        #expect(resubscribed["active"] as? Bool == true)
        #expect(resubscribed["guide_id"] as? String == guideId)
        #expect(resubscribed["subject_member_id"] as? String == childId)
        #expect(resubscribed["subscribed_at"] is Timestamp)
        let subscriptions = try await familyRef.collection("guideSubscriptions")
            .getDocuments(source: .server).documents
        #expect(subscriptions.map(\.documentID) == [subscriptionId])
        let todos = try await familyRef.collection("todos").getDocuments(source: .server).documents
        #expect(Set(todos.map(\.documentID)) == Set(todoIds))
        let backfilled = try #require(try await familyRef.collection("todos")
            .document(todoIds[1]).getDocument(source: .server).data())
        #expect(backfilled["source_guide_item_id"] as? String == "item-2")
    }
}

private struct GuideResubscribeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide resubscribe integration tests"
}
