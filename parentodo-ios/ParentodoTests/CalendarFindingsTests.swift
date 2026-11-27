import Foundation
import Testing
@testable import Parentodo

// Calendar oracle step 2 (design-calendar-v2 section 7 and 16). Each pin asserts what iOS computes TODAY for a
// golden, with the rule id (CR) it checks. Where today's value differs from the decided one, the pin goes red when
// the code changes in either direction; the fix commit (CS3 single clamp, CS4 shape rule, CS5 preview per mode)
// rewrites the pin to the decided value. The cost probe prints microseconds per row for the oracle's tier sizing.

@Suite("Calendar oracle findings pinned on iOS")
@MainActor
struct CalendarFindingsTests {
    nonisolated static let today = "2026-11-22"

    // MARK: - G08, G36: year + month offset (CR-014; F-1 fixed by fix/app-civil-month-math, F-6 by fix/ios-custom-month-shift)

    @Test("G08 CR-014: 2028-02-29 + {y1, m1} gives the decided 2029-03-29")
    func g08YearAndMonthOffset() throws {
        let start = try #require(CivilDatePolicy.parse("2028-02-29"))
        let shifted = try #require(DateComponents(year: 1, month: 1).applyingAsSingleTodoOffset(to: start))
        #expect(CivilDatePolicy.format(shifted) == "2029-03-29")
    }

    @Test("G36 CR-014 CR-022: anchored 2028-02-29, distance {day 0}, solo relative {y1, m1} writes the decided 2029-03-29..03-29")
    func g36AnchoredYearAndMonthOffset() throws {
        let anchor = try #require(CivilDatePolicy.parse("2028-02-29"))
        let todo = Self.anchoredGuideTodo(
            rule: ScheduleRule(distance: DateComponents(day: 0)),
            windowStart: "2028-02-29",
            windowEnd: "2028-02-29",
            shiftIntent: .unchanged
        )
        let changed = try ScheduleShiftService.shiftSolo(
            target: todo,
            allTodos: [todo],
            offset: DateComponents(year: 1, month: 1),
            intent: .relative,
            anchorDates: [todo.id: anchor],
            today: Self.today
        )
        // A rule with no duration ends on its start (the G36 decision, SR-023), as goldens.json G36 expects.
        #expect(changed.map { [$0.windowStart, $0.windowEnd] } == [["2029-03-29", "2029-03-29"]])
    }

    // MARK: - G19: Custom whole month, stepper +1 month (CR-075 shape rule, F-2, F-3)

    @Test("G19 CR-075: Custom Feb 1-28 stepper +1 month sends {day: 28} soloPinned and previews and writes the decided 03-01..03-31",
          ProcessWideStateSerialized())
    func g19CustomWholeMonthStepper() async throws {
        let target = makeScheduleEditTodo(guideId: nil, windowStart: "2027-02-01", windowEnd: "2027-02-28")
        let (store, repo) = Self.makeStore(todos: [target])
        var optimistic: [[String]] = []
        repo.chainShiftHandler = { @MainActor in
            optimistic = store.todos.map { [$0.windowStart, $0.windowEnd] }
            return store.todos
        }
        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow(Self.today))

        vm.step(.month, by: 1)
        let preview = Self.preview(vm)
        await vm.executeCustomShift()

