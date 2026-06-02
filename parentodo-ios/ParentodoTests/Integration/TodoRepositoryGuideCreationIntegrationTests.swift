import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Creation Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideCreationIntegrationTests {

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw EmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("createFromGuide filters historical guide items at subscription time")
    @MainActor func createFromGuideFiltersHistoricalItems() async throws {
        let today = try #require(Date.fromISODateString("2026-05-31"))
        let repo = TodoRepository()
        repo.guideCreationTodayProvider = { today }

        let familyId = try await seedFamily()
        let memberId = try await seedMember(familyId: familyId)
        let guide = makeFilterGuide()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: memberId,
            anchorDate: today
        )

        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let subscriptionDoc = try #require(
            try await familyRef.collection("guideSubscriptions").getDocuments().documents.first
        )
        let subscriptionData = subscriptionDoc.data()
        #expect(subscriptionData["guide_id"] as? String == guide.id)
        #expect(subscriptionData["subject_member_id"] as? String == memberId)

        let todoDocs = try await familyRef.collection("todos").order(by: "sort_order").getDocuments()
        #expect(todoDocs.documents.count == 2)
        #expect(todoDocs.documents.map { $0.data()["source_guide_item_id"] as? String } == ["ends-today", "future"])
        #expect(todoDocs.documents.map { $0.data()["window_end"] as? String } == ["2026-05-31", "2026-06-01"])
        #expect(todoDocs.documents.allSatisfy { $0.data()["subscription_id"] as? String == subscriptionDoc.documentID })

        let activityDocs = try await familyRef.collection("activities")
            .whereField("action", isEqualTo: TodoActivityAction.todoCreated.rawValue)
            .getDocuments()
        #expect(activityDocs.documents.count == 2)
    }

    @MainActor
    private func seedFamily() async throws -> String {
        let familyId = "integ-guide-filter-\(UUID().uuidString.prefix(8))"
        try await UserRepository.firestoreDB.collection("family").document(familyId).setData([
            "created_by": "test-user",
            "user_ids": ["test-user"],
            "active_parent_user_ids": ["test-user"],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return familyId
    }

    @MainActor
    private func seedMember(
        familyId: String,
        birthDate: Date = Date(timeIntervalSince1970: 1_640_000_000)
    ) async throws -> String {
        let ref = UserRepository.firestoreDB.collection("family").document(familyId)
            .collection("members").document()
        try await ref.setData([
            "name": "Ren",
            "role": "child",
            "gender": "Boy",
            "is_born": true,
            "birth_date": Timestamp(date: birthDate),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        return ref.documentID
    }

    private func makeFilterGuide() -> Guide {
        Guide(
            id: "filtered-guide-\(UUID().uuidString.prefix(6))",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Filtered Guide",
            subtitle: "For filtering tests",
            icon: "calendar",
            items: [
                makeItem(
                    id: "past",
                    title: "Past backlog",
                    distance: DateComponents(day: -10),
                    duration: DateComponents(day: 7),
                    sortOrder: 1
                ),
                makeItem(
                    id: "ends-today",
                    title: "Ends today",
                    distance: DateComponents(day: -1),
                    duration: DateComponents(day: 1),
                    sortOrder: 2
                ),
                GuideItem(
                    id: "future",
                    title: "Future item",
                    scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
                    sortOrder: 3,
                    taskType: .annualCalendarEvent
                )
            ]
        )
    }

    private func makeItem(
        id: String,
        title: String,
        distance: DateComponents,
        duration: DateComponents,
        sortOrder: Int
    ) -> GuideItem {
        GuideItem(
            id: id,
            title: title,
            scheduleRule: ScheduleRule(
                distance: distance,
                windowDuration: .components(duration)
            ),
            sortOrder: sortOrder,
            taskType: .preEventCountdown
        )
    }

}

private struct EmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping integration tests"
}
