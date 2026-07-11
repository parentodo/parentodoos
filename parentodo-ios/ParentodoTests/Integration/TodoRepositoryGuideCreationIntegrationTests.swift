import Foundation
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Creation Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideCreationIntegrationTests {
    @Test("createFromGuide routes subscription to the lifecycle boundary")
    @MainActor
    func createFromGuideRoutesToLifecycleAPI() async throws {
        let api = RecordingGuideLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        let guide = Guide(id: "guide-test", anchorType: .birthDate, schoolSystem: nil, title: "Guide", subtitle: "Test guide", icon: "calendar", items: [GuideItem(id: "item-1", title: "Todo", scheduleRule: ScheduleRule(distance: DateComponents(day: 1)), sortOrder: 1, taskType: .annualCalendarEvent)])
        try await repo.createFromGuide(familyId: "family-1", guide: guide, memberId: "member-1")
        #expect(api.subscribeRequests.count == 1)
        #expect(api.subscribeRequests.first?.guideId == guide.id)
        #expect(api.subscribeRequests.first?.memberId == "member-1")
        #expect(api.subscribeRequests.first?.revision == nil)
    }

    @Test("createFromGuide propagates lifecycle errors before local persistence")
    @MainActor
    func createFromGuidePropagatesLifecycleError() async throws {
        let api = RecordingGuideLifecycleAPI()
        api.error = TodoLifecycleAPIError.server("rejected")
        let repo = TodoRepository(lifecycleAPI: api)
        let guide = Guide(id: "guide-error", anchorType: .birthDate, schoolSystem: nil, title: "Guide", subtitle: "Test guide", icon: "calendar", items: [GuideItem(id: "item-1", title: "Todo", scheduleRule: ScheduleRule(distance: DateComponents(day: 1)), sortOrder: 1, taskType: .annualCalendarEvent)])
        await #expect(throws: TodoLifecycleAPIError.server("rejected")) {
            try await repo.createFromGuide(familyId: "family-1", guide: guide, memberId: "member-1")
        }
    }

    @Test("unsubscribeGuide rejects a memberless group before any API call")
    @MainActor
    func unsubscribeGuideRejectsMemberlessGroupBeforeAPI() async throws {
        let api = RecordingGuideLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        let guide = GuideRecord(id: "record-1", sourceGuideId: "guide-1", anchorType: .birthDate, subscriptions: [GuideSubscription(id: "subscription-1", guideId: "guide-1", subjectMemberId: nil, anchorRef: nil, guideVersion: 1, startedAt: Date())])
        await #expect(throws: GuideLifecycleMutationError.self) {
            try await repo.unsubscribeGuide(familyId: "family-1", guide: guide)
        }
        #expect(api.unsubscribeRequests.isEmpty)
    }

    @Test("unsubscribeGuide attempts remaining subscriptions and preserves failures")
    @MainActor
    func unsubscribeGuideAttemptsAllSubscriptions() async throws {
        let api = RecordingGuideLifecycleAPI()
        api.errorsByMember["member-2"] = TodoLifecycleAPIError.server("later failure")
        let repo = TodoRepository(lifecycleAPI: api)
        let guide = makeGuideRecord(memberIDs: ["member-1", "member-2", "member-3"])
        do { try await repo.unsubscribeGuide(familyId: "family-1", guide: guide); Issue.record("Expected per-subscription failure") }
        catch let error as GuideLifecycleMutationError {
            guard case .subscriptionFailures(let failures) = error else { Issue.record("Expected subscription failure evidence"); return }
            #expect(failures.count == 1)
            #expect(failures[0].memberId == "member-2")
        }
        #expect(api.unsubscribeRequests.map(\.memberId) == ["member-1", "member-2", "member-3"])
    }

    @Test("stale revisions without verified postconditions remain conflicts")
    @MainActor
    func unsubscribeGuideStaleRevisionRequiresVerifiedPostcondition() async throws {
        let api = RecordingGuideLifecycleAPI()
        let repo = TodoRepository(lifecycleAPI: api)
        let guide = makeGuideRecord(memberIDs: ["member-1", "member-2"])
        api.errorsByMember["member-1"] = TodoLifecycleAPIError.stale
        api.errorsByMember["member-2"] = TodoLifecycleAPIError.stale
        await #expect(throws: GuideLifecycleMutationError.self) {
            try await repo.unsubscribeGuide(familyId: "family-1", guide: guide)
        }
        #expect(api.unsubscribeRequests.count == 2)
    }

    @Test("lifecycle operation fails closed when API is unavailable")
    @MainActor
    func lifecycleOperationRejectsUnavailableAPI() async throws {
        let repo = TodoRepository()
        let guide = makeGuideRecord(memberIDs: ["member-1"])
        await #expect(throws: TodoRepositoryMutationError.storeUnavailable) {
            try await repo.unsubscribeGuide(familyId: "family-1", guide: guide)
        }
    }

    private func makeGuideRecord(memberIDs: [String]) -> GuideRecord {
        GuideRecord(id: "record-1", sourceGuideId: "guide-1", anchorType: .birthDate, subscriptions: memberIDs.enumerated().map { index, memberID in
            GuideSubscription(id: "subscription-\(index)", guideId: "guide-1", subjectMemberId: memberID, anchorRef: nil, guideVersion: 1, startedAt: Date())
        })
    }
}

