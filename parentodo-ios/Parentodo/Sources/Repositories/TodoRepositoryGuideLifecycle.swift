import Foundation
import FirebaseFirestore

// MARK: - Guide lifecycle operations

/// Evidence for one subscription that failed during a group lifecycle mutation.
struct GuideSubscriptionMutationFailure: Equatable, Sendable {
    let subscriptionId: String
    let guideId: String
    let memberId: String
    let errorDescription: String
}

enum GuideLifecycleMutationError: Error, Equatable, Sendable {
    case invalidSubscriptionGroup(String)
    case subscriptionFailures([GuideSubscriptionMutationFailure])
}

extension TodoRepository {
    /// Persist each unsubscribe intent before asking the lifecycle API to apply it.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        let subscriptions = try validateGuideSubscriptionGroup(guide)
        let actorUID = try requiredOperationActorUID()
        let actorMemberId = try await requiredOperationActorMemberID(
            familyId: familyId,
            actorUID: actorUID
        )
        let operations = try guideOperationsBySubscriptionID(
            familyId: familyId,
            subscriptions: subscriptions,
            actorUID: actorUID
        ) { subscription in
            .guideUnsubscribe(
                TodoGuideUnsubscribePayload(
                    subscriptionId: subscription.id,
                    subjectMemberId: subscription.subjectMemberId ?? "",
                    guideId: subscription.guideId,
                    guideVersion: subscription.guideVersion,
                    actorMemberId: actorMemberId,
                    expectedSubscriptionUpdatedAt: subscription.revisionDate
                )
            )
        }
        let failures = await applyGuideSubscriptions(
            subscriptions,
            familyId: familyId,
            verify: { $0.unsubscribedAt != nil },
            operation: { subscription in
                guard let operation = operations[subscription.id] else {
                    throw TodoRepositoryMutationError.invalidPayload
                }
                _ = try await enqueueAndReplay(operation)
            }
        )
        guard failures.isEmpty else {
            throw GuideLifecycleMutationError.subscriptionFailures(failures)
        }
    }

    /// Persist each upgrade intent before asking the lifecycle API to apply it.
    func approveGuideUpgrade(
        familyId: String,
        guide: GuideRecord,
        toVersion: Int
    ) async throws {
        let subscriptions = try validateGuideSubscriptionGroup(guide)
        let actorUID = try requiredOperationActorUID()
        let actorMemberId = try await requiredOperationActorMemberID(
            familyId: familyId,
            actorUID: actorUID
        )
        let operations = try guideOperationsBySubscriptionID(
            familyId: familyId,
            subscriptions: subscriptions,
            actorUID: actorUID
        ) { subscription in
            .guideUpgrade(
                TodoGuideUpgradePayload(
                    subscriptionId: subscription.id,
                    subjectMemberId: subscription.subjectMemberId ?? "",
                    guideId: subscription.guideId,
                    guideVersion: subscription.guideVersion,
                    toVersion: toVersion,
                    actorMemberId: actorMemberId,
                    expectedSubscriptionUpdatedAt: subscription.revisionDate
                )
            )
        }
        let failures = await applyGuideSubscriptions(
            subscriptions,
            familyId: familyId,
            verify: { $0.guideVersion == toVersion && $0.pendingUpgradeTo == nil },
            operation: { subscription in
                guard let operation = operations[subscription.id] else {
                    throw TodoRepositoryMutationError.invalidPayload
                }
                _ = try await enqueueAndReplay(operation)
            }
        )
        guard failures.isEmpty else {
            throw GuideLifecycleMutationError.subscriptionFailures(failures)
        }
    }

    private func validateGuideSubscriptionGroup(_ guide: GuideRecord) throws -> [GuideSubscription] {
        guard !guide.guideSubscriptions.isEmpty else {
            throw GuideLifecycleMutationError.invalidSubscriptionGroup("Guide subscription group is empty.")
        }
        var ids = Set<String>()
        for subscription in guide.guideSubscriptions {
            guard !subscription.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  !subscription.guideId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  subscription.subjectKind == .member,
                  let memberId = subscription.subjectMemberId,
                  !memberId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                  subscription.guideVersion > 0,
                  ids.insert(subscription.id).inserted
            else {
                throw GuideLifecycleMutationError.invalidSubscriptionGroup(
                    "Guide subscription group contains a malformed or memberless subscription."
                )
            }
        }
        return guide.guideSubscriptions
    }

    private func guideOperationsBySubscriptionID(
        familyId: String,
        subscriptions: [GuideSubscription],
        actorUID: String,
        payload: (GuideSubscription) -> TodoMutationPayload
    ) throws -> [String: TodoMutationOperation] {
        var operations: [String: TodoMutationOperation] = [:]
        for subscription in subscriptions {
            let operation = TodoMutationOperation(
                familyId: familyId,
                actorUID: actorUID,
                payload: payload(subscription),
                createdAt: clock()
            )
            guard operation.isValidForPersistence else {
                throw TodoRepositoryMutationError.invalidPayload
            }
            operations[subscription.id] = operation
        }
        return operations
    }
    private func applyGuideSubscriptions(
        _ subscriptions: [GuideSubscription],
        familyId: String,
        verify: @escaping (GuideSubscription) -> Bool,
        operation: (GuideSubscription) async throws -> Void
    ) async -> [GuideSubscriptionMutationFailure] {
        var failures: [GuideSubscriptionMutationFailure] = []
        for subscription in subscriptions {
            do {
                try await operation(subscription)
            } catch TodoLifecycleAPIError.stale {
                do {
                    let records = try await fetchGuides(familyId: familyId)
                    let matches = records.flatMap(\.guideSubscriptions).filter {
                        $0.id == subscription.id &&
                        $0.guideId == subscription.guideId &&
                        $0.subjectMemberId == subscription.subjectMemberId
                    }
                    guard matches.count == 1, let current = matches.first, verify(current) else {
                        throw TodoLifecycleAPIError.stale
                    }
                } catch {
                    failures.append(GuideSubscriptionMutationFailure(
                        subscriptionId: subscription.id,
                        guideId: subscription.guideId,
                        memberId: subscription.subjectMemberId ?? "",
                        errorDescription: String(describing: error)
                    ))
                }
            } catch {
                failures.append(GuideSubscriptionMutationFailure(
                    subscriptionId: subscription.id,
                    guideId: subscription.guideId,
                    memberId: subscription.subjectMemberId ?? "",
                    errorDescription: String(describing: error)
                ))
            }
        }
        return failures
    }
}