        #expect(preview == ["2027-03-01", "2027-03-31"])
        #expect(vm.errorMessage == nil)
        #expect(repo.chainShiftTransactionCalled)
        #expect(repo.capturedChainShiftOffset == DateComponents(day: 28))
        #expect(repo.capturedChainShiftMode == .soloPinned)
        #expect(optimistic == [["2027-03-01", "2027-03-31"]])
        #expect(store.todos.map { [$0.windowStart, $0.windowEnd] } == [["2027-03-01", "2027-03-31"]])
    }

    // MARK: - G35: pinned anchored Guide Todo, +1 day soloRelative (CR-022 bridge, P2, F-5)

    @Test("G35 CR-022 P2: pinned 02-28 (baseline 01-30..31) +1 day soloRelative previews 03-01..03-01 and writes 03-01..03-02 today; decided both 03-01..03-02",
          ProcessWideStateSerialized())
    func g35PinnedBridgePreviewVersusWrite() async throws {
        let target = Self.anchoredGuideTodo(
            rule: ScheduleRule(distance: DateComponents(day: 0), windowDuration: .components(DateComponents(day: 2))),
            windowStart: "2027-02-28",
            windowEnd: "2027-02-28",
            shiftIntent: .pinned(start: "2027-02-28", end: "2027-02-28", precision: .day)
        )
        let (store, repo) = Self.makeStore(todos: [target], childBirthCivilDate: "2027-01-30")
        var optimistic: [[String]] = []
        repo.chainShiftHandler = { @MainActor in
            optimistic = store.todos.map { [$0.windowStart, $0.windowEnd] }
            return store.todos
        }
        let vm = ScheduleEditViewModel(todo: target, store: store, now: fixedNow(Self.today))

        vm.step(.day, by: 1)
        let preview = Self.preview(vm)
        await vm.executeShift(mode: .soloRelative)

        #expect(vm.errorMessage == nil)
        #expect(repo.capturedChainShiftOffset == DateComponents(day: 1))
        #expect(repo.capturedChainShiftMode == .soloRelative)
        #expect(preview == ["2027-03-01", "2027-03-01"])
        #expect(optimistic == [["2027-03-01", "2027-03-02"]])
    }

    // MARK: - Cost probe

    /// Prints "CALENDAR_COST <name> <µs per row>" (min of 3 runs) for the oracle's tier sizing. No time limit is
    /// asserted; the checksum proves the rows ran. A VM row is one Custom move end to end: a store over
    /// MockTodoRepository and a ScheduleEditViewModel are built, the stepper adds a month, executeCustomShift plans,
    /// applies the optimistic row and awaits the mock's committed result. vmSetupOnly is the same row without Apply.
    @Test("cost probe: microseconds per row for the calendar oracle", ProcessWideStateSerialized())
    func costProbe() async throws {
        let base = try #require(CivilDatePolicy.parse("2027-01-31"))
        let offsets = (0..<25).map { DateComponents(year: $0 % 3 - 1, month: $0 - 12, day: $0 % 7) }
        let helperRows = 20_000
        let helper = try Self.minOfThree(rows: helperRows) {
            var count = 0
            for row in 0..<helperRows where offsets[row % offsets.count].applyingAsSingleTodoOffset(to: base) != nil {
                count += 1
            }
            return count
        }

        let guideTodo = makeScheduleEditTodo(windowStart: "2027-01-31", windowEnd: "2027-02-06")
        let soloRows = 5_000
        let solo = try Self.minOfThree(rows: soloRows) {
            var count = 0
            for row in 0..<soloRows {
                count += try ScheduleShiftService.shiftSolo(
                    target: guideTodo,
                    allTodos: [guideTodo],
                    offset: offsets[row % offsets.count],
                    intent: .relative,
                    today: "2000-01-01"
                ).count
            }
            return count
        }

        let customTodo = makeScheduleEditTodo(guideId: nil, windowStart: "2027-02-01", windowEnd: "2027-02-28")
        let customRows = 5_000
        let custom = try Self.minOfThree(rows: customRows) {
            var count = 0
            for row in 0..<customRows {
                let newStart = try ScheduleShiftService.addDays(row % 400 + 1, to: customTodo.windowStart)
                if try ScheduleShiftService.shiftCustomTodo(target: customTodo, newStartDate: newStart).windowStart
                    == newStart {
                    count += 1
                }
            }
            return count
        }

        let vmRows = 100
        var setupBest = Double.infinity
        for _ in 0..<3 {
            let clock = ContinuousClock()
            var count = 0
            let elapsed = clock.measure {
                for _ in 0..<vmRows where Self.vmSetupRow(customTodo) { count += 1 }
            }
            #expect(count == vmRows)
            setupBest = min(setupBest, Self.microseconds(elapsed) / Double(vmRows))
        }
        var vmBest = Double.infinity
        for _ in 0..<3 {
            let clock = ContinuousClock()
            var count = 0
            let elapsed = await clock.measure {
                for _ in 0..<vmRows {
                    count += await Self.vmCustomMoveRow(customTodo) ? 1 : 0
                }
            }
            #expect(count == vmRows)
            vmBest = min(vmBest, Self.microseconds(elapsed) / Double(vmRows))
        }

        for (name, perRow) in [
            ("applyingAsSingleTodoOffset", helper),
            ("shiftSolo", solo),
            ("shiftCustomTodo", custom),
            ("vmSetupOnly", setupBest),
            ("vmExecuteCustomShift", vmBest)
        ] {
            print("CALENDAR_COST \(name) \(String(format: "%.2f", perRow)) us/row")
        }
    }

    // MARK: - Helpers

    private static func vmCustomMoveRow(_ todo: Todo) async -> Bool {
        let (store, repo) = makeStore(todos: [todo])
        repo.chainShiftHandler = { @MainActor in store.todos }
        let vm = ScheduleEditViewModel(todo: todo, store: store, now: fixedNow(today))
        vm.step(.month, by: 1)
        await vm.executeCustomShift()
        return repo.chainShiftTransactionCalled && store.todos.first?.windowStart == "2027-03-01"
    }

    /// The part of a VM row before Apply: store, view model and one stepper step.
    private static func vmSetupRow(_ todo: Todo) -> Bool {
        let (store, _) = makeStore(todos: [todo])
        let vm = ScheduleEditViewModel(todo: todo, store: store, now: fixedNow(today))
        vm.step(.month, by: 1)
        return vm.hasStepperChanges
    }

    private static func minOfThree(rows: Int, _ body: () throws -> Int) throws -> Double {
        var best = Double.infinity
        for _ in 0..<3 {
            let clock = ContinuousClock()
            var count = 0
            let elapsed = try clock.measure { count = try body() }
            #expect(count == rows)
            best = min(best, microseconds(elapsed) / Double(rows))
        }
        return best
    }

    private static func microseconds(_ duration: Duration) -> Double {
        let parts = duration.components
        return Double(parts.seconds) * 1_000_000 + Double(parts.attoseconds) / 1_000_000_000_000
    }

    private static func preview(_ vm: ScheduleEditViewModel) -> [String] {
        [vm.shiftedStartDate?.isoDateString ?? "nil", vm.shiftedEndDate?.isoDateString ?? "nil"]
    }

    private static func makeStore(
        todos: [Todo],
        childBirthCivilDate: String? = nil
    ) -> (FamilyDataStore, MockTodoRepository) {
        let repo = MockTodoRepository()
        let store = FamilyDataStore(
            todoRepo: repo,
            familyRepo: MockFamilyRepository(),
            userRepo: MockUserRepository()
        )
        seedActor(in: store)
        if let childBirthCivilDate {
            store.members.append(FamilyMemberInfo(
                id: "child-1", name: "Child", role: MemberRole.child.rawValue, gender: "Boy",
                isBorn: true, birthDate: CivilDatePolicy.parse(childBirthCivilDate),
                birthCivilDate: childBirthCivilDate
            ))
        }
        store.todos = todos
        return (store, repo)
    }

    private static func anchoredGuideTodo(
        rule: ScheduleRule,
        windowStart: String,
        windowEnd: String,
        shiftIntent: ShiftIntent
    ) -> Todo {
        Todo(
            id: "anchored-1",
            guideId: "guide-1",
            subscriptionId: "guide-1__child-1",
            title: "Anchored",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            anchorRef: AnchorRef(ownerMemberId: "child-1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: rule,
            shiftIntent: shiftIntent,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
