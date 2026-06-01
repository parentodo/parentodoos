import Foundation
import Testing
@testable import Parentodo

@Suite("Guide upgrade Todo migration planner")
@MainActor
struct TodoRepositoryGuideUpgradeMigrationPlannerTests {
    private let repo = TodoRepository()
    private let anchorDate: Date
    private let currentGuide: Guide
    private let approvedGuide: Guide

    init() throws {
        anchorDate = try #require(Date.fromISODateString("2026-01-01"))
        currentGuide = Self.makeGuide(
            items: [
                Self.guideItem("eligible", "v1", day: 1, sortOrder: 1, taskType: .annualCalendarEvent),
                Self.guideItem("removed", "v1", day: 2, sortOrder: 2, taskType: .preEventCountdown),
                Self.guideItem("exception", "v1", day: 3, sortOrder: 3, taskType: .annualCalendarEvent),
                Self.guideItem("pinned", "v1", day: 4, sortOrder: 4, taskType: .annualCalendarEvent),
                Self.guideItem("terminal", "v1", day: 5, sortOrder: 5, taskType: .annualCalendarEvent)
            ]
        )
        approvedGuide = Self.makeGuide(
            items: [
                Self.guideItem("eligible", "v2", day: 10, sortOrder: 7, taskType: .preEventCountdown),
                Self.guideItem("exception", "v2", day: 30, sortOrder: 8, taskType: .preEventCountdown),
                Self.guideItem("pinned", "v2", day: 40, sortOrder: 9, taskType: .preEventCountdown),
                Self.guideItem("terminal", "v2", day: 50, sortOrder: 10, taskType: .preEventCountdown)
            ]
        )
    }

    @Test("approved guide migration updates eligible, archives removed, and preserves exception todos")
    func approvedGuideMigrationPlansOnlyEligibleChanges() throws {
        try assertEligibleUpdate()
        try assertRemovedRuleArchive()
        try assertExceptionsArePreserved()
    }

    private func assertEligibleUpdate() throws {
        let eligible = try migration(for: "eligible")
        guard case .update(let eligibleFields) = eligible else {
            Issue.record("Expected eligible Todo to be updated")
            return
        }
        #expect(eligibleFields["title"] as? String == "eligible-v2")
        #expect(eligibleFields["guide_version"] as? Int == 2)
        #expect(eligibleFields["window_start"] as? String == "2026-01-11")
        #expect(eligibleFields["window_end"] as? String == "2026-01-11")
        #expect(eligibleFields["sort_order"] as? Int == 7)
        #expect(eligibleFields["task_type"] as? String == TaskType.preEventCountdown.rawValue)
        #expect(repo.decodeScheduleRule(eligibleFields["schedule_rule"]) == approvedItem("eligible")?.scheduleRule)
    }

    private func assertRemovedRuleArchive() throws {
        let archived = try migration(for: "removed")
        guard case .archive(let archivedFields) = archived else {
            Issue.record("Expected removed rule Todo to be archived")
            return
        }
        #expect(archivedFields["status"] as? String == TodoStatus.archived.rawValue)
        #expect(archivedFields["previous_status"] as? String == TodoStatus.pending.rawValue)
        #expect(archivedFields["archive_reason"] as? String == "guideRuleRemoved")
    }

    private func assertExceptionsArePreserved() throws {
        let modifiedTitle = try migration(for: "exception", title: "Parent custom title")
        #expect(modifiedTitle.isNoChange)

        let pinnedIntent = repo.encodeShiftIntent(.pinned(
            windowStart: anchorDate,
            windowEnd: anchorDate,
            precision: .day
        ))
        let pinned = try migration(for: "pinned", shiftIntent: pinnedIntent)
        #expect(pinned.isNoChange)

        let terminal = try migration(for: "terminal", status: .done)
        #expect(terminal.isNoChange)
    }

    private func migration(
        for itemId: String,
        title: String? = nil,
        shiftIntent: [String: Any]? = nil,
        status: TodoStatus = .pending
    ) throws -> GuideUpgradeTodoMigration {
        try repo.guideUpgradeTodoMigration(
            data: todoData(for: itemId, title: title, shiftIntent: shiftIntent, status: status),
            currentGuide: currentGuide,
            approvedGuide: approvedGuide,
            anchorDate: anchorDate,
            toVersion: 2
        )
    }

    private func todoData(
        for itemId: String,
        title: String? = nil,
        shiftIntent: [String: Any]? = nil,
        status: TodoStatus = .pending
    ) throws -> [String: Any] {
        let item = try #require(currentGuide.items.first { $0.id == itemId })
        let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
        return [
            "source_guide_item_id": item.id,
            "title": title ?? item.title,
            "status": status.rawValue,
            "shift_intent": shiftIntent ?? repo.encodeShiftIntent(.none),
            "schedule_rule": repo.encodeScheduleRule(item.scheduleRule) ?? [:],
            "sort_order": item.sortOrder,
            "task_type": item.taskType?.rawValue as Any,
            "window_start": window.windowStart,
            "window_end": window.windowEnd,
            "precision": window.precision.rawValue
        ]
    }

    private func approvedItem(_ id: String) -> GuideItem? {
        approvedGuide.items.first { $0.id == id }
    }

    private static func makeGuide(items: [GuideItem]) -> Guide {
        Guide(
            id: "migration-guide",
            anchorType: .birthDate,
            schoolSystem: nil,
            title: "Migration",
            subtitle: "Guide migration fixture",
            icon: "calendar",
            items: items
        )
    }

    private static func guideItem(
        _ id: String,
        _ suffix: String,
        day: Int,
        sortOrder: Int,
        taskType: TaskType
    ) -> GuideItem {
        GuideItem(
            id: id,
            title: "\(id)-\(suffix)",
            scheduleRule: ScheduleRule(distance: DateComponents(day: day)),
            sortOrder: sortOrder,
            taskType: taskType
        )
    }
}

private extension GuideUpgradeTodoMigration {
    var isNoChange: Bool {
        if case .noChange = self {
            return true
        }
        return false
    }
}
