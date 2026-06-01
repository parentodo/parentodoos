import Foundation
@preconcurrency import FirebaseFirestore

extension TodoRepository {
    // swiftlint:disable function_parameter_count
    /// Create custom todos atomically via batch write.
    /// One todo per member. Manual todo sortOrder is unused; mixed views sort by window/createdAt.
    func createCustomTodos(
        familyId: String,
        title: String,
        memberIds: [String],
        subjectKind requestedSubjectKind: SubjectKind = .member,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        actorMemberId: String
    ) async throws {
        try TodoCreateMutationValidator.validateCustomTodoCreate(
            familyId: familyId,
            title: title,
            memberIds: memberIds,
            subjectKind: requestedSubjectKind,
            guideId: guideId,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            actorMemberId: actorMemberId
        )

        let familyRef = db.collection("family").document(familyId)
        let batch = db.batch()
        let effectiveIds: [String?] = requestedSubjectKind == .member ? memberIds.map(Optional.some) : [nil]

        for memberId in effectiveIds {
            let todoRef = familyRef.collection("todos").document()
            let data = try customTodoData(
                title: title,
                subjectKind: requestedSubjectKind,
                memberId: memberId,
                guideId: guideId,
                windowStart: windowStart,
                windowEnd: windowEnd,
                precision: precision,
                dueAt: dueAt,
                actorMemberId: actorMemberId
            )
            let subjectMemberId = requestedSubjectKind == .member ? memberId : nil
            let (startDate, endDate) = try parsePinnedWindow(start: windowStart, end: windowEnd)
            try TodoCreateMutationValidator.validateTodoDocumentCreate(
                todoId: todoRef.documentID,
                title: title,
                subjectKind: requestedSubjectKind,
                subjectMemberId: subjectMemberId,
                guideId: guideId,
                subscriptionId: nil,
                anchorRef: nil,
                anchorOffset: nil,
                scheduleRule: nil,
                shiftIntent: .pinned(windowStart: startDate, windowEnd: endDate, precision: precision),
                status: .pending
            )

            batch.setData(data, forDocument: todoRef)
            appendCreatedActivity(
                to: batch,
                familyRef: familyRef,
                todoRef: todoRef,
                data: data,
                actorMemberId: actorMemberId
            )
        }

        markMutationPersistenceStartedForTesting()
        try await batch.commit()
    }
    // swiftlint:enable function_parameter_count

    // swiftlint:disable:next function_parameter_count
    func customTodoData(
        title: String,
        subjectKind: SubjectKind,
        memberId: String?,
        guideId: String?,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        dueAt: Date?,
        actorMemberId: String
    ) throws -> [String: Any] {
        let (startDate, endDate) = try parsePinnedWindow(start: windowStart, end: windowEnd)
        let shiftIntent: ShiftIntent = .pinned(
            windowStart: startDate,
            windowEnd: endDate,
            precision: precision
        )
        return [
            "title": title,
            "subject_kind": subjectKind.rawValue,
            "subject_member_id": memberId ?? NSNull() as Any,
            "guide_id": guideId.map { $0 as Any } ?? NSNull(),
            "source_guide_id": NSNull(),
            "source_guide_item_id": NSNull(),
            "subscription_id": NSNull(),
            "guide_version": NSNull(),
            "anchor_ref": NSNull(),
            "anchor_offset": NSNull(),
            "schedule_rule": NSNull(),
            "shift_intent": encodeShiftIntent(shiftIntent),
            "sort_order": Int.max,
            "window_start": windowStart,
            "window_end": windowEnd,
            "precision": precision.rawValue,
            "due_at": dueAt.map { Timestamp(date: $0) as Any } ?? NSNull(),
            "status": TodoStatus.pending.rawValue,
            "memo": NSNull(),
            "completed_at": NSNull(),
            "archived_at": NSNull(),
            "archived_by": NSNull(),
            "deleted_at": NSNull(),
            "pending_purge_at": NSNull(),
            "previous_status": NSNull(),
            "task_type": NSNull(),
            "created_at": FieldValue.serverTimestamp(),
            "updated_at": FieldValue.serverTimestamp(),
            "updated_by": actorMemberId,
            "completed_by": NSNull()
        ]
    }

    private func appendCreatedActivity(
        to batch: WriteBatch,
        familyRef: DocumentReference,
        todoRef: DocumentReference,
        data: [String: Any],
        actorMemberId: String
    ) {
        guard let createdTodo = todoFromData(id: todoRef.documentID, data: data) else { return }
        batch.setData(
            activityData(
                action: .todoCreated,
                actorMemberId: actorMemberId,
                before: [],
                after: [createdTodo]
            ),
            forDocument: familyRef.collection("activities").document()
        )
    }

    private func parsePinnedWindow(start: String, end: String) throws -> (Date, Date) {
        try TodoCreateMutationValidator.validateWindow(start: start, end: end)
    }
}
