import Testing
import Foundation
@testable import Parentodo

/// Integration test: 7th grader + us_ca_grade_8 guide + shift first item to today → notifications.
///
/// Scenario:
/// 1. 7th grader (born 2012, CA) → school entry Sep 1, 2018
/// 2. Assign us_ca_grade_8 guide → all items resolve to Aug 2026+ (future)
/// 3. Before shift: all windows > 30 days → no local notifications
/// 4. Shift first item to today with chain → all subsequent items shift by same delta
/// 5. After shift: items within 30-day window → local notifications scheduled
///
/// This test does NOT require Firebase emulators — it tests the pure model layer:
/// ScheduleResolver → ScheduleShiftService → BriefingScheduler → RescheduleCoordinator.
@Suite("Guide Shift → Notification Scheduling", .serialized)
struct GuideShiftNotificationTests {

    // Fixed reference date for deterministic model-layer tests.
    // Apr 13, 2026 is a Monday.
    private static let referenceToday = makeDate(year: 2026, month: 4, day: 13)

    // Child born June 15, 2012 → CA school entry Sep 1, 2018.
    // In 2025–2026 school year: 7th grade (year 7 from entry).
    // 8th grade events (year 8) start Aug 2026.
    private static let childBirthDate = makeDate(year: 2012, month: 6, day: 15)
    private static let caSchoolSystem = SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6)

    // MARK: - Phase 1: Anchor date calculation

    @Test("School entry anchor for born-2012 child in CA is Sep 1, 2018")
    func anchorDateCalculation() {
        let anchor = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate,
            birthDate: Self.childBirthDate,
            isBorn: true,
            schoolSystem: Self.caSchoolSystem
        )

        let cal = Calendar(identifier: .gregorian)
        #expect(cal.component(.year, from: anchor) == 2018, "Entry year should be 2012+6=2018")
        #expect(cal.component(.month, from: anchor) == 9, "Entry month should be September")
        #expect(cal.component(.day, from: anchor) == 1, "Entry day should be 1st")
    }

    // MARK: - Phase 2: Resolved windows are all future

    @Test("All us_ca_grade_8 windows resolve beyond 30-day range for a 7th grader")
    func resolvedWindowsAllFuture() {
        let today = Self.referenceToday
        let cal = Calendar(identifier: .gregorian)
        let thirtyDaysOut = cal.date(byAdding: .day, value: 30, to: today)!

        let todos = Self.buildTodosFromGuide()

        print("=== Phase 2: Resolved windows (before shift) ===")
        for todo in todos {
            print("  \(todo.title): \(todo.windowStart) ~ \(todo.windowEnd)")
        }

        for todo in todos {
            guard let startDate = Date.fromISODateString(todo.windowStart) else {
                Issue.record("Failed to parse windowStart: \(todo.windowStart)")
                continue
            }
            #expect(
                startDate > thirtyDaysOut,
                "'\(todo.title)' windowStart=\(todo.windowStart) should be beyond 30d from \(today.isoDateString)"
            )
        }
    }

    // MARK: - Phase 3: BriefingScheduler returns nil before shift

    @Test("BriefingScheduler assigns no window for unshifted 8th-grade todos")
    func noWindowBeforeShift() {
        let today = Self.referenceToday
        let todos = Self.buildTodosFromGuide()

        for todo in todos {
            let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
            #expect(
                window == nil,
                "Before shift: '\(todo.title)' (\(todo.windowStart)) should have no briefing window, got \(window?.rawValue ?? "nil")"
            )
        }
    }

    // MARK: - Phase 4: Shift mechanics

    @Test("shiftWithChain moves first item to today and shifts all subsequent by same delta")
    func shiftWithChainMechanics() {
        let today = Self.referenceToday
        var todos = Self.buildTodosFromGuide()
        let firstTodo = todos[0]

        // Delta: pull from ~Aug 2026 to Apr 13, 2026
        let deltaDays = ScheduleShiftService.daysBetween(firstTodo.windowStart, today.isoDateString)
        #expect(deltaDays < 0, "Delta should be negative (pulling future → today), got \(deltaDays)")

        let shifted = ScheduleShiftService.shiftWithChain(
            target: firstTodo,
            allTodos: todos,
            deltaDays: deltaDays,
            today: today.isoDateString
        )

        // All open todos in the same guide should be shifted
        #expect(shifted.count == todos.count, "All \(todos.count) todos should shift, got \(shifted.count)")

        // Apply shifts
        for s in shifted {
            if let idx = todos.firstIndex(where: { $0.id == s.id }) {
                todos[idx] = s
            }
        }

        print("=== Phase 4: After shift (delta: \(deltaDays)d) ===")
        for todo in todos {
            print("  \(todo.title): \(todo.windowStart) ~ \(todo.windowEnd)")
        }

        // First todo should now start around today
        let firstStart = todos[0].windowStart
        let daysDiff = abs(ScheduleShiftService.daysBetween(firstStart, today.isoDateString))
        #expect(daysDiff <= 1, "First todo should be within 1d of today, got \(firstStart) (diff=\(daysDiff))")

        // All todos should accumulate the same relative shift intent.
        for todo in todos {
            guard case .relativeOffset(let offset) = todo.shiftIntent else {
                Issue.record("\(todo.title) expected relativeOffset shift intent")
                continue
            }
            #expect(offset.day == deltaDays, "\(todo.title) day offset=\(offset.day ?? 0), expected \(deltaDays)")
        }

        // Relative spacing preserved: item 2 should be ~30d after item 1
        let gap1to2 = ScheduleShiftService.daysBetween(todos[0].windowStart, todos[1].windowStart)
        #expect(gap1to2 > 20, "Gap item1→item2 should be ~1 month, got \(gap1to2)d")
    }

    // MARK: - Phase 5: BriefingScheduler finds windows after shift

    @Test("After shift, BriefingScheduler assigns windows for todos within 30-day range")
    func windowsAfterShift() {
        let today = Self.referenceToday
        var todos = Self.buildTodosFromGuide()

        // Shift
        let deltaDays = ScheduleShiftService.daysBetween(todos[0].windowStart, today.isoDateString)
        let shifted = ScheduleShiftService.shiftWithChain(
            target: todos[0], allTodos: todos, deltaDays: deltaDays,
            today: today.isoDateString
        )
        for s in shifted {
            if let idx = todos.firstIndex(where: { $0.id == s.id }) { todos[idx] = s }
        }

        // Check briefing windows
        var todosWithWindow: [(String, String, String, BriefingWindow?)] = []
        var inWindowCount = 0

        for todo in todos {
            let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
            todosWithWindow.append((todo.title, todo.windowStart, todo.windowEnd, window))
            if window != nil { inWindowCount += 1 }
        }

        print("=== Phase 5: BriefingWindow assignments ===")
        for (title, ws, we, win) in todosWithWindow {
            print("  \(title): \(ws)~\(we) → \(win?.rawValue ?? "nil")")
        }

        // First todo (shifted to today) MUST be in .today window
        #expect(
            todosWithWindow[0].3 == .today,
            "First todo shifted to today should be .today, got \(todosWithWindow[0].3?.rawValue ?? "nil")"
        )

        // At least 1 more todo should be in some window
        #expect(inWindowCount >= 2, "At least 2 todos in window after shift, got \(inWindowCount)")
    }

    // MARK: - Phase 6: BriefingScheduler.descriptors produces output

    @Test("BriefingScheduler produces descriptors for shifted todos in window")
    func descriptorsAfterShift() {
        let today = Self.referenceToday
        var todos = Self.buildTodosFromGuide()

        // Shift
        let deltaDays = ScheduleShiftService.daysBetween(todos[0].windowStart, today.isoDateString)
        let shifted = ScheduleShiftService.shiftWithChain(
            target: todos[0], allTodos: todos, deltaDays: deltaDays,
            today: today.isoDateString
        )
        for s in shifted {
            if let idx = todos.firstIndex(where: { $0.id == s.id }) { todos[idx] = s }
        }

        // All us_ca_g8 items are annualCalendarEvent → Track 2
        let track2Todos = todos.filter { TrackClassifier.classify(todo: $0) == .track2Briefing }
        #expect(track2Todos.count == todos.count, "All items should be Track 2 (annualCalendarEvent)")

        let descriptors = BriefingScheduler.descriptors(
            track2Todos: track2Todos,
            today: today,
            briefingConfig: .systemDefault
        )

        print("=== Phase 6: BriefingScheduler descriptors ===")
        for desc in descriptors {
            print("  \(desc.identifier): \(desc.title) (repeats=\(desc.repeats), priority=\(desc.priority))")
        }

        #expect(!descriptors.isEmpty, "Should produce at least 1 briefing descriptor after shift")

        // Should have a .today descriptor (first item is in .today window)
        let todayDescriptors = descriptors.filter { $0.identifier.contains("today") }
        #expect(!todayDescriptors.isEmpty, "Should have a 'today' briefing descriptor")
    }

    // MARK: - Phase 7: Full E2E with RescheduleCoordinator + MockNotificationCenter

    @Test("Full scenario: before shift → 0 notifications, after shift → notifications scheduled")
    @MainActor
    func fullScenarioWithCoordinator() async throws {
        // Reset process-wide coordinator state so this test's first reschedule
        // observes an empty `scheduledIdentifiers` set and a pristine launch-cleanup flag.
        RescheduleCoordinator.resetProcessLaunchCleanupForTesting()

        // Use real Date() for coordinator (it calls Date() internally in performReschedule)
        let now = Date()
        var todos = Self.buildTodosFromGuide()

        // --- Phase A: Before shift → no notifications ---
        let mockCenter = MockNotificationCenter()
        let coordinator = RescheduleCoordinator(notificationCenter: mockCenter)
        coordinator.todos = todos
        coordinator.members = [
            FamilyMemberInfo(
                id: "child-1", name: "Alex", role: "child",
                gender: "Boy", isBorn: true, birthDate: Self.childBirthDate
            )
        ]

        coordinator.rescheduleOnForeground()
        // Yield main actor to let the coordinator's Task complete
        try await Task.sleep(for: .milliseconds(300))

        let beforeCount = mockCenter.addedIdentifiers.count
        print("=== Phase 7A: Before shift — \(beforeCount) notifications ===")
        for id in mockCenter.addedIdentifiers { print("  \(id)") }

        #expect(beforeCount == 0, "Before shift: no notifications expected, got \(beforeCount)")

        // --- Phase B: Shift first item to today ---
        let deltaDays = ScheduleShiftService.daysBetween(todos[0].windowStart, now.isoDateString)
        let shifted = ScheduleShiftService.shiftWithChain(
            target: todos[0], allTodos: todos, deltaDays: deltaDays,
            today: now.isoDateString
        )
        for s in shifted {
            if let idx = todos.firstIndex(where: { $0.id == s.id }) { todos[idx] = s }
        }

        // --- Phase C: After shift → should have notifications ---
        mockCenter.reset()
        coordinator.todos = todos
        coordinator.rescheduleOnForeground()
        try await Task.sleep(for: .milliseconds(300))

        let afterCount = mockCenter.addedIdentifiers.count

        print("=== Phase 7C: After shift (delta: \(deltaDays)d) — \(afterCount) notifications ===")
        for id in mockCenter.addedIdentifiers { print("  \(id)") }
        print("--- Todo windows (with briefing window assignment) ---")
        for todo in todos {
            let window = BriefingScheduler.assignBriefingWindow(todo: todo, today: now)
            print("  \(todo.title): \(todo.windowStart)~\(todo.windowEnd) → \(window?.rawValue ?? "nil")")
        }

        #expect(afterCount > 0, "After shift: should have at least 1 notification, got \(afterCount)")
        #expect(
            afterCount > beforeCount,
            "After shift (\(afterCount)) should exceed before shift (\(beforeCount))"
        )
    }

    // MARK: - Diagnostic: print all resolved dates

    @Test("Diagnostic: print full resolved timeline for us_ca_grade_8 with 7th grader")
    func diagnosticTimeline() {
        let today = Self.referenceToday
        let cal = Calendar(identifier: .gregorian)
        let todos = Self.buildTodosFromGuide()

        // Shift
        let deltaDays = ScheduleShiftService.daysBetween(todos[0].windowStart, today.isoDateString)
        var shiftedTodos = todos
        let shifted = ScheduleShiftService.shiftWithChain(
            target: shiftedTodos[0], allTodos: shiftedTodos, deltaDays: deltaDays,
            today: today.isoDateString
        )
        for s in shifted {
            if let idx = shiftedTodos.firstIndex(where: { $0.id == s.id }) { shiftedTodos[idx] = s }
        }

        let thirtyDaysOut = cal.date(byAdding: .day, value: 30, to: today)!

        print("========================================")
        print("Reference today: \(today.isoDateString)")
        print("30-day horizon:  \(thirtyDaysOut.isoDateString)")
        print("Shift delta:     \(deltaDays) days")
        print("========================================")
        print("")
        print("BEFORE SHIFT:")
        for todo in todos {
            let bw = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
            print("  [\(todo.sortOrder)] \(todo.title)")
            print("       window: \(todo.windowStart) ~ \(todo.windowEnd)")
            print("       briefing: \(bw?.rawValue ?? "nil")")
        }
        print("")
        print("AFTER SHIFT:")
        for todo in shiftedTodos {
            let bw = BriefingScheduler.assignBriefingWindow(todo: todo, today: today)
            let inRange = isInRange(
                start: todo.windowStart, end: todo.windowEnd,
                today: today, thirtyDays: thirtyDaysOut
            )
            print("  [\(todo.sortOrder)] \(todo.title)")
            print("       window: \(todo.windowStart) ~ \(todo.windowEnd)")
            print("       briefing: \(bw?.rawValue ?? "nil")  |  in30dRange: \(inRange)")
        }

        // Descriptors
        let track2 = shiftedTodos.filter { TrackClassifier.classify(todo: $0) == .track2Briefing }
        let descs = BriefingScheduler.descriptors(
            track2Todos: track2, today: today, briefingConfig: .systemDefault
        )
        print("")
        print("DESCRIPTORS (\(descs.count)):")
        for d in descs {
            print("  \(d.identifier) — \(d.title)")
            print("       trigger: \(d.triggerDate) repeats: \(d.repeats)")
        }
        print("========================================")
    }

    // MARK: - Helpers

    private static func makeDate(year: Int, month: Int, day: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = 12
        return Calendar(identifier: .gregorian).date(from: components)!
    }

    private func isInRange(start: String, end: String, today: Date, thirtyDays: Date) -> Bool {
        guard let s = Date.fromISODateString(start),
              let e = Date.fromISODateString(end) else { return false }
        return s <= thirtyDays && e >= today
    }

    /// Build Todo objects from the full us_ca_grade_8 guide resolved against the 7th grader's anchor.
    private static func buildTodosFromGuide() -> [Todo] {
        let anchorDate = ScheduleResolver.resolveAnchorDate(
            anchorType: .schoolEntryDate,
            birthDate: childBirthDate,
            isBorn: true,
            schoolSystem: caSchoolSystem
        )

        let guide = makeFullUSCA8thGuide()
        let guideId = "test-guide-8th"

        return guide.items.enumerated().map { idx, item in
            let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
            return Todo(
                id: "todo-g8-\(idx + 1)",
                guideId: guideId,
                title: item.title,
                scheduleRule: item.scheduleRule,
                sortOrder: item.sortOrder,
                windowStart: window.windowStart,
                windowEnd: window.windowEnd,
                precision: window.precision,
                dueAt: window.dueAt,
                memo: nil,
                status: .open,
                completedAt: nil,
                taskType: item.taskType,
                createdAt: nil
            )
        }
    }

    /// Full us_ca_grade_8 guide — all 12 items, matching the bundled JSON exactly.
    private static func makeFullUSCA8thGuide() -> Guide {
        let items: [GuideItem] = [
            GuideItem(
                id: "us_ca_g8_01", title: "First day of school",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: -1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 1, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_02", title: "Back-to-School Night",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8),
                    target: DateComponents(day: 10),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 2, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_03", title: "Fall parent-teacher conferences",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 1),
                    windowDuration: .portion(.mid)
                ),
                sortOrder: 3, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_04", title: "Thanksgiving break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 2),
                    target: DateComponents(day: 25),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 4, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_05", title: "Winter break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 3),
                    target: DateComponents(day: 20),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 5, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_06", title: "Second semester starts",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 4),
                    target: DateComponents(day: 6),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 6, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_07", title: "High school application deadline",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 5),
                    target: DateComponents(day: 1),
                    windowDuration: .components(DateComponents(day: 14))
                ),
                sortOrder: 7, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_08", title: "CAASPP/SBAC state testing",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 7),
                    windowDuration: .components(DateComponents(month: 1))
                ),
                sortOrder: 8, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_09", title: "Spring break",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 6),
                    target: DateComponents(day: 25),
                    windowDuration: .components(DateComponents(day: 10))
                ),
                sortOrder: 9, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_10", title: "Field Day / Spring event",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 8),
                    target: DateComponents(weekOfMonth: 2),
                    windowDuration: .components(DateComponents(day: 7))
                ),
                sortOrder: 10, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_11", title: "8th grade promotion / graduation",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 9),
                    target: DateComponents(day: 5),
                    windowDuration: .components(DateComponents(day: 10))
                ),
                sortOrder: 11, taskType: .annualCalendarEvent
            ),
            GuideItem(
                id: "us_ca_g8_12", title: "Last day of school",
                scheduleRule: ScheduleRule(
                    distance: DateComponents(year: 8, month: 9),
                    target: DateComponents(day: 12),
                    windowDuration: .components(DateComponents(day: 5))
                ),
                sortOrder: 12, taskType: .annualCalendarEvent
            )
        ]

        return Guide(
            id: "us_ca_grade_8",
            anchorType: .schoolEntryDate,
            schoolSystem: SchoolSystem(entryMonth: 9, entryDay: 1, birthYearOffset: 6),
            title: "8th Grade (California)",
            subtitle: "Major events for 8th grade in California",
            icon: "🇺🇸",
            items: items
        )
    }
}
