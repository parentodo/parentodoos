import Foundation
import Testing
@testable import Parentodo

/// A Guide Todo stores its English item title; every notification must show the title Home shows.
@Suite("Notification Guide Todo display title")
struct NotificationDisplayTitleTests {
    static let languages = [
        ("en", "Confirm newborn pediatric visit"),
        ("ja", "新生児の小児科受診を確認する"),
        ("ko", "신생아 소아과 방문 확인하기")
    ]

    private func guideTodo(
        language: String,
        taskType: TaskType,
        windowStart: String = "2026-04-01",
        windowEnd: String = "2026-04-11",
        title: String = "Confirm newborn pediatric visit"
    ) throws -> Todo {
        let stored = Todo(
            id: "todo-pediatric",
            guideId: "us_ca_baby_first_year",
            sourceGuideItemId: "us_ca_bfy_01",
            title: title,
            sortOrder: 0,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: taskType,
            createdAt: nil
        )
        let guides = GuideLoader.loadAll()
        #expect(guides.contains { $0.id == "us_ca_baby_first_year" }, "bundled Guide fixture is missing")
        let resolved = TodoTitleResolver.displayTitled([stored], guides: guides, locale: Locale(identifier: language))
        return try #require(resolved.first)
    }

    private func inLanguage<T>(_ language: String, _ read: () throws -> T) throws -> T {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        return try NotificationText.$bundle.withValue(bundle, operation: read)
    }

    @Test("Hard legal deadline title", arguments: languages)
    func hardLegal(language: String, itemTitle: String) throws {
        let todo = try guideTodo(language: language, taskType: .hardLegalDeadline)
        let titles = try inLanguage(language) {
            HardLegalScheduler.schedule(for: todo, now: date(2026, 4, 1), calendar: .current).map(\.title)
        }
        #expect(!titles.isEmpty)
        #expect(titles.allSatisfy { $0.contains(itemTitle) }, "\(titles)")
    }

    @Test("Promoted Todo title", arguments: languages)
    func promoted(language: String, itemTitle: String) throws {
        let todo = try guideTodo(
            language: language, taskType: .trueFuzzyWindow, windowStart: "2026-04-07", windowEnd: "2026-04-09"
        )
        let promotion = PromotionResult(
            todoId: todo.id,
            fromTrack: .track2Briefing,
            toTrack: .track1Individual,
            trigger: .auto,
            timestamp: date(2026, 4, 7, hour: 8)
        )
        let titles = try inLanguage(language) {
            PromotedTodoScheduler.schedule(for: todo, promotion: promotion).map(\.title)
        }
        #expect(!titles.isEmpty)
        #expect(titles.allSatisfy { $0 == itemTitle }, "\(titles)")
    }

    @Test("Daily habit initial and follow-up text", arguments: languages)
    func dailyHabit(language: String, itemTitle: String) throws {
        let todo = try guideTodo(language: language, taskType: .dailyRecurringHabit)
        let texts = try inLanguage(language) {
            let initial = try #require(DailyHabitScheduler.initialDescriptor(for: todo, now: date(2026, 4, 1)))
            let followUps = DailyHabitScheduler.followUpDescriptors(
                for: todo, initialHour: 9, forDate: date(2026, 4, 1), now: date(2026, 4, 1, hour: 6)
            )
            return [initial.body] + followUps.map(\.title)
        }
        #expect(texts.count == 3)
        #expect(texts.allSatisfy { $0.contains(itemTitle) }, "\(texts)")
    }

    @Test("Briefing preview line", arguments: languages)
    func briefing(language: String, itemTitle: String) throws {
        let todo = try guideTodo(
            language: language, taskType: .trueFuzzyWindow, windowStart: "2026-04-10", windowEnd: "2026-04-10"
        )
        let body = try inLanguage(language) {
            BriefingScheduler.descriptors(track2Todos: [todo], today: date(2026, 4, 10)).first?.body
        }
        #expect(body == "• \(itemTitle)")
    }

    @Test("An edited Guide Todo keeps the title the parent typed")
    func editedTitle() throws {
        let todo = try guideTodo(language: "ja", taskType: .hardLegalDeadline, title: "Pediatrician, Dr. Lee")
        #expect(todo.title == "Pediatrician, Dr. Lee")
    }
}
