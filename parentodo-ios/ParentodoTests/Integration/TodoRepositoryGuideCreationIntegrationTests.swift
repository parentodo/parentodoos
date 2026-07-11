import Foundation
import FirebaseAuth
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("TodoRepository Guide Creation Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideCreationIntegrationTests {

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
    struct UnsubscribeRequest { let guideId: String; let memberId: String; let revision: Date? }
    var unsubscribeRequests: [UnsubscribeRequest] = []
    var error: Error?
    var errorsByMember: [String: Error] = [:]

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
@Suite("TodoRepository Guide Creation Emulator Integration", .serialized, .tags(.integration))
struct TodoRepositoryGuideCreationEmulatorIntegrationTests {
    init() async throws {
        guard await EmulatorSetup.isEmulatorReachable() else {
            throw GuideCreationEmulatorSkip()
        }
        await EmulatorSetup.configure()
        await MainActor.run { UserRepository.useEmulators = true }
    }

    @Test("createFromGuide creates an actor-neutral projection and idempotently retries")
    @MainActor
    func createFromGuideCreatesAndRetriesDeterministically() async throws {
        let db = UserRepository.firestoreDB
        let suffix = UUID().uuidString.replacingOccurrences(of: "-", with: "").prefix(8)
        let email = "guide-create-\(suffix)@test.com".lowercased()
        let password = "TestPass123!"
        let authUser = try await AuthRepository().createAccountWithEmail(email: email, password: password)
        try? Auth.auth().signOut()
        _ = try await AuthRepository().signInWithEmail(email: email, password: password)

        let familyId = "guide-create-\(suffix)"
        let parentId = "parent-\(suffix)"
        let childId = "child-\(suffix)"
        let guideId = "guide-\(suffix)"
        let guide = Guide(
            id: guideId,
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Emulator guide",
            subtitle: "Integration",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "item-1",
                    title: "First milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 1),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 1,
                    taskType: nil
                ),
                GuideItem(
                    id: "item-2",
                    title: "Second milestone",
                    scheduleRule: ScheduleRule(
                        distance: DateComponents(day: 14),
                        windowDuration: .components(DateComponents(day: 7))
                    ),
                    sortOrder: 2,
                    taskType: nil
                )
            ]
        )

        try await db.collection("users").document(authUser.uid).setData([
            "uid": authUser.uid,
            "email": email,
            "onboarded": true,
            "family_id": familyId,
            "member_id": parentId,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        let familyRef = db.collection("family").document(familyId)
        try await familyRef.setData([
            "created_by": authUser.uid,
            "user_ids": [authUser.uid],
            "active_parent_user_ids": [authUser.uid],
            "archived_parent_user_ids": [],
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await familyRef.collection("members").document(parentId).setData([
            "name": "Parent",
            "role": MemberRole.parent.rawValue,
            "gender": "female",
            "user_id": authUser.uid,
            "is_born": true,
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])
        try await familyRef.collection("members").document(childId).setData([
            "name": "Child",
            "role": MemberRole.child.rawValue,
            "gender": "unspecified",
            "is_born": true,
            "birth_date": Timestamp(date: Date(timeIntervalSince1970: 1_704_067_200)),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp()
        ])

        let repo = TodoRepository()
        let anchorDate = Date(timeIntervalSince1970: 1_704_067_200)
        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate,
            actorMemberId: parentId
        )

        let subscriptionId = "\(guideId)__\(childId)"
        let todoIds = guide.items.map { "\(subscriptionId)__\($0.id)" }
        let activityId = "\(subscriptionId)__subscribed"
        let subscriptionRef = familyRef.collection("guideSubscriptions").document(subscriptionId)
        let activityRef = familyRef.collection("activities").document(activityId)
        let firstSubscription = try #require(try await subscriptionRef.getDocument(source: .server).data())
        var firstTodos: [[String: Any]] = []
        for todoId in todoIds {
            firstTodos.append(try #require(try await familyRef.collection("todos").document(todoId).getDocument(source: .server).data()))
        }
        let firstActivity = try #require(try await activityRef.getDocument(source: .server).data())

        #expect(firstSubscription["guide_id"] as? String == guideId)
        #expect(firstSubscription["guide_document_id"] as? String == guideId)
        #expect(firstSubscription["subject_kind"] as? String == SubjectKind.member.rawValue)
        #expect(firstSubscription["subject_member_id"] as? String == childId)
        #expect((firstSubscription["anchor_ref"] as? [String: Any])?["owner_member_id"] as? String == childId)
        #expect((firstSubscription["anchor_ref"] as? [String: Any])?["kind"] as? String == AnchorKind.birthDate.rawValue)
        #expect(firstSubscription["guide_version"] as? Int == 1)
        #expect(firstSubscription["unsubscribed_at"] is NSNull)

        for (index, data) in firstTodos.enumerated() {
            #expect(data["guide_id"] as? String == guideId)
            #expect(data["source_guide_id"] as? String == guideId)
            #expect(data["source_guide_item_id"] as? String == guide.items[index].id)
            #expect(data["subscription_id"] as? String == subscriptionId)
            #expect(data["subject_kind"] as? String == SubjectKind.member.rawValue)
            #expect(data["subject_member_id"] as? String == childId)
            #expect(data["updated_by"] as? String == parentId)
            #expect(data["status"] as? String == TodoStatus.pending.rawValue)
            #expect(data["precision"] as? String == Precision.week.rawValue)
        }
        #expect(firstActivity["action"] as? String == TodoActivityAction.subscriptionSubscribed.rawValue)
        #expect(firstActivity["created_by"] as? String == parentId)
        #expect(firstActivity["target_todo_ids"] as? [String] == todoIds)

        try await repo.createFromGuide(
            familyId: familyId,
            guide: guide,
            memberId: childId,
            anchorDate: anchorDate.addingTimeInterval(86_400),
            actorMemberId: parentId
        )

        let secondSubscription = try #require(try await subscriptionRef.getDocument(source: .server).data())
        var secondTodos: [[String: Any]] = []
        for todoId in todoIds {
            secondTodos.append(try #require(try await familyRef.collection("todos").document(todoId).getDocument(source: .server).data()))
        }
        let secondActivity = try #require(try await activityRef.getDocument(source: .server).data())
        #expect(try await familyRef.collection("guideSubscriptions").getDocuments(source: .server).documents.count == 1)
        #expect(try await familyRef.collection("todos").getDocuments(source: .server).documents.count == guide.items.count)
        #expect(try await familyRef.collection("activities").getDocuments(source: .server).documents.count == 1)
        #expect(secondSubscription["guide_id"] as? String == firstSubscription["guide_id"] as? String)
        #expect(secondSubscription["subject_member_id"] as? String == firstSubscription["subject_member_id"] as? String)
        #expect((secondSubscription["anchor_ref"] as? [String: Any])?["owner_member_id"] as? String == (firstSubscription["anchor_ref"] as? [String: Any])?["owner_member_id"] as? String)
        #expect((secondSubscription["anchor_ref"] as? [String: Any])?["kind"] as? String == (firstSubscription["anchor_ref"] as? [String: Any])?["kind"] as? String)
        #expect(secondTodos.map { $0["source_guide_item_id"] as? String } == firstTodos.map { $0["source_guide_item_id"] as? String })
        #expect(secondTodos.map { $0["updated_by"] as? String } == firstTodos.map { $0["updated_by"] as? String })
        #expect(secondActivity["created_by"] as? String == firstActivity["created_by"] as? String)
        #expect(secondActivity["target_todo_ids"] as? [String] == todoIds)
        #expect(secondSubscription["unsubscribed_at"] is NSNull)
    }
}

private struct GuideCreationEmulatorSkip: Error, CustomStringConvertible {
    let description = "Firebase emulator not reachable — skipping Guide creation integration tests"
}
