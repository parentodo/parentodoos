import Foundation

// MARK: - Todo lifecycle UI actions

extension FamilyDataStore {
    func archiveTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "archiveTodo",
            transition: { service, todo, actor, now, _ in
                try service.archive(todo: todo, actorMemberId: actor, now: now)
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.archiveTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func softDeleteTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "softDeleteTodo",
            transition: { service, todo, actor, now, protected in
                try service.softDelete(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.softDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func restoreTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "restoreTodo",
            transition: { service, todo, actor, now, protected in
                try service.restore(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.restoreTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func undoDeleteTodo(_ id: String) {
        runLifecycleMutation(
            id,
            logName: "undoDeleteTodo",
            transition: { service, todo, actor, now, protected in
                try service.undoDelete(
                    todo: todo,
                    actorMemberId: actor,
                    now: now,
                    archivedMemberProtected: protected
                )
            },
            persist: { repo, familyId, todoId, actor in
                try await repo.undoDeleteTodo(familyId: familyId, todoId: todoId, actorMemberId: actor)
            }
        )
    }

    func permanentlyDeleteTodo(_ id: String, now: Date = Date()) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
            let todo = todos[index]
            let archivedMemberProtected = todo.subjectMemberId.map { memberId in
                members.first { $0.id == memberId }?.isArchived == true
            } ?? false
            let isEligible = try TodoStatusTransitionService().isPurgeEligible(
                todo: todo,
                now: now,
                archivedMemberProtected: archivedMemberProtected
            )
            guard isEligible else {
                lastError = "Permanent delete is available after the undo window ends."
                return
            }
        } catch {
            lastError = error.localizedDescription
            return
        }

        let removedTodo = todos.remove(at: index)
        Task {
            do {
                try await todoRepo.permanentlyDeleteTodo(
                    familyId: familyId,
                    todoId: id,
                    actorMemberId: actorMemberId
                )
            } catch {
                todos.insert(removedTodo, at: min(index, todos.count))
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] permanentlyDeleteTodo error: \(error)")
            }
        }
    }

    private func runLifecycleMutation(
        _ id: String,
        logName: String,
        transition: (
            TodoStatusTransitionService,
            Todo,
            String,
            Date,
            Bool
        ) throws -> TodoLifecycleTransition,
        persist: @escaping (TodoRepositoryProtocol, String, String, String) async throws -> Void
    ) {
        guard let familyId,
              let index = todos.firstIndex(where: { $0.id == id }) else { return }

        lastError = nil
        let actorMemberId: String
        do {
            actorMemberId = try currentActorMemberId()
        } catch {
            lastError = error.localizedDescription
            return
        }

        let previousTodo = todos[index]
        let lifecycleTransition: TodoLifecycleTransition
        do {
            let archivedMemberProtected = isArchivedMemberProtected(previousTodo)
            lifecycleTransition = try transition(
                TodoStatusTransitionService(),
                previousTodo,
                actorMemberId,
                Date(),
                archivedMemberProtected
            )
        } catch {
            lastError = error.localizedDescription
            return
        }
        todos[index] = lifecycleTransition.todo

        Task {
            do {
                try await persist(todoRepo, familyId, id, actorMemberId)
            } catch {
                todos[index] = previousTodo
                lastError = error.localizedDescription
                CrashLogger.debugLog("[FamilyDataStore] \(logName) error: \(error)")
            }
        }
    }

    private func isArchivedMemberProtected(_ todo: Todo) -> Bool {
        guard let memberId = todo.subjectMemberId else { return false }
        return members.first { $0.id == memberId }?.isArchived == true
    }
}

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
        let actorMemberId = try actorMemberId(for: userId)
        let related = todos.filter { $0.subjectMemberId == memberId && $0.status.isActive }
        let service = TodoStatusTransitionService()
        let updates = try related.map { todo in
            let transition = try service.archive(todo: todo, actorMemberId: actorMemberId, now: archivedAt)
            var fields = transition.fields
            fields["archive_reason"] = reason
            fields.removeValue(forKey: "updated_at")
            fields.removeValue(forKey: "updated_by")
            return (todoId: todo.id, fields: fields)
        }

        try await familyRepo.archiveMember(familyId: familyId, memberId: memberId, userId: userId, reason: reason)

        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: archivedAt, archivedBy: userId) : $0
        }
        if !updates.isEmpty {
            try await todoRepo.batchUpdateTodos(
                familyId: familyId,
                updates: updates,
                actorMemberId: actorMemberId
            )
        }
        for index in todos.indices where todos[index].subjectMemberId == memberId && todos[index].status.isActive {
            todos[index] = try service.archive(todo: todos[index], actorMemberId: actorMemberId, now: archivedAt).todo
        }
    }

    func restoreMember(memberId: String, restoreTodos: Bool) async throws {
        guard let familyId else { return }
        guard restoreTodos else {
            try await familyRepo.restoreMember(familyId: familyId, memberId: memberId)
            members = members.map {
                $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
            }
            return
        }

        let actorMemberId = try currentActorMemberId()
        let related = todos.filter { $0.subjectMemberId == memberId && $0.status == .archived }
        let service = TodoStatusTransitionService()
        let restoredAt = Date()
        let updates = try related.map { todo in
            let transition = try service.restore(todo: todo, actorMemberId: actorMemberId, now: restoredAt)
            var fields = transition.fields
            fields["archive_reason"] = NSNull()
            fields.removeValue(forKey: "updated_at")
            fields.removeValue(forKey: "updated_by")
            return (todoId: todo.id, fields: fields)
        }

        try await familyRepo.restoreMember(familyId: familyId, memberId: memberId)
        members = members.map {
            $0.id == memberId ? $0.lifecycleCopy(archivedAt: nil, archivedBy: nil) : $0
        }

        if !updates.isEmpty {
            try await todoRepo.batchUpdateTodos(
                familyId: familyId,
                updates: updates,
                actorMemberId: actorMemberId
            )
        }
        for index in todos.indices where todos[index].subjectMemberId == memberId && todos[index].status == .archived {
            todos[index] = try service.restore(todo: todos[index], actorMemberId: actorMemberId, now: restoredAt).todo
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
