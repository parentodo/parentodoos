import Foundation
import Testing
@testable import Parentodo

@Suite("Custom Todo payload equivalence")
struct CustomTodoPayloadEquivalenceTests {
    private struct Fixture {
        let name: String
        let operationId: String
        let title: String
        let subjectKind: SubjectKind
        let subjectMemberId: String?
        let windowStart: String
        let windowEnd: String
        let precision: Precision
        let dueAt: Date?
        let expectedTodoId: String
    }

    private var fixtures: [Fixture] {
        [
            Fixture(
                name: "today-family",
                operationId: "operation-eq-1",
                title: "Custom todo",
                subjectKind: .family,
                subjectMemberId: nil,
                windowStart: "2026-11-07",
                windowEnd: "2026-11-07",
                precision: .day,
                dueAt: nil,
                expectedTodoId: "custom-1fa90be4ebd80cf405b9e52035c0106adbf3af46"
            ),
            Fixture(
                name: "this-week-member",
                operationId: "operation-eq-2",
                title: "Week todo",
                subjectKind: .member,
                subjectMemberId: "child-1",
                windowStart: "2026-11-02",
                windowEnd: "2026-11-08",
                precision: .week,
                dueAt: nil,
                expectedTodoId: "custom-95d54c2eb197c54324d20c3a767dc5fe5e06268f"
            ),
            Fixture(
                name: "month-date-due",
                operationId: "operation-eq-3",
                title: "Month todo",
                subjectKind: .family,
                subjectMemberId: nil,
                windowStart: "2026-11-21",
                windowEnd: "2026-11-21",
                precision: .day,
                dueAt: CustomTodoPayloadEquivalenceTests.parse("2026-11-21T00:00:00.000Z"),
                expectedTodoId: "custom-3ecd7cf407451f75e559409ebf8ef1bb01cf876a"
            )
        ]
    }

    @Test("the client document builder matches the server resolver fixture contract")
    func builderMatchesServerFixtures() throws {
        var outputs: [[String: Any]] = []
        for fixture in fixtures {
            let payload = TodoCustomTodoCreatePayload(
                title: fixture.title,
                memberIds: fixture.subjectMemberId.map { [$0] } ?? [],
                subjectKind: fixture.subjectKind,
                guideId: nil,
                windowStart: fixture.windowStart,
                windowEnd: fixture.windowEnd,
                precision: fixture.precision,
                dueAt: fixture.dueAt,
                actorMemberId: "parent-1"
            )
            let window = CustomTodoResolvedWindow(
                windowStart: fixture.windowStart,
                windowEnd: fixture.windowEnd,
                precision: fixture.precision,
                dueAt: fixture.dueAt
            )
            let plans = CustomTodoDocumentBuilder.plans(
                operationId: fixture.operationId,
                payload: payload,
                window: window
            )
            let plan = try #require(plans.first)
            #expect(plans.count == 1)
            #expect(plan.todoId == fixture.expectedTodoId)
            #expect(plan.windowStart == fixture.windowStart)
            #expect(plan.windowEnd == fixture.windowEnd)
            #expect(plan.precision == fixture.precision)
            outputs.append([
                "name": fixture.name,
                "todoId": plan.todoId,
                "values": plan.values(
                    actorMemberId: "parent-1",
                    dueAtValue: plan.dueAt.map(Self.iso) ?? NSNull(),
                    createdAt: "<serverTimestamp>",
                    updatedAt: "<serverTimestamp>"
                )
            ])
        }
        if let path = ProcessInfo.processInfo.environment["CUSTOM_TODO_EQUIVALENCE_OUTPUT"] {
            let data = try JSONSerialization.data(
                withJSONObject: ["fixtures": outputs],
                options: [.sortedKeys]
            )
            try data.write(to: URL(fileURLWithPath: path))
        }
        let payload = try JSONSerialization.data(
            withJSONObject: ["fixtures": outputs],
            options: [.sortedKeys]
        )
        print("CUSTOM_TODO_EQUIVALENCE_OUTPUT " + String(decoding: payload, as: UTF8.self))
    }

    private static func parse(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: value)
    }

    private static func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}
