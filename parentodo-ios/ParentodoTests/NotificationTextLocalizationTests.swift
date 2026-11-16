import Foundation
import Testing
@testable import Parentodo

struct NotificationCopy: Equatable, Sendable {
    let title: String
    let body: String
}

private func inLanguage<T>(_ language: String, _ read: () throws -> T) throws -> T {
    let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
    let bundle = try #require(Bundle(path: path))
    return try NotificationText.$bundle.withValue(bundle, operation: read)
}

private func copy(_ descriptor: NotificationDescriptor?) throws -> NotificationCopy {
    let descriptor = try #require(descriptor)
    return NotificationCopy(title: descriptor.title, body: descriptor.body)
}

/// Notification text must follow the app language, so each scheduler is read through one `.lproj` bundle.
@Suite("Notification text localization")
struct NotificationTextLocalizationTests {
    @Test("Hard legal T-0 alert", arguments: [
        ("en", NotificationCopy(
            title: "Today is the deadline: Birth registration",
            body: "Today is your last day. Complete this now to meet the requirement."
        )),
        ("ja", NotificationCopy(
            title: "今日が期限です：Birth registration",
            body: "今日が最終日です。期限に間に合うよう、今すぐ完了しましょう。"
        )),
        ("ko", NotificationCopy(
            title: "오늘이 마감일이에요: Birth registration",
            body: "오늘이 마지막 날이에요. 기한을 지키려면 지금 완료하세요."
        ))
    ])
    func hardLegalDeadlineDay(language: String, expected: NotificationCopy) throws {
        let todo = makeTodo(title: "Birth registration", windowStart: "2026-04-01", windowEnd: "2026-04-11")
        let actual = try inLanguage(language) {
            let descriptors = HardLegalScheduler.schedule(for: todo, now: date(2026, 4, 1), calendar: .current)
            return try copy(descriptors.first { $0.userInfo["alertType"] == "t0" })
        }
        #expect(actual == expected)
    }

    @Test("Daily habit initial alert", arguments: [
        ("en", NotificationCopy(
            title: "Time for your daily habit",
            body: "Just a gentle reminder: \"Reading\" is waiting for you today. Small steps add up."
        )),
        ("ja", NotificationCopy(
            title: "毎日の習慣の時間です",
            body: "今日も「Reading」が待っています。小さな積み重ねが大切です。"
        )),
        ("ko", NotificationCopy(
            title: "매일 하는 습관을 할 시간이에요",
            body: "오늘도 \"Reading\"이(가) 기다리고 있어요. 작은 걸음이 모여 큰 변화가 돼요."
        ))
    ])
    func dailyHabitInitial(language: String, expected: NotificationCopy) throws {
        let todo = makeTodo(title: "Reading", taskType: .dailyRecurringHabit)
        let actual = try inLanguage(language) {
            try copy(DailyHabitScheduler.initialDescriptor(for: todo, now: date(2026, 4, 1)))
        }
        #expect(actual == expected)
    }

    @Test("Daily habit batched alert", arguments: [
        ("en", NotificationCopy(
            title: "Your 3 daily habits are ready",
            body: "You've got 3 habits lined up for today. When you're ready, each one is a small win."
        )),
        ("ja", NotificationCopy(
            title: "今日の習慣が3件あります",
            body: "今日は3件の習慣があります。準備ができたら始めましょう。一つひとつが小さな達成です。"
        )),
        ("ko", NotificationCopy(
            title: "오늘의 습관 3개가 준비됐어요",
            body: "오늘 할 습관이 3개 있어요. 준비되면 시작해 보세요. 하나하나가 작은 성취예요."
        ))
    ])
    func dailyHabitBatched(language: String, expected: NotificationCopy) throws {
        let todos = (1...3).map { makeTodo(id: "habit-\($0)", taskType: .dailyRecurringHabit) }
        let actual = try inLanguage(language) {
            try copy(DailyHabitScheduler.batchedInitialDescriptor(for: todos, now: date(2026, 4, 1)))
        }
        #expect(actual == expected)
    }

