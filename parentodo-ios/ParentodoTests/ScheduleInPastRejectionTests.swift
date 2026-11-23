import Foundation
import Testing
@testable import Parentodo

/// SR-083/SR-102 (Q-09): a queued shift that the server refuses because its result
/// ends before today is not reported as a change from another device. It is
/// rejected without retry and tells the parent the schedule was not moved.
@Suite("Past schedule rejection")
struct ScheduleInPastRejectionTests {
    @Test("the server's window_end_before_today refusal is a past-schedule error, not stale")
    func windowEndBeforeTodayIsNotStale() {
        let error = TodoLifecycleErrorClassifier.classify(data: Self.body("window_end_before_today"), status: 400)

        #expect(error == .scheduleInPast)
    }

    @Test("a create refused because its picked week already ended is a past-schedule error")
    func createRefusedAsPastIsNotInvalidRequest() {
        let body = Data(#"{"error":{"status":"INVALID_ARGUMENT","message":"window_end_before_today"}}"#.utf8)

        #expect(TodoLifecycleErrorClassifier.classify(data: body, status: 400) == .scheduleInPast)
    }

    @Test("other failed preconditions stay stale")
    func otherFailedPreconditionsStayStale() {
        let error = TodoLifecycleErrorClassifier.classify(data: Self.body("target_not_pending"), status: 400)

        #expect(error == .stale)
    }

    @Test("a past-schedule refusal rejects the queued operation without retry")
    func pastScheduleRejectsWithoutRetry() {
        let code = TodoRepository.operationErrorCode(for: TodoLifecycleAPIError.scheduleInPast)

        #expect(code == .scheduleInPast)
        #expect(TodoMutationTerminalMapper.map(code) == .reject(.scheduleInPast))
    }

    @Test("a rejected shift says it was not moved, in every shipped language")
    func rejectedShiftHasItsOwnWording() throws {
        let operation = TodoMutationOperation(
            familyId: "family-1",
            actorUID: "user-1",
            payload: .scheduleShift(
                TodoScheduleShiftPayload(
                    targetTodoId: "todo-1",
                    offset: DateComponents(day: 1),
                    affectedTodoIds: ["todo-1"],
                    actorMemberId: "parent-1",
                    expectedUpdatedAtByTodoId: ["todo-1": Date(timeIntervalSince1970: 1_704_067_200)]
                )
            )
        ).withServerState(
            state: .rejected,
            attemptCount: 1,
            lastErrorCode: .scheduleInPast,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_300)
        )

        let message = FamilyDataStore.terminalOperationMessage(for: operation)

        #expect(message == ErrorText.lifecycleScheduleInPast)
        #expect(message != ErrorText.lifecycleStale)
        #expect(message != AppStrings.family("store.todo.error.stale", defaultValue: ""))
        let key = "todo.lifecycle_api.error.schedule_in_past"
        let missing = "__missing__"
        for language in ["en", "ja", "ko"] {
            let languageBundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap { Bundle(path: $0) }
            let bundle = try #require(language == "en" ? languageBundle ?? .main : languageBundle)
            let value = bundle.localizedString(forKey: key, value: missing, table: "Todos")
            #expect(value != missing, "\(key) missing in \(language)")
        }
    }

    @Test("a rejected custom create says it was not added because its dates passed, not that it was not moved")
    func rejectedCreateHasItsOwnWording() throws {
        let operation = TodoMutationOperation(
            familyId: "family-1",
            actorUID: "user-1",
            payload: .customTodoCreate(
                TodoCustomTodoCreatePayload(
                    title: "Week duty",
                    memberIds: [],
                    subjectKind: .family,
                    guideId: nil,
                    windowStart: "2026-07-05",
                    windowEnd: "2026-07-11",
                    precision: .week,
                    dueAt: nil,
                    actorMemberId: "parent-1",
                    selection: nil,
                    today: "2026-07-05",
                    firstWeekday: 1
                )
            )
        ).withServerState(
            state: .rejected,
            attemptCount: 1,
            lastErrorCode: .scheduleInPast,
            updatedAt: Date(timeIntervalSince1970: 1_704_067_300)
        )

        let message = FamilyDataStore.terminalOperationMessage(for: operation)

        #expect(message == "The Todo was not added because its dates have already passed.")
        #expect(message != ErrorText.lifecycleScheduleInPast)
        let key = "store.custom_todo.error.schedule_in_past"
        let missing = "__missing__"
        for language in ["en", "ja", "ko"] {
            let languageBundle = Bundle.main.path(forResource: language, ofType: "lproj").flatMap { Bundle(path: $0) }
            let bundle = try #require(language == "en" ? languageBundle ?? .main : languageBundle)
            let value = bundle.localizedString(forKey: key, value: missing, table: "Family")
            #expect(value != missing, "\(key) missing in \(language)")
        }
    }

    private static func body(_ message: String) -> Data {
        Data(#"{"error":{"status":"FAILED_PRECONDITION","message":"\#(message)"}}"#.utf8)
    }
}
