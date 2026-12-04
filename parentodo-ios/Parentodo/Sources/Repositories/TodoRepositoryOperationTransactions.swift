import Foundation
import FirebaseFirestore

extension TodoRepository {
    /// The device time a queued operation is sent at. A test pins it with `operationDrainClock`, else `clock`.
    func operationDrainDate() -> Date {
        if let operationDrainClock { return operationDrainClock() }
        return clock()
    }

    func drainCustomTodoCreate(
        _ operation: TodoMutationOperation,
        familyId: String
    ) async throws -> TodoMutationResult {
        guard let payload = operation.customTodoCreatePayload else {
            throw TodoRepositoryMutationError.invalidPayload
        }
        let familyRef = db.collection("family").document(familyId)
        let now = operationDrainDate()
        let window: CustomTodoResolvedWindow
        if let receiptWindow = try await customTodoReceiptWindow(
            operation: operation,
            payload: payload,
            familyRef: familyRef,
            now: now
        ) {
            window = receiptWindow
        } else {
            window = try await resolvedCustomTodoWindow(operation: operation, payload: payload, now: now)
        }
        try await writeCustomTodos(operation: operation, familyId: familyId, window: window)
        let finishedAt = clock()
        return TodoMutationResult(updatedAt: finishedAt, activityId: nil, acknowledgedAt: finishedAt)
    }

    /// Receipts are the durable server-side resolution, so a queued operation uses one whenever it
    /// still exists and is unexpired. That covers day, week and month selections at any offline age
    /// within the receipt lifetime and avoids minting a second, different window.
    private func customTodoReceiptWindow(
        operation: TodoMutationOperation,
        payload: TodoCustomTodoCreatePayload,
        familyRef: DocumentReference,
        now: Date
    ) async throws -> CustomTodoResolvedWindow? {
        let subjectMemberIds: [String?] = payload.subjectKind == .member
            ? payload.memberIds.sorted().map { Optional($0) }
            : [nil]
        var window: CustomTodoResolvedWindow?
        for subjectMemberId in subjectMemberIds {
            let todoId = CustomTodoDocumentBuilder.todoId(
                operationId: operation.id,
                subjectMemberId: subjectMemberId
            )
            let snapshot = try await familyRef.collection("customTodoReceipts").document(todoId)
                .getDocument(source: .server)
            guard let data = snapshot.data(),
                  data["actor_member_id"] as? String == operation.actorMemberId,
                  data["subject_kind"] as? String
                    == (subjectMemberId == nil ? SubjectKind.family.rawValue : SubjectKind.member.rawValue),
                  (data["subject_member_id"] as? String) == subjectMemberId,
                  let expiresAt = data["expires_at"] as? Timestamp,
                  expiresAt.dateValue() > now,
                  let receiptWindow = Self.customTodoWindow(from: data) else {
                return nil
            }
            if let window, window != receiptWindow { return nil }
            window = receiptWindow
        }
        return window
    }

    private func resolvedCustomTodoWindow(
        operation: TodoMutationOperation,
        payload: TodoCustomTodoCreatePayload,
        now: Date
    ) async throws -> CustomTodoResolvedWindow {
        guard let stabilizedPayload = Self.stabilizedCustomTodoPayload(payload, now: now) else {
            throw TodoLifecycleAPIError.invalidRequest(
                "The custom Todo's date window can no longer be resolved."
            )
        }
        guard let lifecycleAPI else {
            throw TodoRepositoryMutationError.storeUnavailable
        }
        let resolution = try await lifecycleAPI.resolveCustomTodoWindow(
            operationId: operation.id,
            payload: stabilizedPayload
        )
        return resolution.window
    }

