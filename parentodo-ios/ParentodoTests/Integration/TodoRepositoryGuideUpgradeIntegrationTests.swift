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
        let guide = makeUpgradeGuide(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        let repo = makeUpgradeRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )
        try await drainUpgradeOperations(repo: repo, familyId: familyId)

        try await GuideDocumentFixture.write(guideId: guideId, fields: v2GuideDocument(guideId: guideId))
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

    @Test("partial failure reports the failed subscription and attempts the rest")
    @MainActor
    func approveGuideUpgradeReportsPartialFailures() async throws {
        let api = RecordingGuideUpgradeAPI()
        api.errorsByMember["member-2"] = TodoLifecycleAPIError.server("later failure")
        let repo = TodoRepository(lifecycleAPI: api)
        configureUpgradeActor(on: repo)
        let guide = makeGuideRecord(memberIDs: ["member-1", "member-2", "member-3"])

        do {
            try await repo.approveGuideUpgrade(familyId: "family-1", guide: guide, toVersion: 2)
            Issue.record("Expected per-subscription failure")
        } catch let error as GuideLifecycleMutationError {
            guard case .subscriptionFailures(let failures) = error else {
                Issue.record("Expected subscription failure evidence")
                return
            }
            #expect(failures.count == 1)
            #expect(failures[0].memberId == "member-2")
        }
        #expect(api.upgradeRequests.map(\.memberId) == ["member-1", "member-2", "member-3"])
    }

    @Test("stale re-read adopts a bumped version and rejects an unverified postcondition")
    @MainActor
    func approveGuideUpgradeStaleRereadRequiresVerifiedPostcondition() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-stale", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-stale-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeUpgradeGuide(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let seedingRepo = makeUpgradeRepository()

        try await seedingRepo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: Date(timeIntervalSince1970: 1_704_067_200),
            actorMemberId: parentId
        )
        try await drainUpgradeOperations(repo: seedingRepo, familyId: familyId)
        try await support.merge("guideSubscriptions", subscriptionId, ["guide_version": 2])

        let bumped = try #require(
            try await seedingRepo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        let staleAPI = RecordingGuideUpgradeAPI()
        staleAPI.errorsByMember[childId] = TodoLifecycleAPIError.stale
        let staleRepo = TodoRepository(lifecycleAPI: staleAPI)
        configureUpgradeActor(on: staleRepo)
        try await staleRepo.approveGuideUpgrade(familyId: familyId, guide: bumped, toVersion: 2)
        #expect(staleAPI.upgradeRequests.count == 1)

        try await support.merge("guideSubscriptions", subscriptionId, ["guide_version": 1])
        let reverted = try #require(
            try await seedingRepo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        do {
            try await staleRepo.approveGuideUpgrade(familyId: familyId, guide: reverted, toVersion: 2)
            Issue.record("Expected verified-postcondition failure")
        } catch let error as GuideLifecycleMutationError {
            guard case .subscriptionFailures(let failures) = error else {
                Issue.record("Expected subscription failure evidence")
                return
            }
            #expect(failures.count == 1)
            #expect(failures[0].memberId == childId)
        }
        let unchanged = try #require(try await familyRef.collection("guideSubscriptions")
            .document(subscriptionId).getDocument(source: .server).data())
        #expect(unchanged["guide_version"] as? Int == 1)
    }

    @Test("a queued upgrade retry reaches the server on the next submission")
    @MainActor
    func approveGuideUpgradeRetriesAfterQueuedFailure() async throws {
        let fixture = try await AuthenticatedFamilyFixture.make(prefix: "guide-retry", includeChild: true)
        defer { fixture.signOut() }
        let familyId = fixture.familyId
        let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
        let parentId = fixture.parentMemberId
        let childId = try #require(fixture.childMemberIds.first)
        let guideId = "guide-retry-\(UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8))"
        let guide = makeUpgradeGuide(id: guideId)
        let subscriptionId = "\(guideId)__\(childId)"
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let repo = makeUpgradeRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: Date(timeIntervalSince1970: 1_704_067_200),
            actorMemberId: parentId
        )
        try await drainUpgradeOperations(repo: repo, familyId: familyId)
        try await support.merge("guideSubscriptions", subscriptionId, ["pending_upgrade_to": 2])

        let record = try #require(
            try await repo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        let failingAPI = RecordingGuideUpgradeAPI()
        failingAPI.errorsByMember[childId] = TodoLifecycleAPIError.network("offline")
        let failingRepo = TodoRepository(lifecycleAPI: failingAPI)
        configureUpgradeActor(on: failingRepo)
        do {
            try await failingRepo.approveGuideUpgrade(familyId: familyId, guide: record, toVersion: 2)
            Issue.record("Expected queued retry evidence")
        } catch let error as GuideLifecycleMutationError {
            guard case .subscriptionFailures(let failures) = error else {
                Issue.record("Expected subscription failure evidence")
                return
            }
            #expect(failures.count == 1)
            #expect(failures[0].memberId == childId)
        }

        try await GuideDocumentFixture.write(guideId: guideId, fields: v2GuideDocument(guideId: guideId))
        try await repo.approveGuideUpgrade(familyId: familyId, guide: record, toVersion: 2)

        let subscription = try #require(try await familyRef.collection("guideSubscriptions")
            .document(subscriptionId).getDocument(source: .server).data())
        #expect(subscription["guide_version"] as? Int == 2)
        #expect(subscription["pending_upgrade_to"] is NSNull)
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
private final class RecordingGuideUpgradeAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    struct UpgradeRequest: Equatable {
        let guideId: String
        let memberId: String
        let toVersion: Int
        let revision: Date?
    }

    var upgradeRequests: [UpgradeRequest] = []
    var errorsByMember: [String: Error] = [:]

    func upgradeGuide(
        guideId: String,
        subjectMemberId: String,
        toVersion: Int,
        expectedSubscriptionUpdatedAt: Date?
    ) async throws {
        upgradeRequests.append(.init(
            guideId: guideId,
            memberId: subjectMemberId,
            toVersion: toVersion,
            revision: expectedSubscriptionUpdatedAt
        ))
        if let error = errorsByMember[subjectMemberId] { throw error }
    }

    func unsubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {}

    func shiftChain(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws {}

    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws -> [Todo] {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func transitionTodoStatus(
        familyId: String,
        todoId: String,
        targetStatus: TodoStatus,
        expectedUpdatedAt: Date,
        occurredOn: String?
    ) async throws -> TodoMutationResult {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func hardDeleteExpiredTodo(
        familyId: String,
        todoId: String,
        expectedUpdatedAt: Date
    ) async throws -> TodoMutationResult {
        throw TodoLifecycleAPIError.invalidRequest("unused")
    }

    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult {
        switch operation.payload {
        case .guideUpgrade(let payload):
            try await upgradeGuide(
                guideId: payload.guideId,
                subjectMemberId: payload.subjectMemberId,
                toVersion: payload.toVersion,
                expectedSubscriptionUpdatedAt: payload.expectedSubscriptionUpdatedAt
            )
        case .guideUnsubscribe(let payload):
            try await unsubscribeGuide(
                guideId: payload.guideId,
                subjectMemberId: payload.subjectMemberId,
                expectedSubscriptionUpdatedAt: payload.expectedSubscriptionUpdatedAt
            )
        default:
            throw TodoLifecycleAPIError.invalidRequest("unused")
        }
        let now = Date()
        return TodoMutationResult(updatedAt: now, activityId: nil, acknowledgedAt: now)
    }
}

@MainActor
private func makeUpgradeRepository() -> TodoRepository {
    TodoRepository(lifecycleAPI: TodoLifecycleAPIClientRepository())
}

@MainActor
private func configureUpgradeActor(on repository: TodoRepository) {
    repository.operationActorUIDProvider = { "test-uid" }
    repository.operationActorMemberIDProvider = { _, _ in "parent-1" }
    repository.operationEnqueueOverride = { _ in }
    repository.operationAcknowledgementOverride = { _ in }
}

private func makeGuideRecord(memberIDs: [String]) -> GuideRecord {
    GuideRecord(
        id: "record-1",
        sourceGuideId: "guide-1",
        anchorType: .birthDate,
        subscriptions: memberIDs.map { memberID in
            GuideSubscription(
                id: "guide-1__\(memberID)",
                guideId: "guide-1",
                subjectMemberId: memberID,
                anchorRef: nil,
                guideVersion: 1,
                startedAt: Date()
            )
        }
    )
}

private func makeUpgradeGuide(id: String) -> Guide {
    Guide(
        id: id,
        anchorType: .birthDate,
        schoolSystem: nil,
        title: "Upgrade guide",
        subtitle: "Integration",
        icon: "calendar",
        items: [
            GuideItem(
                id: "item-1",
                title: "First milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 7),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 1,
                taskType: .preEventCountdown
            ),
            GuideItem(
                id: "item-2",
                title: "Second milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 14),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 2,
                taskType: .preEventCountdown
            ),
            GuideItem(
                id: "item-3",
                title: "Third milestone",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(day: 21),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 3,
                taskType: .preEventCountdown
            )
        ]
    )
}

private func v2GuideDocument(guideId: String) -> [String: Any] {
    let item = { (id: String, title: String, order: Int, day: Int) -> [String: Any] in
        [
            "id": id,
            "title": title,
            "sort_order": order,
            "task_type": TaskType.preEventCountdown.rawValue,
            "schedule_rule": [
                "calendar": "gregorian",
                "distance": ["day": day],
                "windowDuration": ["day": 7]
            ]
        ]
    }
    return [
        "guide_id": guideId,
        "active_version": 2,
        "active_hash": "v2",
        "hash": "v2",
        "update_policy": "critical",
        "items": [
            item("item-1", "First milestone moved", 1, 10),
            item("item-2", "Second milestone", 2, 14),
            item("item-3", "Third milestone", 3, 21)
        ]
    ]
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

// createFromGuide starts a detached drain, so an explicit drain can lose the
// lock race and return with the operation still queued.
@MainActor
private func drainUpgradeOperations(repo: TodoRepository, familyId: String) async throws {
    let familyRef = UserRepository.firestoreDB.collection("family").document(familyId)
    let deadline = Date().addingTimeInterval(15)
    while Date() < deadline {
        await repo.drainOperations(familyId: familyId)
        let queued = try await familyRef.collection("operations")
            .getDocuments(source: .server).documents
            .contains { $0.data()["state"] as? String == TodoMutationState.queued.rawValue }
        if !queued { return }
        try await Task.sleep(for: .milliseconds(100))
    }
    throw GuideUpgradeTimeout()
}

private enum GuideDocumentFixture {
    static func write(guideId: String, fields: [String: Any]) async throws {
        try await request(method: "PATCH", guideId: guideId, body: ["fields": fields.mapValues(encode)])
    }

    static func delete(guideId: String) async throws {
        try await request(method: "DELETE", guideId: guideId, body: nil)
    }

    private static func request(method: String, guideId: String, body: [String: Any]?) async throws {
        let urlString = "\(EmulatorEndpoints.firestoreBaseURL)/v1/projects/\(EmulatorEndpoints.projectID)"
            + "/databases/(default)/documents/guides/\(guideId)"
        guard let url = URL(string: urlString) else { throw GuideUpgradeTimeout() }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer owner", forHTTPHeaderField: "Authorization")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (_, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw GuideUpgradeTimeout()
        }
    }

    private static func encode(_ value: Any) -> [String: Any] {
        switch value {
        case let value as String: return ["stringValue": value]
        case let value as Int: return ["integerValue": String(value)]
        case let value as Bool: return ["booleanValue": value]
        case _ as NSNull: return ["nullValue": NSNull()]
        case let value as [String: String]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [String: Int]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [String: Any]: return ["mapValue": ["fields": value.mapValues(encode)]]
        case let value as [Any]: return ["arrayValue": ["values": value.map(encode)]]
        default: fatalError("unsupported guide fixture value")
        }
    }
}

private struct GuideUpgradeTimeout: Error, CustomStringConvertible {
    let description = "Guide upgrade did not reach the expected state within 15 seconds"
}

private struct GuideUpgradeEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide upgrade integration tests"
}
