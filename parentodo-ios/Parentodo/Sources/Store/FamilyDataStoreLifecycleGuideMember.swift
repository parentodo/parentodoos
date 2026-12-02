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
        let member = try await memberForRestore(memberId, familyId: familyId)
        let reply: MemberRestoreReply
        do {
            reply = try await familyRepo.restoreMember(
                familyId: familyId,
                memberId: memberId,
                restoreTodos: restoreTodos,
                expectedMemberRevision: member.revision
            )
        } catch {
            // A refused call or a lost reply can leave the server ahead of the mirror.
            await refreshMember(memberId, familyId: familyId)
            throw error
        }
        // A replay may answer for an older restore while the Member is archived again, so only the re-read can say.
        if reply == .restored {
            members = members.map {
                $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
            }
        }
        let reread = await refreshMember(memberId, familyId: familyId)
        let restoreShown = try restoreIsShown(memberId, reply: reply, reread: reread)
        guard restoreTodos, restoreShown else { return }
        mirrorRestoredTodos(of: memberId)
    }

    private func memberForRestore(_ memberId: String, familyId: String) async throws -> FamilyMemberInfo {
        if membersWithUnreadRevision.contains(memberId) {
            try await readServerMember(memberId, familyId: familyId)
        }
        guard !membersWithUnreadRevision.contains(memberId),
              let member = members.first(where: { $0.id == memberId }) else {
            throw FamilyDataStoreLifecycleError.memberUnavailable
        }
        return member
    }

    private func mirrorRestoredTodos(of memberId: String) {
        guard let actorMemberId = try? currentActorMemberId() else { return }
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

    /// An unconfirmed reply whose re-read still shows the Member archived restored nothing, so the caller must say so.
    private func restoreIsShown(_ memberId: String, reply: MemberRestoreReply, reread: Bool) throws -> Bool {
        let isArchived = members.first(where: { $0.id == memberId })?.isArchived
        if reply == .unconfirmed, reread, isArchived == true {
            throw MemberRestoreError.notRestored
        }
        return reply == .restored && isArchived == false
    }

    /// Members have no listener, and the next restore must name the revision the server holds now. A replayed
    /// restore reports an old revision while the Member may be archived again, so the server's copy wins.
    /// A failed re-read keeps the mirror but marks its revision unread, so the next restore reads it first.
    /// Returns whether the server's copy replaced the mirror.
    @discardableResult
    private func refreshMember(_ memberId: String, familyId: String) async -> Bool {
        do {
            return try await readServerMember(memberId, familyId: familyId)
        } catch {
            membersWithUnreadRevision.insert(memberId)
            CrashLogger.debugLog("[FamilyDataStore] Member refresh error: \(error)")
            return false
        }
    }

    /// The server, not the cache: a cached copy from before the call would undo the restore just shown.
    @discardableResult
    private func readServerMember(_ memberId: String, familyId: String) async throws -> Bool {
        let fetched = try await todoRepo.fetchMembersFromServer(familyId: familyId)
        guard self.familyId == familyId, let member = fetched.first(where: { $0.id == memberId }) else { return false }
        members = members.map { $0.id == memberId ? member : $0 }
        membersWithUnreadRevision.remove(memberId)
        return true
    }

    /// Corrects a Member's birth date through the repository with the Member's own anchors (U23).
    func correctMemberBirthDate(memberId: String, birthDate: Date) async throws {
        guard let familyId,
              !familyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let member = members.first(where: { $0.id == memberId }) else {
            throw FamilyDataStoreLifecycleError.familyUnavailable
        }
        try await familyRepo.updateMemberBirthDate(
            familyId: familyId,
            memberId: memberId,
            birthDate: birthDate,
            anchors: member.anchors
        )
    }

    func departParent(memberId: String, userId: String) async throws {
        guard let familyId, !familyId.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw FamilyDataStoreLifecycleError.familyUnavailable
        }
        try await familyRepo.departParent(
            familyId: familyId,
            memberId: memberId,
            userId: userId
        )
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: Date(), archivedBy: userId) : $0
        }
        // The server only lets a parent leave as themself and always unlinks their family.
        self.familyId = nil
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

enum MemberRestoreError: LocalizedError, Equatable {
    /// The server replayed an older restore and the Member is still archived.
    case notRestored

    var errorDescription: String? { ErrorText.memberNotRestored }
}
