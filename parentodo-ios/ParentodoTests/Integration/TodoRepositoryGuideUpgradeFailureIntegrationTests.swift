import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Upgrade Failure Integration", .serialized, .tags(.integration), .todoCreatorScan)
struct TodoRepositoryGuideUpgradeFailureIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideUpgradeEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("partial failure reports the failed subscription and attempts the rest")
    @MainActor
    func approveGuideUpgradeReportsPartialFailures() async throws {
        let api = RecordingGuideUpgradeAPI()
        api.errorsByMember["member-2"] = TodoLifecycleAPIError.server("later failure")
        let repo = TodoRepository(lifecycleAPI: api)
        configureUpgradeActor(on: repo)
        let guide = makeUpgradeGuideRecord(memberIDs: ["member-1", "member-2", "member-3"])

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
        let subscriptionId = "\(guideId)__\(childId)"
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let seedingRepo = makeUpgradeRepository()

        try await seedingRepo.createFromGuide(
            familyId: familyId,
            guide: makeUpgradeGuideDefinition(id: guideId),
            memberId: childId,
            anchorDate: Date(timeIntervalSince1970: 1_704_067_200),
            actorMemberId: parentId
        )
        try await drainUpgradeOperations(repo: seedingRepo, familyId: familyId)
        let staleRecord = try #require(
            try await seedingRepo.fetchGuides(familyId: familyId).first { $0.id == guideId }
        )
        try await GuideDocumentFixture.write(guideId: guideId, fields: upgradeGuideDocumentV2(guideId: guideId))
        try await seedingRepo.approveGuideUpgrade(
            familyId: familyId,
            guide: staleRecord,
            toVersion: 2
        )

        let staleAPI = RecordingGuideUpgradeAPI()
        staleAPI.errorsByMember[childId] = TodoLifecycleAPIError.stale
        let staleRepo = TodoRepository(lifecycleAPI: staleAPI)
        configureUpgradeActor(on: staleRepo)
        try await staleRepo.approveGuideUpgrade(familyId: familyId, guide: staleRecord, toVersion: 2)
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
        let subscriptionId = "\(guideId)__\(childId)"
        let support = try ProjectionFixtureSupport(familyId: familyId)
        let repo = makeUpgradeRepository()

        try await repo.createFromGuide(
            familyId: familyId,
            guide: makeUpgradeGuideDefinition(id: guideId),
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

        try await GuideDocumentFixture.write(guideId: guideId, fields: upgradeGuideDocumentV2(guideId: guideId))
        try await repo.approveGuideUpgrade(familyId: familyId, guide: record, toVersion: 2)

        let subscription = try #require(try await familyRef.collection("guideSubscriptions")
            .document(subscriptionId).getDocument(source: .server).data())
        #expect(subscription["guide_version"] as? Int == 2)
        #expect(subscription["pending_upgrade_to"] is NSNull)
        try? await GuideDocumentFixture.delete(guideId: guideId)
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
