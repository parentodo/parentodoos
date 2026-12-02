import Foundation
import Testing
@testable import Parentodo

/// S3 (U18): the ScheduleEdit presentation asked `todo.guideId`, `store.activeGuides` and `store.availableGuides`.
/// The Store answers with the display name now, and the ViewModel reads only that.
@Suite("Store Guide display name", .serialized) @MainActor
struct GuideDisplayNameTests {
    private let member = GuideServiceFixtures.child("child-1", birthDate: Date(timeIntervalSince1970: 0))

    @Test("the Guide name follows the subscription to its source Guide")
    func nameFollowsSubscription() {
        let guide = GuideServiceFixtures.guide(id: "kr_birth_preparation")
        let record = GuideServiceFixtures.record(id: "guide-1", sourceGuideId: "kr_birth_preparation", memberIds: ["child-1"])
        let store = GuideServiceFixtures.makeStore(members: [member], guides: [guide], activeGuides: [record])
        let todo = GuideServiceFixtures.todo(id: "todo-1", guideId: "guide-1", windowEnd: "2026-06-20", status: .pending)

        #expect(todo.isGuideTodo)
        #expect(store.guideName(for: todo) == guide.displayTitle)
    }

    @Test("a custom Todo and an unknown subscription have no Guide name")
    func noName() {
        let store = GuideServiceFixtures.makeStore(members: [member])
        let custom = Todo(
            id: "custom-1", title: "Custom", sortOrder: 1,
            windowStart: "2026-06-15", windowEnd: "2026-06-20", precision: .day,
            dueAt: nil, memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        #expect(!custom.isGuideTodo)
        #expect(store.guideName(for: custom) == nil)
        let unknown = GuideServiceFixtures.todo(id: "todo-2", guideId: "missing", windowEnd: "2026-06-20", status: .pending)
        #expect(store.guideName(for: unknown) == nil)
    }
}
