import Foundation

// MARK: - Data model policy projections

extension AnchorKind {
    init(anchorType: AnchorType) {
        switch anchorType {
        case .birthDate:
            self = .birthDate
        case .dueDate:
            self = .dueDate
        case .schoolEntryDate:
            self = .schoolEntryDate
        case .weddingDate:
            self = .weddingDate
        }
    }
}

extension AnchorType {
    init(anchorKind: AnchorKind) {
        switch anchorKind {
        case .birthDate:
            self = .birthDate
        case .dueDate:
            self = .dueDate
        case .schoolEntryDate:
            self = .schoolEntryDate
        case .weddingDate:
            self = .weddingDate
        }
    }
}

extension GuideRecord {
    /// Guide subscriptions are the authoritative Phase 1 guide-member lifecycle
    /// records. Legacy guide assignee arrays are intentionally ignored.
    var guideSubscriptions: [GuideSubscription] {
        subscriptions
    }
}

extension Todo {
    func replacingTaskType(_ taskType: TaskType) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKindOverride: subjectKindOverride,
            subjectMemberIdOverride: subjectMemberIdOverride,
            anchorRef: anchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            guideVersion: guideVersion,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt,
            memo: memo,
            status: status,
            updatedBy: updatedBy,
            completedBy: completedBy,
            completedAt: completedAt,
            taskType: taskType,
            createdAt: createdAt,
            archivedAt: archivedAt,
            archivedBy: archivedBy,
            deletedAt: deletedAt,
            pendingPurgeAt: pendingPurgeAt
        )
    }

    var subjectKind: SubjectKind {
        subjectKindOverride ?? (subjectMemberIdOverride == nil ? .family : .member)
    }

    var subjectMemberId: String? {
        guard subjectKind == .member else { return nil }
        return subjectMemberIdOverride
    }

    /// Contract projection used by repository boundaries and validators while
    /// Firestore migration remains backward-compatible with legacy fields.
    var persistenceContract: TodoContract {
        TodoContract(
            id: id,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            anchorRef: resolvedAnchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: resolvedShiftIntent,
            status: status
        )
    }

    var activitySnapshot: TodoSnapshot {
        TodoSnapshot(
            todoId: id,
            title: title,
            status: status,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            shiftIntent: resolvedShiftIntent,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            guideId: guideId,
            guideVersion: guideVersion,
            subscriptionId: subscriptionId,
            updatedBy: updatedBy,
            completedBy: completedBy,
            completedAt: completedAt
        )
    }

    private var resolvedAnchorRef: AnchorRef? {
        if let anchorRef { return anchorRef }
        guard scheduleRule != nil, let subjectMemberId else { return nil }
        return AnchorRef(memberId: subjectMemberId, kind: AnchorKind.birthDate)
    }

    private var resolvedShiftIntent: ShiftIntent {
        if let shiftIntent { return shiftIntent }
        let start = Date.fromISODateString(windowStart) ?? Self.fallbackSnapshotDate
        let end = Date.fromISODateString(windowEnd) ?? start
        return .pinned(windowStart: start, windowEnd: end, precision: precision)
    }

    private static var fallbackSnapshotDate: Date {
        Date(timeIntervalSince1970: 0)
    }
}
