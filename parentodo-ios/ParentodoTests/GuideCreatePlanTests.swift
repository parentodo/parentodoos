import Foundation
import Testing
@testable import Parentodo

@Suite("Guide create plan (M-GUIDE GS1, GS2)")
struct GuideCreatePlanTests {
    private static let today = "2026-11-23"

    private static func item(_ id: String, distance: DateComponents, duration: DateComponents) -> GuideItem {
        GuideItem(
            id: id,
            title: "Item \(id)",
            scheduleRule: ScheduleRule(distance: distance, windowDuration: .components(duration)),
            sortOrder: Int(id.dropFirst()) ?? 0,
            taskType: nil
        )
    }

    private static func birthGuide(_ items: [GuideItem]) -> Guide {
        Guide(id: "plan_guide", anchorType: .birthDate, schoolSystem: nil, title: "Plan", subtitle: "", icon: "", items: items)
    }

    private static let threeItems = [
        item("i1", distance: DateComponents(day: 0), duration: DateComponents(day: 7)),
        item("i2", distance: DateComponents(day: 14), duration: DateComponents(day: 7)),
        item("i3", distance: DateComponents(month: 1), duration: DateComponents(month: 1))
    ]

    private static func payload(anchor: String, items: [GuideItem] = threeItems) throws -> TodoGuideCreatePayload {
        let anchorDate = try #require(Date.fromISODateString(anchor))
        return try TodoRepository.guideCreatePayload(guide: birthGuide(items), memberId: "child-1", anchorDate: anchorDate)
    }

    private static func dayAfter(_ civil: String) throws -> String {
        let date = try #require(Date.fromISODateString(civil))
        let next = try #require(Calendar(identifier: .gregorian).date(byAdding: .day, value: 1, to: date))
        return next.isoDateString
    }

    private static func active(_ anchor: GuideAnchor?) -> GuideSubscriptionSnapshot {
        GuideSubscriptionSnapshot(anchor: anchor, isUnsubscribed: false)
    }