    private func writeCustomTodos(
        operation: TodoMutationOperation,
        familyId: String,
        window: CustomTodoResolvedWindow
    ) async throws {
        let familyRef = TodoSyncDocumentPath.family(familyId)
        let operationRef = familyRef.collection("operations").document(operation.id)
        try await syncStorage.runTransaction(
            Self.makeCustomTodoOperationTransactionBlock(
                operationRef: operationRef,
                familyRef: familyRef,
                window: window
            ),
            kind: .customTodoCreate(operationId: operation.id)
        )
    }

    nonisolated static func customTodoWindow(from receipt: [String: Any]) -> CustomTodoResolvedWindow? {
        guard let start = receipt["window_start"] as? String,
              let end = receipt["window_end"] as? String,
              let rawPrecision = receipt["precision"] as? String,
              let precision = Precision(rawValue: rawPrecision) else { return nil }
        let dueAt: Date?
        if let timestamp = receipt["due_at"] as? Timestamp {
            dueAt = timestamp.dateValue()
        } else if receipt["due_at"] == nil || receipt["due_at"] is NSNull {
            dueAt = nil
        } else {
            return nil
        }
        return CustomTodoResolvedWindow(
            windowStart: start,
            windowEnd: end,
            precision: precision,
            dueAt: dueAt
        )
    }

    /// A queued operation can drain days after the user picked a chip. Receipts handle that when
    /// they exist; without one, the resolver rejects an anchor older than two days, so a month
    /// selection refreshes the anchor (same window) and a single-day selection re-anchors to its
    /// saved civil day. A week selection keeps its anchor while the resolver still accepts it; later
    /// (SR-073, Q-08) it is sent as the picked week without a selection, so the server keeps it as a
    /// pinned window or refuses it once that week has ended. Either way the queue is not blocked.
    nonisolated static func stabilizedCustomTodoPayload(
        _ payload: TodoCustomTodoCreatePayload,
        now: Date
    ) -> TodoCustomTodoCreatePayload? {
        guard let today = payload.today,
              let selection = payload.selection,
              today != now.isoDateString else {
            return payload
        }
        if selection.kind == .month {
            return reanchored(payload, selection: selection, today: now.isoDateString)
        }
        if selection.kind == .thisWeek || selection.kind == .nextWeek {
            let drift = (try? ScheduleShiftService.daysBetween(today, now.isoDateString)).map(abs) ?? .max
            return drift <= maxWeekAnchorLocalDriftDays
                ? payload
                : reanchored(payload, selection: nil, today: now.isoDateString)
        }
        guard payload.precision == .day, payload.windowStart == payload.windowEnd else { return nil }
        let parts = payload.windowStart.split(separator: "-")
        guard parts.count == 3,
              let year = Int(parts[0]),
              let month = Int(parts[1]),
              let day = Int(parts[2]) else {
            return nil
        }
        let savedDay = TodoDateSelection(
            kind: .month, year: year, month: month, portion: .date, day: day
        )
        return reanchored(payload, selection: savedDay, today: now.isoDateString)
    }

    /// `resolveCustomTodoWindow` accepts a `today` within two days of the server's UTC date, and
    /// the local date can itself sit one day off UTC.
    nonisolated private static let maxWeekAnchorLocalDriftDays = 2 - 1

    nonisolated private static func reanchored(
        _ payload: TodoCustomTodoCreatePayload,
        selection: TodoDateSelection?,
        today: String
    ) -> TodoCustomTodoCreatePayload {
        TodoCustomTodoCreatePayload(
            title: payload.title,
            memberIds: payload.memberIds,
            subjectKind: payload.subjectKind,
            guideId: payload.guideId,
            windowStart: payload.windowStart,
            windowEnd: payload.windowEnd,
            precision: payload.precision,
            dueAt: payload.dueAt,
            actorMemberId: payload.actorMemberId,
            selection: selection,
            today: today,
            firstWeekday: payload.firstWeekday
        )
    }

