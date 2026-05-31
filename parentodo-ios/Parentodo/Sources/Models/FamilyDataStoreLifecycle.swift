import Foundation

// MARK: - Guide/member lifecycle UI actions

extension FamilyDataStore {

    func unsubscribeGuide(_ guide: GuideRecord) async throws {
        guard let familyId else { return }
        let archivedAt = Date()
        let subscriptionIds = Set(guide.guideSubscriptions.map(\.id))
        try await todoRepo.unsubscribeGuide(familyId: familyId, guide: guide)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(unsubscribedAt: archivedAt, clearsPendingUpgrade: true)
                : $0
        }
        for index in todos.indices
        where subscriptionIds.contains(todos[index].subscriptionId ?? "") && todos[index].status.isActive {
            todos[index].status = .archived
        }
    }

    func approveGuideUpgrade(_ guide: GuideRecord) async throws {
        guard let familyId, let version = guide.pendingUpgradeTo else { return }
        try await todoRepo.approveGuideUpgrade(familyId: familyId, guide: guide, toVersion: version)
        activeGuides = activeGuides.map {
            $0.id == guide.id
                ? $0.lifecycleCopy(guideVersion: version, clearsPendingUpgrade: true)
                : $0
        }
    }

    func archiveMember(memberId: String, by userId: String, reason: String = "memberArchived") async throws {
        guard let familyId else { return }
        let archivedAt = Date()
        try await familyRepo.archiveMember(familyId: familyId, memberId: memberId, userId: userId, reason: reason)

        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: archivedAt, archivedBy: userId) : $0
        }

        let related = todos.filter { $0.subjectMemberId == memberId && $0.status.isActive }
        let updates = related.map { todo in
            (
                todoId: todo.id,
                fields: [
                    "status": TodoStatus.archived.rawValue,
                    "archived_at": archivedAt,
                    "archived_by": userId,
                    "archive_reason": reason
                ] as [String: Any]
            )
        }
        if !updates.isEmpty {
            try await todoRepo.batchUpdateTodos(familyId: familyId, updates: updates)
        }
        for index in todos.indices where todos[index].subjectMemberId == memberId && todos[index].status.isActive {
            todos[index].status = .archived
        }
    }

    func restoreMember(memberId: String, restoreTodos: Bool) async throws {
        guard let familyId else { return }
        try await familyRepo.restoreMember(familyId: familyId, memberId: memberId)
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
        }

        guard restoreTodos else { return }
        let related = todos.filter { $0.subjectMemberId == memberId && $0.status == .archived }
        let updates = related.map { todo in
            (
                todoId: todo.id,
                fields: [
                    "status": TodoStatus.pending.rawValue,
                    "archived_at": NSNull(),
                    "archived_by": NSNull(),
                    "archive_reason": NSNull()
                ] as [String: Any]
            )
        }
        if !updates.isEmpty {
            try await todoRepo.batchUpdateTodos(familyId: familyId, updates: updates)
        }
        for index in todos.indices where todos[index].subjectMemberId == memberId && todos[index].status == .archived {
            todos[index].status = .pending
        }
    }

    func requestFamilyDeletion(by userId: String, confirmationName: String) async throws {
        guard let familyId else { return }
        try await familyRepo.markFamilyPendingDeletion(
            familyId: familyId,
            userId: userId,
            confirmationName: confirmationName
        )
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
            assignedMemberIds: assignedMemberIds,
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
            userId: userId
        )
    }
}
