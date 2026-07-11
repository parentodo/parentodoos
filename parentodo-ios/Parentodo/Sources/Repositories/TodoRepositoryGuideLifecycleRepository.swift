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
    /// Apply the server-authoritative unsubscribe operation to every subscription.
    /// The group is validated before the first request and all valid requests are
    /// attempted, so a retry can converge after a later subscription failed.
    func unsubscribeGuide(familyId: String, guide: GuideRecord) async throws {
        let subscriptions = try validateGuideSubscriptionGroup(guide)
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        let failures = await applyGuideSubscriptions(subscriptions, familyId: familyId, verify: { $0.unsubscribedAt != nil }) { subscription in
            try await api.unsubscribeGuide(
                guideId: subscription.guideId,
                subjectMemberId: subscription.subjectMemberId ?? "",
                expectedSubscriptionUpdatedAt: subscription.revisionDate
            )
        }
        guard failures.isEmpty else { throw GuideLifecycleMutationError.subscriptionFailures(failures) }
    }

    /// Approve a pending guide version through the server callable. Guide Todo
    /// migration is intentionally not performed on the client.
    func approveGuideUpgrade(familyId: String, guide: GuideRecord, toVersion: Int) async throws {
        let subscriptions = try validateGuideSubscriptionGroup(guide)
        guard let api = lifecycleAPI else { throw TodoRepositoryMutationError.storeUnavailable }
        let failures = await applyGuideSubscriptions(
            subscriptions,
            familyId: familyId,
            verify: { $0.guideVersion == toVersion && $0.pendingUpgradeTo == nil }
        ) { subscription in
            try await api.upgradeGuide(
                guideId: subscription.guideId,
                subjectMemberId: subscription.subjectMemberId ?? "",
                toVersion: toVersion,
                expectedSubscriptionUpdatedAt: subscription.revisionDate
            )
        }
        guard failures.isEmpty else { throw GuideLifecycleMutationError.subscriptionFailures(failures) }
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
                  ids.insert(subscription.id).inserted
            else {
                throw GuideLifecycleMutationError.invalidSubscriptionGroup(
                    "Guide subscription group contains a malformed or memberless subscription."
                )
            }
        }
        return guide.guideSubscriptions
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