    nonisolated static func makeCustomTodoOperationTransactionBlock(
        operationRef: TodoSyncDocumentPath,
        familyRef: TodoSyncDocumentPath,
        window: CustomTodoResolvedWindow
    ) -> TodoSyncTransactionBody {
        { [operationRef, familyRef, window] transaction in
            try applyCustomTodoOperation(
                transaction: transaction,
                operationRef: operationRef,
                familyRef: familyRef,
                window: window
            )
        }
    }

    nonisolated private static func applyCustomTodoOperation(
        transaction: any TodoSyncTransaction,
        operationRef: TodoSyncDocumentPath,
        familyRef: TodoSyncDocumentPath,
        window: CustomTodoResolvedWindow
    ) throws {
        let snapshot = try transaction.getDocument(operationRef)
        guard let operation = operationFromDocument(
            id: snapshot.documentID,
            familyId: familyRef.documentID,
            data: snapshot.data()
        ), operation.type == .customTodoCreate,
              operation.state == .queued,
              let payload = operation.customTodoCreatePayload else {
            return
        }
        let actor = try transaction.getDocument(
            familyRef.collection("members").document(operation.actorMemberId)
        )
        guard let actorData = actor.data(),
              actorData["user_id"] as? String == operation.actorUID,
              actorData["role"] as? String == MemberRole.parent.rawValue,
              actorData["archived_at"] is NSNull || actorData["archived_at"] == nil,
              actorData["deleted_at"] is NSNull || actorData["deleted_at"] == nil else {
            throw NSError(
                domain: "TodoRepository",
                code: 16,
                userInfo: [NSLocalizedDescriptionKey: "The authenticated Member is unavailable."]
            )
        }
        let plans = CustomTodoDocumentBuilder.plans(
            operationId: operation.id,
            payload: payload,
            window: window
        )
        let references = plans.map { familyRef.collection("todos").document($0.todoId) }
        let existing = try references.map { try transaction.getDocument($0) }
        for (index, plan) in plans.enumerated() where !existing[index].exists {
            transaction.setData(
                customTodoDocumentData(plan, actorMemberId: operation.actorMemberId),
                forDocument: references[index]
            )
        }
        transaction.updateData(Self.mutationAcknowledgementUpdate(), forDocument: operationRef)
    }

    nonisolated static func customTodoDocumentData(
        _ plan: CustomTodoDocumentPlan,
        actorMemberId: String
    ) -> [String: Any] {
        plan.values(
            actorMemberId: actorMemberId,
            dueAtValue: plan.dueAt.map { Timestamp(date: $0) as Any } ?? NSNull(),
            createdAt: FieldValue.serverTimestamp(),
            updatedAt: FieldValue.serverTimestamp()
        )
    }

    nonisolated static func makeOperationAcknowledgementTransactionBlock(
        operationRef: TodoSyncDocumentPath,
        familyId: String
    ) -> TodoSyncTransactionBody {
        { [operationRef, familyId] transaction in
            let snapshot = try transaction.getDocument(operationRef)
            let current = operationFromDocument(
                id: snapshot.documentID,
                familyId: familyId,
                data: snapshot.data()
            )
            if case .write(let fields) = operationAcknowledgementDecision(current: current) {
                transaction.updateData(fields, forDocument: operationRef)
            }
        }
    }

    /// The ack guard: only a queued op doc is acknowledged.
    nonisolated static func operationAcknowledgementDecision(
        current: TodoMutationOperation?
    ) -> TodoOperationDocumentDecision {
        guard let current else { return .missing }
        guard current.state == .queued else { return .noop(current.state) }
        return .write([
            "state": TodoMutationState.acknowledged.rawValue,
            "last_error_code": NSNull(),
            "updated_at": FieldValue.serverTimestamp()
        ])
    }
}

/// What the ack or failure transaction does with the op doc it read.
enum TodoOperationDocumentDecision {
    /// The op doc is queued: write these fields to it.
    case write([String: Any])
    /// The op doc is already in this state: write nothing.
    case noop(TodoMutationState)
    /// There is no op doc, or it does not decode: write nothing.
    case missing
}
