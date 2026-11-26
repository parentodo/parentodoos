import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Guide create plan drain Emulator Integration", .serialized, .tags(.integration), .todoCreatorScan, .timeLimit(.minutes(10)))
struct GuideCreatePlanDrainEmulatorIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideCreatePlanDrainEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("F14: a re-add writes each missing Todo by id and leaves the existing one untouched")
    @MainActor
    func reAddWritesMissingTodosById() async throws {
        let setup = try await PlanDrainSetup.make(prefix: "guide-plan-f14")
        defer { setup.fixture.signOut() }
        try await setup.add(anchorDate: PlanDrainSetup.anchorDate)
        let support = try ProjectionFixtureSupport(familyId: setup.familyId)
        try await support.merge("todos", setup.todoIds[1], ["title": "Kept by the user"])
        try await support.delete("todos", setup.todoIds[0])
        try await support.delete("todos", setup.todoIds[2])

        try await setup.add(anchorDate: PlanDrainSetup.anchorDate)

        for (index, todoId) in setup.todoIds.enumerated() {
            let data = try #require(try await setup.todo(todoId), "Todo \(todoId) is missing after the re-add")
            #expect(data["source_guide_item_id"] as? String == setup.guide.items[index].id)
        }
        #expect(try await setup.todo(setup.todoIds[1])?["title"] as? String == "Kept by the user")
        #expect(try await setup.operationStates() == ["acknowledged", "acknowledged"])
    }

    @Test("GR-05: a re-add with another anchor is rejected as invalid_request and writes nothing")
    @MainActor
    func reAddWithOtherAnchorIsRejected() async throws {
        let setup = try await PlanDrainSetup.make(prefix: "guide-plan-anchor")
        defer { setup.fixture.signOut() }
        try await setup.add(anchorDate: PlanDrainSetup.anchorDate)
        let support = try ProjectionFixtureSupport(familyId: setup.familyId)
        try await support.delete("todos", setup.todoIds[0])
        let storedAnchor = try await setup.subscription()?["anchor"] as? [String: Any]

        try await setup.add(anchorDate: PlanDrainSetup.anchorDate.addingTimeInterval(86_400))

        #expect(try await setup.todo(setup.todoIds[0]) == nil)
        let anchor = try await setup.subscription()?["anchor"] as? [String: Any]
        #expect(anchor?["date"] as? String == storedAnchor?["date"] as? String)
        #expect(try await setup.operationStates() == ["acknowledged", "rejected"])
        #expect(try await setup.operationErrorCodes() == ["invalid_request"])
    }
}

@MainActor
private struct PlanDrainSetup {
    static let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)

    let fixture: AuthenticatedFamilyFixture
    let familyId: String
    let parentId: String
    let childId: String
    let guide: Guide
    let repo: TodoRepository

    var familyRef: DocumentReference { UserRepository.firestoreDB.collection("family").document(familyId) }
    var subscriptionId: String { "\(guide.id)__\(childId)" }
    var todoIds: [String] { guide.items.map { "\(subscriptionId)__\($0.id)" } }

    static func make(prefix: String) async throws -> Self {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: prefix, includeChild: true)
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        let repo = TodoRepository()
        // The drain filters items that ended before its send day (Q-11); sending on the anchor day keeps all of them.
        repo.operationDrainClock = { anchorDate }
        return Self(
            fixture: fixture,
            familyId: fixture.familyId,
            parentId: fixture.parentMemberId,
            childId: try #require(fixture.childMemberIds.first),
            guide: planGuide(id: "\(prefix)-\(suffix)"),
            repo: repo
        )
    }

    func add(anchorDate: Date) async throws {
        _ = try await repo.createFromGuide(
            familyId: familyId, guide: guide, memberId: childId, anchorDate: anchorDate, actorMemberId: parentId
        )
        await repo.drainOperations(familyId: familyId)
        try await waitUntilNoCreateIsQueued()
    }

    /// Waits for a server snapshot in which no Guide create of this subscription is still queued.
    private func waitUntilNoCreateIsQueued() async throws {
        let subscriptionId = subscriptionId
        let query = familyRef.collection("operations")
        var registration: (any ListenerRegistration)?
        defer { registration?.remove() }
        let settled = AsyncThrowingStream<Bool, Error> { continuation in
            registration = query.addSnapshotListener(includeMetadataChanges: true) { snapshot, error in
                if let error {
                    continuation.finish(throwing: error)
                    return
                }
                guard let snapshot, !snapshot.metadata.isFromCache, !snapshot.metadata.hasPendingWrites else { return }
                continuation.yield(!snapshot.documents.map { $0.data() }.contains {
                    Self.isGuideCreate($0, subscriptionId: subscriptionId)
                        && $0["state"] as? String == TodoMutationState.queued.rawValue
                })
            }
        }
        for try await isSettled in settled where isSettled { return }
    }

    nonisolated private static func isGuideCreate(_ data: [String: Any], subscriptionId: String) -> Bool {
        data["type"] as? String == "guideCreate"
            && (data["payload"] as? [String: Any])?["subscription_id"] as? String == subscriptionId
    }

    func todo(_ id: String) async throws -> [String: Any]? {
        try await familyRef.collection("todos").document(id).getDocument(source: .server).data()
    }

    func subscription() async throws -> [String: Any]? {
        try await familyRef.collection("guideSubscriptions").document(subscriptionId).getDocument(source: .server).data()
    }

    func operationStates() async throws -> [String] {
        try await guideCreateOperations().compactMap { $0["state"] as? String }.sorted()
    }

    func operationErrorCodes() async throws -> [String] {
        try await guideCreateOperations().compactMap { $0["last_error_code"] as? String }.sorted()
    }

    private func guideCreateOperations() async throws -> [[String: Any]] {
        try await familyRef.collection("operations").getDocuments(source: .server).documents
            .map { $0.data() }
            .filter { Self.isGuideCreate($0, subscriptionId: subscriptionId) }
    }
}

private func planGuide(id: String) -> Guide {
    func item(_ number: Int, distanceDays: Int) -> GuideItem {
        GuideItem(
            id: "item-\(number)",
            title: "Milestone \(number)",
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: distanceDays),
                windowDuration: .components(DateComponents(day: 7))
            ),
            sortOrder: number,
            taskType: nil
        )
    }
    return Guide(
        id: id, anchorType: .birthDate, schoolSystem: nil, title: "Plan drain guide", subtitle: "Integration",
        icon: "calendar", items: [item(1, distanceDays: 1), item(2, distanceDays: 14), item(3, distanceDays: 28)]
    )
}

private struct GuideCreatePlanDrainEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide create plan drain integration tests"
}
