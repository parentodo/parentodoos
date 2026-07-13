import Foundation

// MARK: - Guide/member lifecycle UI actions

extension FamilyDataStore {
    func unsubscribeGuide(_ guide: GuideRecord) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        let unsubscribedAt = Date()
        try await todoRepo.unsubscribeGuide(familyId: familyId, guide: guide)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(unsubscribedAt: unsubscribedAt, clearsPendingUpgrade: true)
                : $0
        }
    }

    func approveGuideUpgrade(_ guide: GuideRecord) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        guard let version = guide.pendingUpgradeTo else {
            throw FamilyDataStoreLifecycleError.guideUpgradeUnavailable
        }
        try await todoRepo.approveGuideUpgrade(familyId: familyId, guide: guide, toVersion: version)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(guideVersion: version, clearsPendingUpgrade: true)
                : $0
        }
    }

    func archiveMember(memberId: String, by userId: String, reason: String = "memberArchived") async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        let archivedAt = Date()
        let actorMemberId = try actorMemberId(for: userId)
        let related = todos.filter { $0.subjectMemberId == memberId && $0.status.isActive }
        let service = TodoStatusTransitionService()
        let archivedTodos = try related.map {
            (id: $0.id, todo: try service.archive(todo: $0, actorMemberId: actorMemberId, now: archivedAt).todo)
        }

        try await familyRepo.archiveMember(familyId: familyId, memberId: memberId, userId: userId, reason: reason)

        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: archivedAt, archivedBy: userId) : $0
        }
        for index in todos.indices
        where todos[index].subjectMemberId == memberId && todos[index].status.isActive {
            if let archived = archivedTodos.first(where: { $0.id == todos[index].id })?.todo {
                todos[index] = archived
            }
        }
    }

    func restoreMember(memberId: String, restoreTodos: Bool) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        guard let member = members.first(where: { $0.id == memberId }) else {
            throw FamilyDataStoreLifecycleError.memberUnavailable
        }
        try await familyRepo.restoreMember(
            familyId: familyId,
            memberId: memberId,
            restoreTodos: restoreTodos,
            expectedMemberRevision: member.revision
        )
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
        }
    }

    func departParent(memberId: String, userId: String) async throws {
        guard let familyId else { throw FamilyDataStoreLifecycleError.familyUnavailable }
        try await familyRepo.departParent(
            familyId: familyId,
            memberId: memberId,
            userId: userId
        )
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: Date(), archivedBy: userId) : $0
        }
        if !members.contains(where: { $0.isParent && !$0.isArchived }) {
            self.familyId = nil
        }
    }
}

private extension GuideRecord {
    func lifecycleCopy(
        guideVersion: Int? = nil,
        unsubscribedAt: Date? = nil,
        clearsPendingUpgrade: Bool = false
    ) -> GuideRecord {
        GuideRecord(
            id: id,
            sourceGuideId: sourceGuideId,
            anchorType: anchorType,
            guideVersion: guideVersion ?? self.guideVersion,
            createdAt: createdAt,
            updatedAt: Date(),
            unsubscribedAt: unsubscribedAt ?? self.unsubscribedAt,
            pendingUpgradeTo: clearsPendingUpgrade ? nil : self.pendingUpgradeTo,
            subscriptions: guideSubscriptions.map { subscription in
                GuideSubscription(
                    id: subscription.id,
                    guideId: subscription.guideId,
                    subjectKind: subscription.subjectKind,
                    subjectMemberId: subscription.subjectMemberId,
                    anchorRef: subscription.anchorRef,
                    guideVersion: guideVersion ?? subscription.guideVersion,
                    startedAt: subscription.startedAt,
                    unsubscribedAt: unsubscribedAt ?? subscription.unsubscribedAt,
                    pendingUpgradeTo: clearsPendingUpgrade ? nil : subscription.pendingUpgradeTo,
                    approvedAt: guideVersion == nil ? subscription.approvedAt : Date()
                )
            }
        )
    }
}

private extension FamilyMemberInfo {
    func lifecycleCopy(archivedAt: Date?, archivedBy: String?) -> FamilyMemberInfo {
        FamilyMemberInfo(
            id: id,
            name: name,
            role: role,
            gender: gender,
            isBorn: isBorn,
            birthDate: birthDate,
            anchors: anchors,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            scheduledHardDeleteAt: scheduledHardDeleteAt,
            userId: userId,
            revision: revision
        )
    }
}