    @Test("Daily habit follow-ups", arguments: [
        ("en", [
            NotificationCopy(
                title: "Still time today: Reading",
                body: "No pressure — you still have time. Even a few minutes counts for building this habit."
            ),
            NotificationCopy(
                title: "Evening check-in: Reading",
                body: """
                    The day's winding down. If you haven't done it yet, \
                    there's still a little time — you've got this.
                    """
            )
        ]),
        ("ja", [
            NotificationCopy(
                title: "今日はまだ間に合います：Reading",
                body: "焦らなくて大丈夫。まだ時間はあります。数分だけでも習慣づくりにつながります。"
            ),
            NotificationCopy(
                title: "夜の確認：Reading",
                body: "そろそろ一日が終わります。まだなら、もう少しだけ時間があります。きっとできます。"
            )
        ]),
        ("ko", [
            NotificationCopy(
                title: "오늘 아직 시간이 있어요: Reading",
                body: "부담 갖지 마세요. 아직 시간이 있어요. 몇 분만 해도 습관을 만드는 데 도움이 돼요."
            ),
            NotificationCopy(
                title: "저녁 확인: Reading",
                body: "하루가 저물어 가요. 아직 하지 않았다면 조금 시간이 남아 있어요. 할 수 있어요."
            )
        ])
    ])
    func dailyHabitFollowUps(language: String, expected: [NotificationCopy]) throws {
        let todo = makeTodo(title: "Reading", taskType: .dailyRecurringHabit)
        let actual = try inLanguage(language) {
            DailyHabitScheduler.followUpDescriptors(
                for: todo,
                initialHour: 9,
                forDate: date(2026, 4, 1),
                now: date(2026, 4, 1, hour: 6)
            ).map { NotificationCopy(title: $0.title, body: $0.body) }
        }
        #expect(actual == expected)
    }

    @Test("Briefing with one pending Todo", arguments: [
        ("en", "Today: 1 task pending"),
        ("ja", "今日：未完了のTodoが1件あります"),
        ("ko", "오늘: 남은 할 일 1개")
    ])
    func briefingPending(language: String, expectedTitle: String) throws {
        let todo = makeTodo(taskType: .trueFuzzyWindow, windowStart: "2026-04-10", windowEnd: "2026-04-10")
        let actual = try inLanguage(language) {
            try copy(BriefingScheduler.descriptors(track2Todos: [todo], today: date(2026, 4, 10)).first)
        }
        #expect(actual == NotificationCopy(title: expectedTitle, body: "• Test Todo"))
    }

    @Test("Briefing preview overflow", arguments: [
        ("en", "\n+2 more"),
        ("ja", "\nほか2件"),
        ("ko", "\n외 2개")
    ])
    func briefingOverflow(language: String, expectedSuffix: String) throws {
        let todos = (1...5).map {
            makeTodo(id: "t-\($0)", taskType: .trueFuzzyWindow, windowStart: "2026-04-10", windowEnd: "2026-04-10")
        }
        let config = BriefingDisplayConfig(maxPreviewItems: 3, locale: .current)
        let body = try inLanguage(language) {
            BriefingScheduler.descriptors(
                track2Todos: todos,
                today: date(2026, 4, 10),
                displayConfig: config
            ).first?.body
        }
        #expect(body?.hasSuffix(expectedSuffix) == true)
    }

    @Test("Briefing with every Todo done", arguments: [
        ("en", NotificationCopy(title: "Today's tasks — all done!", body: "Great job keeping up.")),
        ("ja", NotificationCopy(title: "今日のTodoはすべて完了しました！", body: "よく頑張っています。この調子で続けましょう。")),
        ("ko", NotificationCopy(title: "오늘 할 일을 모두 마쳤어요!", body: "잘 해내고 있어요. 이대로 계속해 보세요."))
    ])
    func briefingCongratulatory(language: String, expected: NotificationCopy) throws {
        let todo = makeTodo(
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            status: .done
        )
        let actual = try inLanguage(language) {
            try copy(BriefingScheduler.descriptors(track2Todos: [todo], today: date(2026, 4, 10)).first)
        }
        #expect(actual == expected)
    }

    @Test("Promoted Todo alert", arguments: [
        ("en", "Take a moment to review this todo."),
        ("ja", "このTodoを確認しておきましょう。"),
        ("ko", "이 할 일을 잠깐 확인해 보세요.")
    ])
    func promoted(language: String, expectedBody: String) throws {
        let todo = makeTodo(
            title: "Review task",
            taskType: .trueFuzzyWindow,
            windowStart: "2026-04-07",
            windowEnd: "2026-04-09"
        )
        let promotion = PromotionResult(
            todoId: todo.id,
            fromTrack: .track2Briefing,
            toTrack: .track1Individual,
            trigger: .auto,
            timestamp: date(2026, 4, 7, hour: 8)
        )
        let actual = try inLanguage(language) {
            try copy(PromotedTodoScheduler.schedule(for: todo, promotion: promotion).first)
        }
        #expect(actual == NotificationCopy(title: "Review task", body: expectedBody))
    }

    @Test("Habit streak recovery after three misses", arguments: [
        ("en", """
            It's okay to have a rough patch. Try starting with just 2 minutes \
            today — small steps rebuild the habit.
            """),
        ("ja", "うまくいかない時期があっても大丈夫。今日は2分だけ始めてみましょう。小さな一歩が習慣を取り戻します。"),
        ("ko", "잘 안 되는 때도 있어요. 오늘은 딱 2분만 해 보세요. 작은 걸음이 습관을 되살려요.")
    ])
    func habitStreakRecovery(language: String, expected: String) throws {
        let streak = HabitStreak(todoId: "habit-1", consecutiveMisses: 3)
        let actual = try inLanguage(language) { streak.missRecoverySuggestion }
        #expect(actual == expected)
    }
}