@MainActor
private final class RecordingGuideLifecycleAPI: TodoLifecycleAPIClient, @unchecked Sendable {
    struct SubscribeRequest { let guideId: String; let memberId: String; let revision: Date? }
    struct UnsubscribeRequest { let guideId: String; let memberId: String; let revision: Date? }
    var subscribeRequests: [SubscribeRequest] = []
    var unsubscribeRequests: [UnsubscribeRequest] = []
    var error: Error?
    var errorsByMember: [String: Error] = [:]

    func subscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {
        if let error { throw error }; subscribeRequests.append(.init(guideId: guideId, memberId: subjectMemberId, revision: expectedSubscriptionUpdatedAt))
    }
    func resubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws { if let error { throw error } }
    func upgradeGuide(guideId: String, subjectMemberId: String, toVersion: Int, expectedSubscriptionUpdatedAt: Date?) async throws { if let error { throw error } }
    func unsubscribeGuide(guideId: String, subjectMemberId: String, expectedSubscriptionUpdatedAt: Date?) async throws {
        unsubscribeRequests.append(.init(guideId: guideId, memberId: subjectMemberId, revision: expectedSubscriptionUpdatedAt))
        if let error = errorsByMember[subjectMemberId] { throw error }
        if let error { throw error }
    }
    func shiftChain(familyId: String, targetTodoId: String, affectedTodoIds: [String], offset: DateComponents, expectedUpdatedAtByTodoId: [String: Date]) async throws { if let error { throw error } }
    func shiftChainCommitted(
        familyId: String,
        targetTodoId: String,
        affectedTodoIds: [String],
        offset: DateComponents,
        expectedUpdatedAtByTodoId: [String: Date]
    ) async throws -> [TodoLifecycleMutationReceipt] {
        throw error ?? TodoLifecycleAPIError.invalidRequest("unused")
    }
    func createCustomTodos(familyId: String, request: TodoCustomTodoRequest) async throws -> [Todo] {
        throw error ?? TodoLifecycleAPIError.invalidRequest("unused")
    }
    func transitionTodoStatus(familyId: String, todoId: String, targetStatus: TodoStatus, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw error ?? TodoLifecycleAPIError.invalidRequest("unused") }
    func archiveTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw error ?? TodoLifecycleAPIError.invalidRequest("unused") }
    func restoreTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw error ?? TodoLifecycleAPIError.invalidRequest("unused") }
    func hardDeleteExpiredTodo(familyId: String, todoId: String, expectedUpdatedAt: Date) async throws -> TodoMutationResult { throw error ?? TodoLifecycleAPIError.invalidRequest("unused") }
    func apply(_ operation: TodoMutationOperation) async throws -> TodoMutationResult { throw error ?? TodoLifecycleAPIError.invalidRequest("unused") }
}
