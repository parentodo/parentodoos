import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

/// SR-029 (Q-11): the send of a queued Guide create filters its items again with the
/// device today at send time, under the real Rules.
@Suite("Guide creation drain-time today (emulator)", .serialized, .tags(.integration), .todoCreatorScan)
struct GuideCreationDrainTodayIntegrationTests {
    private static let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)

    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideCreationDrainTodayEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("a Guide queued before an item ended and sent after writes only the items still open")
    @MainActor
    func lateSendWritesOnlyOpenItems() async throws {
        let sent = try await drainLate(sentOn: "2024-01-10", prefix: "guide-late-subset")

        #expect(sent.operationState == TodoMutationState.acknowledged.rawValue)
        #expect(sent.subscriptionExists)
        #expect(sent.todoItemIds == ["item-2"])
        #expect(sent.notice == nil)
    }

    @Test("a Guide whose items all ended before the send is settled with no subscription and no Todo")
    @MainActor
    func lateSendOfAllEndedGuideWritesNothing() async throws {
        let sent = try await drainLate(sentOn: "2024-02-01", prefix: "guide-late-ended")

        #expect(sent.operationState == TodoMutationState.acknowledged.rawValue)
        #expect(!sent.subscriptionExists)
        #expect(sent.todoItemIds.isEmpty)
        // S-6: the late send leaves a notice the next launch shows.
        #expect(sent.notice?.familyId == sent.familyId)
        #expect(sent.notice?.guideId == sent.guideId)
    }

    private struct LateSend {
        let operationState: String?
        let subscriptionExists: Bool
        let todoItemIds: [String]
        let familyId: String
        let guideId: String
        let notice: GuideEndedNotice?
    }

    /// Queues on the anchor day (2024-01-01, both items open), then sends on `sentOn`.
    /// item-1 runs 2024-01-02..08 and item-2 runs 2024-01-15..21.
    @MainActor
    private func drainLate(sentOn: String, prefix: String) async throws -> LateSend {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: prefix, includeChild: true)
        defer { fixture.signOut() }
        let family = UserRepository.firestoreDB.collection("family").document(fixture.familyId)
        let childId = try #require(fixture.childMemberIds.first)
        let guide = Self.guide(id: "guide-\(UUID().uuidString.prefix(8))")
        let repo = TodoRepository()
        let noticeSuite = "guide-late-notice-\(UUID().uuidString)"
        repo.guideEndedNotices = GuideEndedNoticeLog(defaults: try #require(UserDefaults(suiteName: noticeSuite)))
        defer { UserDefaults.standard.removePersistentDomain(forName: noticeSuite) }
        repo.operationDrainClock = { Self.anchorDate }
        #expect(repo.beginOperationDrain(familyId: fixture.familyId))
        let projection = try await repo.queueGuideCreate(
            familyId: fixture.familyId,
            guide: guide,
            memberId: childId,
            anchorDate: Self.anchorDate,
            actorMemberId: fixture.parentMemberId
        )
        #expect(projection.todos.count == 2)
        repo.finishOperationDrain(familyId: fixture.familyId)
        repo.operationDrainFamilies = []

        let sendDay = Self.civilNoon(sentOn)
        repo.operationDrainClock = { sendDay }
        await repo.drainOperations(familyId: fixture.familyId)

        let operation = try await family.collection("operations").document(projection.operation.id)
            .getDocument(source: .server).data()
        let subscription = try await family.collection("guideSubscriptions").document(projection.subscriptionId)
            .getDocument(source: .server)
        let todos = try await family.collection("todos").getDocuments(source: .server).documents
        return LateSend(
            operationState: operation?["state"] as? String,
            subscriptionExists: subscription.exists,
            todoItemIds: todos.compactMap { $0.data()["source_guide_item_id"] as? String }.sorted(),
            familyId: fixture.familyId,
            guideId: guide.id,
            notice: repo.guideEndedNotices.pending(familyId: fixture.familyId)
        )
    }

    private static func civilNoon(_ value: String) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = value.split(separator: "-").compactMap { Int($0) }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2], hour: 12)) ?? .distantPast
    }

    private static func guide(id: String) -> Guide {
        Guide(
            id: id,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Late send guide",
            subtitle: "Integration",
            icon: "calendar",
            items: [
                item("item-1", startDay: 1, sortOrder: 1),
                item("item-2", startDay: 14, sortOrder: 2)
            ]
        )
    }

    private static func item(_ id: String, startDay: Int, sortOrder: Int) -> GuideItem {
        GuideItem(
            id: id,
            title: "Milestone \(id)",
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: startDay),
                windowDuration: .components(DateComponents(day: 7))
            ),
            sortOrder: sortOrder,
            taskType: nil
        )
    }
}

private struct GuideCreationDrainTodayEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable, skipping Guide drain-time today integration tests"
}