    @Test("a first add creates the subscription and every open Todo, in payload order")
    func firstAddCreatesAll() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .createSubscription(todoIds: payload.todoCreates.map(\.id)))
        #expect(payload.todoCreates.map(\.id) == ["plan_guide__child-1__i1", "plan_guide__child-1__i2", "plan_guide__child-1__i3"])
    }

    @Test("GG12: an item whose window ends today is created")
    func itemEndingTodayIsCreated() throws {
        let payload = try Self.payload(anchor: "2026-11-10")
        let first = try #require(payload.todoCreates.first)
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: first.windowEnd)
        #expect(decision == .createSubscription(todoIds: payload.todoCreates.map(\.id)))
    }

    @Test("GG13: an item whose window ended yesterday is not created (Q-11)")
    func itemEndedYesterdayIsNotCreated() throws {
        let payload = try Self.payload(anchor: "2026-11-10")
        let first = try #require(payload.todoCreates.first)
        let today = try Self.dayAfter(first.windowEnd)
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: today)
        #expect(decision == .createSubscription(todoIds: payload.todoCreates.dropFirst().map(\.id)))
    }

    @Test("an add whose items have all ended writes nothing, not even the subscription (S-6)")
    func allEndedWritesNothing() throws {
        let payload = try Self.payload(anchor: "2024-01-01")
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .allEnded)
    }

    @Test("the earliest supported day as today filters no item")
    func earliestDayFiltersNothing() throws {
        let payload = try Self.payload(anchor: "2024-01-01")
        let decision = GuideCreatePlan.plan(
            existing: nil, existingTodoIds: [], payload: payload, today: GuideCreatePlan.earliestCivilDate
        )
        #expect(decision == .createSubscription(todoIds: payload.todoCreates.map(\.id)))
    }

    @Test("GR-05: a subscription with another anchor date refuses the add")
    func otherAnchorDateIsRefused() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let stored = GuideAnchor(kind: .birthDate, date: "2026-12-31")
        for existing in [Self.active(stored), GuideSubscriptionSnapshot(anchor: stored, isUnsubscribed: true)] {
            let decision = GuideCreatePlan.plan(existing: existing, existingTodoIds: [], payload: payload, today: Self.today)
            #expect(decision == .refuse(.anchorMismatch))
        }
    }

    @Test("GR-05: a subscription with another anchor kind refuses the add")
    func otherAnchorKindIsRefused() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let stored = GuideAnchor(kind: .dueDate, date: "2027-01-01")
        let decision = GuideCreatePlan.plan(existing: Self.active(stored), existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .refuse(.anchorMismatch))
    }

    @Test("GR-05: the anchor refusal wins over an add whose items have all ended")
    func anchorRefusalBeforeAllEnded() throws {
        let payload = try Self.payload(anchor: "2024-01-01")
        let stored = GuideAnchor(kind: .birthDate, date: "2024-01-02")
        let decision = GuideCreatePlan.plan(existing: Self.active(stored), existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .refuse(.anchorMismatch))
    }

    @Test("an unknown stored or requested anchor is not a mismatch")
    func unknownAnchorIsNotRefused() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let ids = payload.todoCreates.map(\.id)
        #expect(GuideCreatePlan.plan(existing: Self.active(nil), existingTodoIds: [], payload: payload, today: Self.today)
            == .writeMissing(todoIds: ids))
        var legacy = payload
        legacy.anchor = nil
        let stored = GuideAnchor(kind: .birthDate, date: "2026-12-31")
        #expect(GuideCreatePlan.plan(existing: Self.active(stored), existingTodoIds: [], payload: legacy, today: Self.today)
            == .writeMissing(todoIds: ids))
    }

    @Test("a same-anchor add on an unsubscribed subscription reactivates it and writes only the missing Todos")
    func sameAnchorReactivates() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let ids = payload.todoCreates.map(\.id)
        let existing = GuideSubscriptionSnapshot(anchor: payload.anchor, isUnsubscribed: true)
        let decision = GuideCreatePlan.plan(existing: existing, existingTodoIds: [ids[0]], payload: payload, today: Self.today)
        #expect(decision == .reactivate(todoIds: [ids[1], ids[2]]))
    }

    @Test("F14: existing Todos are matched by id, not by position")
    func existingTodosMatchedById() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        let ids = payload.todoCreates.map(\.id)
        let decision = GuideCreatePlan.plan(
            existing: Self.active(payload.anchor), existingTodoIds: [ids[2], ids[0], "plan_guide__child-1__gone"],
            payload: payload, today: Self.today
        )
        #expect(decision == .writeMissing(todoIds: [ids[1]]))
    }

    @Test("GR-12: planning the same add over its own result writes nothing more")
    func replanAddsNothing() throws {
        let payload = try Self.payload(anchor: "2027-01-01")
        guard case .createSubscription(let written) = GuideCreatePlan.plan(
            existing: nil, existingTodoIds: [], payload: payload, today: Self.today
        ) else {
            Issue.record("a first add must create the subscription")
            return
        }
        let again = GuideCreatePlan.plan(
            existing: Self.active(payload.anchor), existingTodoIds: Set(written), payload: payload, today: Self.today
        )
        #expect(again == .writeMissing(todoIds: []))
    }

    @Test("GG14: a window after 2100-12-31 refuses the whole add")
    func windowAfterRangeIsRefused() throws {
        let items = [
            Self.item("i1", distance: DateComponents(day: 0), duration: DateComponents(day: 7)),
            Self.item("i2", distance: DateComponents(year: 2), duration: DateComponents(month: 1))
        ]
        let payload = try Self.payload(anchor: "2099-06-01", items: items)
        #expect(payload.todoCreates.last?.windowStart == "2101-06-01")
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .refuse(.dateOutOfRange))
    }

    @Test("GR-10: an anchor before 1900-01-01 refuses the whole add")
    func anchorBeforeRangeIsRefused() throws {
        let items = [Self.item("i1", distance: DateComponents(day: 1), duration: DateComponents(day: 7))]
        let payload = try Self.payload(anchor: "1899-12-31", items: items)
        let decision = GuideCreatePlan.plan(
            existing: nil, existingTodoIds: [], payload: payload, today: GuideCreatePlan.earliestCivilDate
        )
        #expect(decision == .refuse(.dateOutOfRange))
    }

    @Test("GR-01 school derivation: a 2020-12-31 birth with offset 7 enters school on 2027-03-01")
    func schoolDerivation() throws {
        let system = SchoolSystem.koreanElementary
        let guide = Guide(
            id: "plan_school", anchorType: .schoolEntryDate, schoolSystem: system, title: "School", subtitle: "", icon: "",
            items: [Self.item("i1", distance: DateComponents(month: -2), duration: DateComponents(month: 1))]
        )
        let birth = try #require(Date.fromISODateString("2020-12-31"))
        let entry = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate, birthDate: birth, isBorn: true, schoolSystem: system
        )
        let payload = try TodoRepository.guideCreatePayload(guide: guide, memberId: "child-1", anchorDate: entry)
        #expect(payload.anchor == GuideAnchor(kind: .schoolEntryDate, date: "2027-03-01", schoolSystem: system, entryYear: 2027))
        #expect(payload.todoCreates.map(\.windowStart) == ["2027-01-01"])
        let decision = GuideCreatePlan.plan(existing: nil, existingTodoIds: [], payload: payload, today: Self.today)
        #expect(decision == .createSubscription(todoIds: ["plan_school__child-1__i1"]))
    }
}
