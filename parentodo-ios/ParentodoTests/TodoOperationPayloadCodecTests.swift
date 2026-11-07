import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Operation payload codecs")
struct TodoOperationPayloadCodecTests {
    @Test("REQ-005 operation payload codecs round-trip every closed operation kind")
    func req005OperationPayloadCodecsRoundTripEveryClosedOperationKind() throws {
        let payloads = operationPayloadFixtures()
        #expect(Set(payloads.map(\.kind)) == Set(TodoMutationKind.allCases))

        for payload in payloads {
            #expect(payload.isValid, "Fixture for \(payload.kind.rawValue) must be valid")
            let decoded = try #require(
                TodoMutationOperationPayloadDecoder.payload(
                    type: payload.kind,
                    data: TodoMutationOperationPayloadEncoder.data(from: payload),
                    actorMemberId: payload.actorMemberId ?? "parent-actor"
                )
            )
            #expect(decoded == payload, "Expected \(payload.kind.rawValue) payload to round-trip")
        }
    }

    @Test("REQ-005 operation payload decoder rejects missing, invalid, and wrong-type fields")
    func req005OperationPayloadDecoderRejectsMalformedFields() throws {
        let payloads = operationPayloadFixtures()

        let guideCreate = try #require(payloads.first { $0.kind == .guideCreate })
        var missingGuideTodos = TodoMutationOperationPayloadEncoder.data(from: guideCreate)
        missingGuideTodos.removeValue(forKey: "todo_creates")
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideCreate,
                data: missingGuideTodos,
                actorMemberId: "parent-actor"
            ) == nil
        )

        var wrongGuideTaskType = TodoMutationOperationPayloadEncoder.data(from: guideCreate)
        var guideTodos = try #require(wrongGuideTaskType["todo_creates"] as? [[String: Any]])
        guideTodos[0]["task_type"] = 42
        wrongGuideTaskType["todo_creates"] = guideTodos
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideCreate,
                data: wrongGuideTaskType,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let statusTransition = try #require(payloads.first { $0.kind == .statusTransition })
        var invalidStatus = TodoMutationOperationPayloadEncoder.data(from: statusTransition)
        invalidStatus["to"] = "not-a-status"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .statusTransition,
                data: invalidStatus,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let scheduleShift = try #require(payloads.first { $0.kind == .scheduleShift })
        var wrongScheduleTimestamp = TodoMutationOperationPayloadEncoder.data(from: scheduleShift)
        let expectedUpdates: [String: Any] = [
            "todo-shift": Date(timeIntervalSince1970: 1_800_000_001),
            "todo-related": Timestamp(date: Date(timeIntervalSince1970: 1_800_000_001))
        ]
        wrongScheduleTimestamp["expected_updated_at_by_todo_id"] = expectedUpdates
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .scheduleShift,
                data: wrongScheduleTimestamp,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let customTodoCreate = try #require(payloads.first { $0.kind == .customTodoCreate })
        var wrongCustomGuideId = TodoMutationOperationPayloadEncoder.data(from: customTodoCreate)
        wrongCustomGuideId["guide_id"] = 1
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .customTodoCreate,
                data: wrongCustomGuideId,
                actorMemberId: "parent-actor"
            ) == nil
        )

        var wrongCustomDueAt = TodoMutationOperationPayloadEncoder.data(from: customTodoCreate)
        wrongCustomDueAt["due_at"] = "not-a-timestamp"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .customTodoCreate,
                data: wrongCustomDueAt,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let archiveTodo = try #require(payloads.first { $0.kind == .archiveTodo })
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .archiveTodo,
                data: TodoMutationOperationPayloadEncoder.data(from: archiveTodo),
                actorMemberId: "different-member"
            ) == nil
        )

        let guideUnsubscribe = try #require(payloads.first { $0.kind == .guideUnsubscribe })
        var missingGuideVersion = TodoMutationOperationPayloadEncoder.data(from: guideUnsubscribe)
        missingGuideVersion.removeValue(forKey: "guide_version")
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideUnsubscribe,
                data: missingGuideVersion,
                actorMemberId: "parent-actor"
            ) == nil
        )

        let guideUpgrade = try #require(payloads.first { $0.kind == .guideUpgrade })
        var wrongUpgradeVersion = TodoMutationOperationPayloadEncoder.data(from: guideUpgrade)
        wrongUpgradeVersion["to_version"] = "2"
        #expect(
            TodoMutationOperationPayloadDecoder.payload(
                type: .guideUpgrade,
                data: wrongUpgradeVersion,
                actorMemberId: "parent-actor"
            ) == nil
        )
    }

    @Test("REQ-005 legacy custom Todo operation decodes without fuzzy selection keys")
    func legacyCustomTodoCreateDecodesWithoutSelection() throws {
        let payloads = operationPayloadFixtures()
        let customTodoCreate = try #require(payloads.first { $0.kind == .customTodoCreate })
        var legacy = TodoMutationOperationPayloadEncoder.data(from: customTodoCreate)
        legacy.removeValue(forKey: "selection")
        legacy.removeValue(forKey: "today")
        legacy.removeValue(forKey: "first_weekday")

        let decoded = try #require(
            TodoMutationOperationPayloadDecoder.payload(
                type: .customTodoCreate,
                data: legacy,
                actorMemberId: customTodoCreate.actorMemberId ?? "parent-actor"
            )
        )
        guard case .customTodoCreate(let value) = decoded else {
            Issue.record("Expected a customTodoCreate payload")
            return
        }
        #expect(value.selection == nil)
        #expect(value.today == nil)
        #expect(value.firstWeekday == nil)
        #expect(value.title == "Custom Todo")
        #expect(value.windowStart == "2026-05-01")
        #expect(value.windowEnd == "2026-05-01")
    }

    @Test("Guide operation snapshots dual-write IDs and read legacy or transition forms")
    @MainActor func guideOperationSnapshotCompatibility() throws {
        let payload = makeGuideTodoCreate(
            sourceGuideItemId: "item-1",
            title: "Guide Todo",
            sortOrder: 1,
            taskType: nil
        )
        let transition = TodoRepository.guideTodoOperationData(payload)
        #expect(transition["id"] as? String == payload.id)
        #expect(transition["todo_id"] as? String == payload.id)
        #expect(TodoRepository.guideTodoOperationSnapshot(transition)?.id == payload.id)

        var legacy = transition
        legacy.removeValue(forKey: "todo_id")
        #expect(TodoRepository.guideTodoOperationSnapshot(legacy)?.id == payload.id)
    }

    @Test("REQ-005 operation acknowledgement update omits attempt_count")
    func guideAcknowledgementUpdateOmitsAttemptCount() {
        let update = TodoRepository.mutationAcknowledgementUpdate()

        #expect(Set(update.keys) == Set(["state", "last_error_code", "updated_at"]))
        #expect(update["attempt_count"] == nil)
        #expect(update["state"] as? String == TodoMutationState.acknowledged.rawValue)
        #expect(update["last_error_code"] is NSNull)
        #expect(update["updated_at"] is FieldValue)
    }
}
