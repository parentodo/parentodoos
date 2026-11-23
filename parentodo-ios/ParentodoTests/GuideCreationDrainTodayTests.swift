import Foundation
import Testing
@testable import Parentodo

/// SR-029 (Q-11): "today" is the device today when the queued Guide create is sent.
/// A Guide queued on one day and sent later writes only the items still open on the
/// send day, and Home never keeps showing the items the send left out.
@Suite("Guide creation drain-time today", .serialized) @MainActor
struct GuideCreationDrainTodayTests {
    private static let queuedOn = "2026-06-15"
    private static let sentOn = "2026-06-20"

    @Test("an acknowledged Guide create shows only the Todos the send wrote, not the ones that ended before it")
    func acknowledgedSubsetHidesEndedItems() {
        let store = makeStore(today: Self.sentOn)
        let operation = acknowledged(guideCreate(windowEnds: ["2026-06-17", "2026-06-25"]))
        let written = operation.guideCreatePayload?.todos.filter { $0.windowEnd == "2026-06-25" } ?? []

        let merged = store.mergedTodos(authoritativeTodos: written, operations: [operation])

        #expect(merged.map(\.windowEnd) == ["2026-06-25"])
    }

    @Test("a Guide create whose items all ended before the send shows nothing after it is acknowledged")
    func acknowledgedAllEndedShowsNothing() {
        let store = makeStore(today: Self.sentOn)
        let operation = acknowledged(guideCreate(windowEnds: ["2026-06-16", "2026-06-19"]))

        #expect(store.mergedTodos(authoritativeTodos: [], operations: [operation]).isEmpty)
    }

    @Test("a still-queued Guide create stops showing an item once its window has ended")
    func queuedCreateHidesItemsEndedSinceQueueing() {
        let operation = guideCreate(windowEnds: ["2026-06-17", "2026-06-25"])

        let onQueueDay = makeStore(today: Self.queuedOn).mergedTodos(authoritativeTodos: [], operations: [operation])
        let onSendDay = makeStore(today: Self.sentOn).mergedTodos(authoritativeTodos: [], operations: [operation])

        #expect(onQueueDay.map(\.windowEnd) == ["2026-06-17", "2026-06-25"])
        #expect(onSendDay.map(\.windowEnd) == ["2026-06-25"])
    }

    @Test("the send-day filter keeps an item that ends on the send day")
    func sendDayFilterKeepsItemEndingThatDay() {
        let creates = guideCreate(windowEnds: ["2026-06-19", "2026-06-20"]).guideCreatePayload?.todoCreates ?? []

        #expect(GuideCreationItems.unended(creates, today: Self.sentOn).map(\.windowEnd) == ["2026-06-20"])
    }

    // MARK: - Fixtures

    private func makeStore(today: String) -> FamilyDataStore {
        let store = FamilyDataStore(todoRepo: MockTodoRepository(), clock: { Self.civilNoon(today) })
        store.familyId = "family-1"
        store.currentUserId = "user-1"
        return store
    }

    private static func civilNoon(_ value: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = value.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    private func guideCreate(windowEnds: [String]) -> TodoMutationOperation {
        let creates = windowEnds.enumerated().map { index, windowEnd in
            TodoGuideTodoCreate(
                id: "guide-1__child-1__item-\(index)", title: "Guide Todo \(index)",
                guideId: "guide-1", sourceGuideId: "guide-1", sourceGuideItemId: "item-\(index)",
                subscriptionId: "guide-1__child-1", guideVersion: 1, subjectMemberId: "child-1",
                anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
                scheduleRule: ScheduleRule(distance: DateComponents(day: index)), sortOrder: index,
                windowStart: Self.queuedOn, windowEnd: windowEnd, precision: .day, taskType: nil
            )
        }
        let payload = TodoGuideCreatePayload(
            guideId: "guide-1", guideVersion: 1, subjectMemberId: "child-1", anchorDate: Self.civilNoon(Self.queuedOn),
            anchorKind: .birthDate, subscriptionId: "guide-1__child-1",
            activityId: "guide-1__child-1__subscribed", todoCreates: creates
        )
        return TodoMutationOperation.guideCreate(
            familyId: "family-1", actorUID: "user-1", actorMemberId: "parent-1", payload: payload
        )
    }

    private func acknowledged(_ operation: TodoMutationOperation) -> TodoMutationOperation {
        operation.withServerState(state: .acknowledged, attemptCount: 0, lastErrorCode: nil, updatedAt: Self.civilNoon(Self.sentOn))
    }
}
