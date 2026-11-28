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
        let service = TodoStatusTransitionService()
        // A member archive retires every live Todo, so done and skipped rows leave the parent surfaces too.
        let archivedTodos = try Dictionary(uniqueKeysWithValues: todos
            .filter { $0.subjectMemberId == memberId && !$0.status.isRemoved }
            .map { todo in
                (todo.id, try service.archive(todo: todo, actorMemberId: actorMemberId, now: archivedAt).todo)
            })

        try await familyRepo.archiveMember(familyId: familyId, memberId: memberId, userId: userId, reason: reason)

        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: archivedAt, archivedBy: userId) : $0
        }
        todos = todos.map { archivedTodos[$0.id] ?? $0 }
        await refreshMember(memberId, familyId: familyId)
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
        await refreshMember(memberId, familyId: familyId)
        guard restoreTodos, let actorMemberId = try? currentActorMemberId() else { return }
        let restoredAt = Date()
        let service = TodoStatusTransitionService()
        let anchors = restoreAnchorDates(for: todos)
        // The server restores the same rows; mirroring it returns the list and counts without a snapshot.
        todos = todos.map { todo in
            guard todo.subjectMemberId == memberId,
                  let restored = try? service.restore(
                      todo: todo,
                      actorMemberId: actorMemberId,
                      now: restoredAt,
                      anchor: anchors[todo.id]
                  ).todo
            else { return todo }
            return restored
        }
    }

    /// Members have no listener, and the next restore must name the revision the server holds now. A replayed
    /// restore reports an old revision while the Member may be archived again, so the server's copy wins.
    private func refreshMember(_ memberId: String, familyId: String) async {
        do {
            let fetched = try await todoRepo.fetchMembers(familyId: familyId)
            guard self.familyId == familyId, let member = fetched.first(where: { $0.id == memberId }) else { return }
            members = members.map { $0.id == memberId ? member : $0 }
        } catch {
            CrashLogger.debugLog("[FamilyDataStore] Member refresh error: \(error)")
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
                    approvedAt: guideVersion == nil ? subscription.approvedAt : Date(),
                    anchor: subscription.anchor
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
            birthCivilDate: birthCivilDate,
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
