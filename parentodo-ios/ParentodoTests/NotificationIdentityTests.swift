import Testing
import Foundation
@testable import Parentodo

@Suite("NotificationIdentifier.extended")
struct NotificationIdentifierExtendedTests {
    @Test("dateKey(from:) returns yyyy-MM-dd formatted string")
    func dateKeyFormat() {
        var c = DateComponents()
        c.year = 2026; c.month = 4; c.day = 1
        let d = Calendar.current.date(from: c)!
        let key = NotificationIdentifier.dateKey(from: d)
        #expect(key == "2026-04-01")
    }

    @Test("identifiersForTodo returns empty when no matches")
    func noMatchesReturnsEmpty() {
        let result = NotificationIdentifier.identifiersForTodo(todoId: "abc", from: ["xyz_t0", "def_t1"])
        #expect(result.isEmpty)
    }

    @Test("added returns empty when old and new are equal")
    func addedEmptyWhenEqual() {
        let set: Set<String> = ["a", "b", "c"]
        let added = NotificationIdentifier.added(old: set, new: set)
        #expect(added.isEmpty)
    }

    @Test("removed returns empty when old is empty")
    func removedEmptyWhenOldEmpty() {
        let removed = NotificationIdentifier.removed(old: [], new: ["a", "b"])
        #expect(removed.isEmpty)
    }

    @Test("make produces correct format with all components")
    func makeCorrectFormat() {
        let id = NotificationIdentifier.make(todoId: "todo-123", alertType: "t7", dateKey: "2026-04-15")
        #expect(id == "todo-123_t7_2026-04-15")
    }

    @Test("prefix appends underscore")
    func prefixAppendsUnderscore() {
        #expect(NotificationIdentifier.prefix(for: "abc") == "abc_")
        #expect(NotificationIdentifier.prefix(for: "") == "_")
    }

}

@Suite("NotificationDescriptor")
struct NotificationDescriptorTests {
    @Test("NotificationPriority ordering: low < medium < high < critical")
    func priorityOrdering() {
        #expect(NotificationPriority.low < .medium)
        #expect(NotificationPriority.medium < .high)
        #expect(NotificationPriority.high < .critical)
    }

    @Test("NotificationPriority raw values are 0..3")
    func priorityRawValues() {
        #expect(NotificationPriority.low.rawValue == 0)
        #expect(NotificationPriority.medium.rawValue == 1)
        #expect(NotificationPriority.high.rawValue == 2)
        #expect(NotificationPriority.critical.rawValue == 3)
    }

    @Test("NotificationDescriptor fields are preserved as constructed")
    func descriptorFieldsPreserved() {
        let triggerDate = Date()
        let d = NotificationDescriptor(
            identifier: "id-1",
            title: "My Title",
            body: "My Body",
            triggerDate: triggerDate,
            cadence: .daily,
            priority: .critical,
            categoryIdentifier: "myCategory",
            userInfo: ["key": "value"]
        )
        #expect(d.identifier == "id-1")
        #expect(d.title == "My Title")
        #expect(d.body == "My Body")
        #expect(d.triggerDate == triggerDate)
        #expect(d.repeats == true)
        #expect(d.priority == .critical)
        #expect(d.categoryIdentifier == "myCategory")
        #expect(d.userInfo["key"] == "value")
    }

}

@Suite("NotificationLifecycle")
struct LifecycleTests {
    @Test("NotificationIdentifier.prefix produces correct prefix")
    func prefixFormat() {
        let prefix = NotificationIdentifier.prefix(for: "abc123")
        #expect(prefix == "abc123_")
    }

    @Test("identifiers contain todoId via prefix matching")
    func identifiersContainTodoId() {
        let todoId = "todo-42"
        let identifiers = [
            "\(todoId)_t0_2026-04-01",
            "\(todoId)_t1_2026-04-01",
            "\(todoId)_initial_daily",
            "other-todo_t0_2026-04-01"
        ]
        let matched = NotificationIdentifier.identifiersForTodo(todoId: todoId, from: identifiers)
        #expect(matched.count == 3)
        for id in matched {
            #expect(id.hasPrefix(NotificationIdentifier.prefix(for: todoId)))
        }
    }

    @Test("make(todoId:alertType:dateKey:) produces correct format")
    func makeFormat() {
        let id = NotificationIdentifier.make(todoId: "t1", alertType: "t0", dateKey: "2026-04-01")
        #expect(id == "t1_t0_2026-04-01")
    }

    @Test("repeatingKey is 'repeating'")
    func repeatingKeyValue() {
        #expect(NotificationIdentifier.repeatingKey == "repeating")
    }

    @Test("added() returns identifiers in new but not old")
    func addedDiff() {
        let old: Set<String> = ["a", "b"]
        let new: Set<String> = ["b", "c", "d"]
        let added = NotificationIdentifier.added(old: old, new: new)
        #expect(added == Set(["c", "d"]))
    }

    @Test("removed() returns identifiers in old but not new")
    func removedDiff() {
        let old: Set<String> = ["a", "b", "c"]
        let new: Set<String> = ["b"]
        let removed = NotificationIdentifier.removed(old: old, new: new)
        #expect(removed == Set(["a", "c"]))
    }

    @Test("HardLegalScheduler descriptors contain todoId in identifier")
    func hardLegalIdentifiersContainTodoId() {
        let todoId = "todo-99"
        let todo = makeTodo(
            id: todoId,
            taskType: .hardLegalDeadline,
            windowEnd: "2026-04-15"
        )
        let descriptors = HardLegalScheduler.schedule(for: todo, now: date(2026, 4, 1))
        for d in descriptors {
            #expect(d.identifier.hasPrefix("\(todoId)_"))
        }
    }

    @Test("DailyHabitScheduler initial descriptor identifier contains todoId")
    func habitIdentifierContainsTodoId() {
        let todoId = "habit-7"
        let todo = makeTodo(id: todoId, taskType: .dailyRecurringHabit)
        let descriptor = DailyHabitScheduler.initialDescriptor(for: todo, now: date(2026, 4, 1))
        #expect(descriptor?.identifier.hasPrefix("\(todoId)_") == true)
    }

}
