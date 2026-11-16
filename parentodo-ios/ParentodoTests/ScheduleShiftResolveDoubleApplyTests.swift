import Testing
import Foundation
@testable import Parentodo

/// Shift paths bake the delta into `windowStart`/`windowEnd` and also store a
/// `relativeOffset` intent. Resolving that row must therefore apply the intent to the
/// rule-resolved base, not to the stored window, or the row lands three days too far.
@Suite("Schedule shift — resolve does not apply the offset twice")
struct ScheduleShiftResolveDoubleApplyTests {
    @Test("solo shift resolves back to the shifted window, not a double shift")
    func soloShiftResolvesToShiftedWindow() throws {
        let anchor = try #require(ScheduleResolver.gregorianCalendar.date(
            from: DateComponents(year: 2026, month: 5, day: 1)
        ))
        let rule = ScheduleRule(
            distance: DateComponents(day: 10),
            windowDuration: .components(DateComponents(day: 6))
        )
        let base = ScheduleResolver.resolve(anchor: anchor, rule: rule)
        let target = makeTodo(rule: rule, windowStart: base.windowStart, windowEnd: base.windowEnd)

        let shifted = try #require(
            try ScheduleShiftService.shiftSolo(
                target: target,
                allTodos: [target],
                offset: DateComponents(day: 3)
            ).first
        )
        let resolved = ScheduleResolver.resolveWindow(todo: shifted, anchor: anchor)

        #expect(resolved.diagnostic == nil)
        #expect(shifted.windowStart == "2026-05-14")
        #expect(shifted.windowEnd == "2026-05-19")
        #expect(resolved.window.windowStart == shifted.windowStart)
        #expect(resolved.window.windowEnd == shifted.windowEnd)
    }

    @Test("chain shift resolves target and successor to their shifted windows")
    func chainShiftResolvesToShiftedWindows() throws {
        let anchor = try #require(ScheduleResolver.gregorianCalendar.date(
            from: DateComponents(year: 2026, month: 5, day: 1)
        ))
        let targetRule = ScheduleRule(
            distance: DateComponents(day: 10),
            windowDuration: .components(DateComponents(day: 6))
        )
        let successorRule = ScheduleRule(
            distance: DateComponents(day: 24),
            windowDuration: .components(DateComponents(day: 6))
        )
        let targetBase = ScheduleResolver.resolve(anchor: anchor, rule: targetRule)
        let successorBase = ScheduleResolver.resolve(anchor: anchor, rule: successorRule)
        let target = makeTodo(
            id: "target",
            sortOrder: 1_000,
            rule: targetRule,
            windowStart: targetBase.windowStart,
            windowEnd: targetBase.windowEnd
        )
        let successor = makeTodo(
            id: "successor",
            sortOrder: 2_000,
            rule: successorRule,
            windowStart: successorBase.windowStart,
            windowEnd: successorBase.windowEnd
        )

        let shifted = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, successor],
            offset: DateComponents(day: 3)
        )
        let shiftedById = Dictionary(uniqueKeysWithValues: shifted.map { ($0.id, $0) })

        let expectedWindowById = [
            "target": (start: "2026-05-14", end: "2026-05-19"),
            "successor": (start: "2026-05-28", end: "2026-06-02")
        ]
        for id in ["target", "successor"] {
            let row = try #require(shiftedById[id])
            let expected = try #require(expectedWindowById[id])
            let resolved = ScheduleResolver.resolveWindow(todo: row, anchor: anchor)
            #expect(resolved.diagnostic == nil)
            #expect(row.windowStart == expected.start, "row \(id) shifted start")
            #expect(resolved.window.windowStart == row.windowStart, "row \(id) resolved start")
            #expect(row.windowEnd == expected.end, "row \(id) shifted end")
            #expect(resolved.window.windowEnd == row.windowEnd, "row \(id) resolved end")
        }
    }

    private func makeTodo(
        id: String = "todo-1",
        sortOrder: Int = 1_000,
        rule: ScheduleRule,
        windowStart: String,
        windowEnd: String
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "sub-1",
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "member-1",
            anchorRef: AnchorRef(ownerMemberId: "member-1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: rule,
            shiftIntent: .unchanged,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
