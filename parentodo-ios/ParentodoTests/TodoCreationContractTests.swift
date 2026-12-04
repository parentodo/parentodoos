import Foundation
import FirebaseFirestore
import Testing
@testable import Parentodo

@Suite("Todo creation contracts")
struct TodoCreationContractTests {
    @Test("custom Todo creation does not fall back to client Firestore writes")
    @MainActor func customTodoCreationRequiresServerLifecycleTransport() async {
        let request = TodoCustomTodoRequest(
            title: "Server-created Todo",
            memberIds: ["child-1"],
            subjectKind: .member,
            guideId: nil,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            precision: .day,
            dueAt: nil,
            actorMemberId: "parent-actor"
        )
        let repo = TodoRepository()
        repo.operationActorUIDProvider = { "test-uid" }

        do {
            _ = try await repo.createCustomTodos(familyId: "family-1", request: request)
            #expect(Bool(false), "Expected missing lifecycle transport to be rejected")
        } catch {
            guard let mutationError = error as? TodoRepositoryMutationError else {
                #expect(Bool(false), "Expected storeUnavailable, got \(error)")
                return
            }
            if case .storeUnavailable = mutationError {
                // Valid requests reach the transport guard and do not fall back to Firestore.
            } else {
                #expect(Bool(false), "Expected storeUnavailable, got \(error)")
            }
        }
    }

    @Test("unchanged ShiftIntent preserves the legacy Firestore wire value")
    func unchangedShiftIntentEncodesAsLegacyNone() {
        let fields = TodoRepository.encodeShiftIntentForTransaction(.unchanged)

        #expect(fields["kind"] as? String == "none")
        #expect(fields.count == 1)
    }

    @Test("custom Todo request validation rejects invalid inputs before server transport")
    @MainActor func customTodoRequestValidationRejectsInvalidInputsBeforeTransport() async {
        for (name, familyId, request, expectedMessage) in invalidCustomCreateRequests() {
            let repo = TodoRepository()
            do {
                _ = try await repo.createCustomTodos(familyId: familyId, request: request)
                #expect(Bool(false), "Expected validation rejection for \(name)")
            } catch {
                let validationError = error as NSError
                #expect(validationError.domain == "TodoCreateMutationValidator")
                #expect(validationError.code == 1)
                #expect(
                    validationError.localizedDescription == expectedMessage,
                    "Expected validation error for \(name), got \(validationError.localizedDescription)"
                )
            }
        }
    }

    @Test("repository guide create rejects invalid schedule contracts before save")
    @MainActor func repositoryGuideCreateRejectsInvalidScheduleContractsBeforeSave() async {
        var unsupportedDistance = DateComponents()
        unsupportedDistance.hour = 1
        let guide = Guide(
            id: "guide-invalid-schedule",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Invalid Guide",
            subtitle: "",
            icon: "calendar",
            items: [
                GuideItem(
                    id: "invalid-item",
                    title: "Invalid guide Todo",
                    scheduleRule: ScheduleRule(distance: unsupportedDistance),
                    sortOrder: 1,
                    taskType: .preEventCountdown
                )
            ]
        )

        let repo = TodoRepository()
        do {
            try await repo.createFromGuide(
                familyId: "family-1",
                guide: guide,
                memberId: "child-1",
                anchorDate: Date(),
                actorMemberId: "parent-1"
            )
            #expect(Bool(false), "Expected guide validation rejection")
        } catch {
            #expect(
                error.localizedDescription
                    == "scheduleRule.distance uses unsupported schedule fields: hour.",
                "Expected guide schedule validation before storeUnavailable, got \(error)"
            )
        }
    }
    @Test("a late month drain refreshes the anchor and keeps the selection")
    func lateMonthDrainRefreshesAnchor() throws {
        let now = try #require(sampleDay(2026, 7, 13))
        let payload = sampleCustomPayload(
            selection: TodoDateSelection(kind: .month, year: 2026, month: 7, portion: .mid),
            windowStart: "2026-07-11",
            windowEnd: "2026-07-20",
            precision: .monthPortion,
            today: "2026-07-10"
        )
        let stabilized = try #require(TodoRepository.stabilizedCustomTodoPayload(payload, now: now))
        #expect(stabilized.today == "2026-07-13")
        #expect(stabilized.selection?.kind == .month)
        #expect(stabilized.selection?.portion == .mid)
        #expect(stabilized.windowStart == "2026-07-11")
        #expect(stabilized.windowEnd == "2026-07-20")
    }

    @Test("a late day drain re-anchors to the saved civil day")
    func lateDayDrainReanchorsToSavedDay() throws {
        let now = try #require(sampleDay(2026, 7, 13))
        let payload = sampleCustomPayload(
            selection: TodoDateSelection(kind: .today),
            windowStart: "2026-07-10",
            windowEnd: "2026-07-10",
            precision: .day,
            today: "2026-07-10"
        )
        let stabilized = try #require(TodoRepository.stabilizedCustomTodoPayload(payload, now: now))
        #expect(stabilized.today == "2026-07-13")
        #expect(stabilized.selection?.kind == .month)
        #expect(stabilized.selection?.portion == .date)
        #expect(stabilized.selection?.year == 2026)
        #expect(stabilized.selection?.month == 7)
        #expect(stabilized.selection?.day == 10)
    }

    @Test("a late week drain cannot be re-anchored")
    func lateWeekDrainCannotReanchor() throws {
        let now = try #require(sampleDay(2026, 7, 13))
        let payload = sampleCustomPayload(
            selection: TodoDateSelection(kind: .thisWeek),
            windowStart: "2026-07-06",
            windowEnd: "2026-07-12",
            precision: .week,
            today: "2026-07-10"
        )
        // SR-073 (Q-08): not re-anchored to the drain day's week; sent as the picked week, pinned.
        let sent = try #require(TodoRepository.stabilizedCustomTodoPayload(payload, now: now))
        #expect(sent.selection == nil)
        #expect(sent.windowStart == "2026-07-06")
        #expect(sent.windowEnd == "2026-07-12")
        #expect(sent.precision == .week)
        #expect(sent.today == "2026-07-13")
    }

    @Test("a same-day drain keeps the original payload")
    func sameDayDrainKeepsPayload() throws {
        let now = try #require(sampleDay(2026, 7, 10))
        let payload = sampleCustomPayload(
            selection: TodoDateSelection(kind: .today),
            windowStart: "2026-07-10",
            windowEnd: "2026-07-10",
            precision: .day,
            today: "2026-07-10"
        )
        let stabilized = try #require(TodoRepository.stabilizedCustomTodoPayload(payload, now: now))
        #expect(stabilized.selection?.kind == .today)
        #expect(stabilized.today == "2026-07-10")
    }

    private func sampleCustomPayload(
        selection: TodoDateSelection,
        windowStart: String,
        windowEnd: String,
        precision: Precision,
        today: String
    ) -> TodoCustomTodoCreatePayload {
        TodoCustomTodoCreatePayload(
            title: "Custom",
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: nil,
            actorMemberId: "member-1",
            selection: selection,
            today: today,
            firstWeekday: 1
        )
    }

    private func sampleDay(_ year: Int, _ month: Int, _ dayOfMonth: Int) -> Date? {
        Calendar(identifier: .gregorian).date(
            from: DateComponents(year: year, month: month, day: dayOfMonth, hour: 12)
        )
    }

}
