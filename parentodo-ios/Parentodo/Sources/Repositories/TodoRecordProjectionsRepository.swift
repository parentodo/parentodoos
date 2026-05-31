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
        }
    }
}

extension GuideRecord {
    /// One subscription per Guide × Member pair. Legacy guide docs stored member
    /// ids as an array; repository callers can project that document into the
    /// new domain contract without changing the Firestore shape in-place.
    var guideSubscriptions: [GuideSubscription] {
        if !subscriptions.isEmpty {
            return subscriptions
        }
        return assignedMemberIds.map { memberId in
            GuideSubscription(
                id: "\(id):\(memberId)",
                guideId: sourceGuideId,
                subjectKind: .member,
                subjectMemberId: memberId,
                anchorRef: AnchorRef(memberId: memberId, kind: AnchorKind(anchorType: anchorType)),
                guideVersion: guideVersion,
                startedAt: createdAt ?? Date(timeIntervalSince1970: 0),
                unsubscribedAt: unsubscribedAt,
                pendingUpgradeTo: pendingUpgradeTo
            )
        }
    }
}

extension Todo {
    func replacingTaskType(_ taskType: TaskType) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            guideItemId: guideItemId,
            subscriptionId: subscriptionId,
            title: title,
            assignedMemberId: assignedMemberId,
            subjectKindOverride: subjectKindOverride,
            subjectMemberIdOverride: subjectMemberIdOverride,
            anchorRef: anchorRef,
            anchorOffset: anchorOffset,
            scheduleRule: scheduleRule,
            shiftIntent: shiftIntent,
            guideVersion: guideVersion,
            userDeltaDays: userDeltaDays,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: dueAt,
            memo: memo,
            status: status,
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
        subjectKindOverride ?? ((subjectMemberIdOverride ?? assignedMemberId) == nil ? .family : .member)
    }

    var subjectMemberId: String? {
        guard subjectKind == .member else { return nil }
        return subjectMemberIdOverride ?? assignedMemberId
    }

    /// Contract projection used by repository boundaries and validators while
    /// Firestore migration remains backward-compatible with legacy fields.
    var persistenceContract: TodoContract {
        TodoContract(
            id: id,
            guideId: guideId,
            guideItemId: guideItemId,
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
            title: title,
            guideId: guideId,
            guideItemId: guideItemId,
            subscriptionId: subscriptionId,
            subjectKind: subjectKind,
            subjectMemberId: subjectMemberId,
            status: status,
            windowStart: Date.fromISODateString(windowStart) ?? Self.fallbackSnapshotDate,
            windowEnd: Date.fromISODateString(windowEnd) ?? Self.fallbackSnapshotDate,
            precision: precision,
            dueAt: dueAt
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
