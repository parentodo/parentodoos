import Foundation
import Testing
@testable import Parentodo

/// S3b-1 pin: for the same inputs, the legacy ViewModel expression and the new engine value must agree.
/// The legacy bodies are transcribed here so a behavior change shows up as a failing expectation even after
/// the ViewModel delegates to the engine.
@Suite("S3b-1 schedule engine equivalence", .serialized)
@MainActor
struct ScheduleEngineEquivalenceTests {
    private var calendar: Calendar { Calendar.gregorian(matching: .current) }

    private func store(_ todos: [Todo]) -> FamilyDataStore {
        let store = FamilyDataStore()
        store.todos = todos
        return store
    }

    private func legacyStepperApplicable(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        today: String
    ) -> Bool {
        if target.guideId == nil {
            guard let start = Date.fromISODateString(target.windowStart),
                  let targetStart = offset.applyingAsSingleTodoOffset(to: start, calendar: calendar),
                  let row = try? ScheduleShiftService.shiftCustomTodo(
                    target: target, newStartDate: targetStart.isoDateString
                  ) else { return false }
            return row.windowEnd >= today
        }
        guard let rows = try? ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, offset: offset, intent: .relative, anchorDates: [:], today: today
        ) else { return false }
        return rows.allSatisfy { $0.windowEnd >= today }
    }

    private func legacyFloor(
        target: Todo,
        allTodos: [Todo],
        offset: DateComponents,
        mode: TodoShiftMode,
        today: String
    ) -> ShiftFeasibility {
        do {
            let rows: [Todo]
            switch mode {
            case .chain:
                rows = try ScheduleShiftService.shiftWithChain(
                    target: target, allTodos: allTodos, offset: offset, anchorDates: [:], today: today
                )
            case .soloRelative, .soloPinned:
                rows = try ScheduleShiftService.shiftSolo(
                    target: target, allTodos: allTodos, offset: offset,
                    intent: mode == .soloPinned ? .pinned : .relative, anchorDates: [:], today: today
                )
            }
            return rows.allSatisfy { $0.windowEnd >= today } ? .applicable : .refusedPastWindow
        } catch {
            return .unavailable(error.localizedDescription)
        }
    }

    @Test("U19/U20: the stepper Guide/Custom branch agrees for every offset")
    func stepperBranchAgrees() {
        let guide = makeScheduleEditTodo(windowStart: "2026-06-01", windowEnd: "2026-06-07", sortOrder: 1)
        let custom = makeScheduleEditTodo(guideId: nil, windowStart: "2026-06-01", windowEnd: "2026-06-07")
        for todo in [guide, custom] {
            let todos = [todo]
            let family = store(todos)
            for days in [-30, -7, -1, 0, 1, 7, 30] {
                let offset = DateComponents(day: days)
                let legacy = legacyStepperApplicable(
                    target: todo, allTodos: todos, offset: offset, today: "2026-06-03"
                )
                #expect(
                    family.stepperMoveIsApplicable(todo: todo, offset: offset, today: "2026-06-03") == legacy,
                    "guideId=\(todo.guideId ?? "nil") days=\(days)"
                )
            }
        }
    }

    @Test("N2: the mode floor agrees for chain, relative and pinned moves")
    func modeFloorAgrees() {
        let target = makeScheduleEditTodo(
            id: "target", windowStart: "2026-11-01", windowEnd: "2026-12-31", sortOrder: 1
        )
        let successor = makeScheduleEditTodo(
            id: "successor", windowStart: "2026-11-20", windowEnd: "2026-11-26", sortOrder: 2
        )
        let todos = [target, successor]
        let family = store(todos)
        for mode in [TodoShiftMode.chain, .soloRelative, .soloPinned] {
            for days in [-30, -1, 1, 30] {
                let offset = DateComponents(day: days)
                let legacy = legacyFloor(
                    target: target, allTodos: todos, offset: offset, mode: mode, today: "2026-11-14"
                )
                #expect(
                    family.moveFeasibility(todo: target, offset: offset, mode: mode, today: "2026-11-14") == legacy,
                    "mode=\(mode) days=\(days)"
                )
            }
        }
    }

    @Test("N2: the Custom move floor agrees and keeps the planner refusal")
    func customFloorAgrees() throws {
        let custom = makeScheduleEditTodo(guideId: nil, windowStart: "2026-03-01", windowEnd: "2026-03-31")
        let family = store([custom])
        for target in ["2026-02-01", "2026-04-01"] {
            let targetDate = try #require(Date.fromISODateString(target))
            let legacy: ShiftFeasibility
            do {
                let row = try ScheduleShiftService.shiftCustomTodo(target: custom, newStartDate: target)
                legacy = row.windowEnd >= "2026-03-15" ? .applicable : .refusedPastWindow
            } catch {
                legacy = .unavailable(error.localizedDescription)
            }
            #expect(
                family.customMoveFeasibility(todo: custom, targetDate: targetDate, today: "2026-03-15") == legacy
            )
        }
    }

    @Test("N3/N4: the request builder matches the legacy date arithmetic")
    func requestBuilderAgrees() throws {
        let todo = makeScheduleEditTodo(windowStart: "2026-01-15", windowEnd: "2026-01-31")
        let start = try #require(todo.windowStartDate)
        let end = try #require(todo.windowEndDate)
        for offset in [DateComponents(day: 3), DateComponents(month: 1), DateComponents(weekOfYear: -2)] {
            #expect(
                ShiftRequestBuilder.applying(offset, to: start, calendar: calendar)
                    == offset.applyingAsSingleTodoOffset(to: start, calendar: calendar)
            )
            #expect(
                ShiftRequestBuilder.shiftedWindowEnd(
                    offset, currentEnd: end, shiftedStart: start, calendar: calendar
                ) == offset.applyingAsSingleTodoOffset(toWindowEnd: end, shiftedStart: start, calendar: calendar)
            )
        }
        let target = try #require(Date.fromISODateString("2026-02-20"))
        #expect(
            ShiftRequestBuilder.totalDays(from: start, to: target, calendar: calendar)
                == calendar.dateComponents([.day], from: start, to: target).day
        )
        #expect(
            try ShiftRequestBuilder.offset(from: todo, to: target)
                == DateComponents(day: try ScheduleShiftService.daysBetween(todo.windowStart, target.isoDateString))
        )
        #expect(
            try ShiftRequestBuilder.dayCount(windowStartOf: todo, targetDate: target)
                == (try ScheduleShiftService.daysBetween(todo.windowStart, target.isoDateString))
        )
        let legacyEnd = try? ScheduleShiftService.customWindowEnd(
            start: todo.windowStart, end: todo.windowEnd, newStart: target.isoDateString
        )
        #expect(ShiftRequestBuilder.customWindowEnd(start: todo, newStart: target) == legacyEnd)
    }

    @Test("N5/N6/N7: the custom date resolver matches the legacy form")
    func customDateResolverAgrees() throws {
        let chips: [DateChipCategory] = [
            .today, .tomorrow, .thisWeek, .nextWeek, .month(year: 2026, month: 2), .month(year: 2026, month: 11)
        ]
        let portions: [MonthPortionSelection] = [.whole, .early, .mid, .late, .specificDate]
        let today = try #require(Date.fromISODateString("2026-11-20"))
        for chip in chips {
            // month scope
            let legacyScope: ClosedRange<Date>? = {
                guard case .month(let year, let month) = chip else { return nil }
                guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let nextMonthStart = calendar.addingCivilMonths(1, to: start),
                      let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
                else { return nil }
                return start...end
            }()
            #expect(CustomDateSelection.monthScope(chip: chip, calendar: calendar) == legacyScope)
            for portion in portions {
                #expect(
                    CustomDateSelection.isPortionSelectable(
                        portion, chip: chip, pastCheckDay: today, calendar: calendar
                    ) == legacySelectable(portion, chip: chip, today: today)
                )
                for selected in [nil, today] {
                    let selection = CustomDateSelection.Selection(chip: chip, portion: portion, selectedDate: selected)
                    #expect(
                        CustomDateSelection.saveSelection(selection, calendar: calendar)
                            == legacySaveSelection(chip: chip, portion: portion, selectedDate: selected)
                    )
                }
            }
        }
    }

    @Test("N7: the prefill agrees with the ViewModel's schedule lock and chip")
    func prefillAgreesWithViewModel() throws {
        let todos = [
            makeScheduleEditTodo(guideId: nil, id: "a", windowStart: "2026-11-20", windowEnd: "2026-11-20"),
            makeScheduleEditTodo(guideId: nil, id: "b", windowStart: "2026-11-01", windowEnd: "2026-11-30"),
            makeScheduleEditTodo(guideId: nil, id: "c", windowStart: "2027-02-17", windowEnd: "2027-02-17"),
            makeScheduleEditTodo(guideId: nil, id: "d", windowStart: "2027-02-01", windowEnd: "2027-02-28")
        ]
        let today = try #require(Date.fromISODateString("2026-11-20"))
        for todo in todos {
            let family = store([])
            let vm = NewEditViewModel(store: family, todo: todo, today: today, calendar: calendar)
            let prefill = CustomDateSelection.prefill(for: todo, today: today, calendar: calendar)
            #expect(vm.scheduleLocked == (prefill == nil), "scheduleLocked for \(todo.windowStart)")
            if let prefill {
                #expect(vm.selectedChip == prefill.chip)
                #expect(vm.selectedPortion == prefill.portion)
            }
        }
    }

    @Test("N8: the completion civil date matches the legacy formatter")
    func completionDateAgrees() throws {
        let family = FamilyDataStore()
        let days = ["2026-01-01", "2026-12-31", "2028-02-29"]
        for day in days {
            let date = try #require(Date.fromISODateString(day))
            var gregorian = Calendar(identifier: .gregorian)
            gregorian.timeZone = .current
            let components = gregorian.dateComponents([.year, .month, .day], from: date)
            let legacy = String(
                format: "%04d-%02d-%02d",
                components.year ?? 0, components.month ?? 0, components.day ?? 0
            )
            #expect(family.completionCivilDate(for: date) == legacy)
        }
    }

    private func legacySelectable(
        _ portion: MonthPortionSelection,
        chip: DateChipCategory,
        today: Date
    ) -> Bool {
        guard case .month(let year, let month) = chip else { return true }
        return DateSelection.isSelectable(
            year: year, month: month, portion: portion, calendar: calendar, today: today
        )
    }

    private func legacySaveSelection(
        chip: DateChipCategory,
        portion: MonthPortionSelection?,
        selectedDate: Date?
    ) -> TodoDateSelection? {
        switch chip {
        case .today: return TodoDateSelection(kind: .today)
        case .tomorrow: return TodoDateSelection(kind: .tomorrow)
        case .thisWeek: return TodoDateSelection(kind: .thisWeek)
        case .nextWeek: return TodoDateSelection(kind: .nextWeek)
        case .month(let year, let month):
            switch portion {
            case .early: return TodoDateSelection(kind: .month, year: year, month: month, portion: .early)
            case .mid: return TodoDateSelection(kind: .month, year: year, month: month, portion: .mid)
            case .late: return TodoDateSelection(kind: .month, year: year, month: month, portion: .late)
            case .specificDate:
                guard let selectedDate,
                      let scope = CustomDateSelection.monthScope(chip: chip, calendar: calendar),
                      scope.contains(selectedDate) else { return nil }
                let picked = calendar.dateComponents([.year, .month, .day], from: selectedDate)
                guard let y = picked.year, let m = picked.month, let d = picked.day else { return nil }
                return TodoDateSelection(kind: .month, year: y, month: m, portion: .date, day: d)
            case .whole, nil:
                return TodoDateSelection(kind: .month, year: year, month: month, portion: .all)
            }
        }
    }
}

@Suite("S3b-1 Home completion intent", .serialized)
@MainActor
struct HomeCompletionIntentEquivalenceTests {
    private func doneDose(windowStart: String) -> Todo {
        var todo = intervalTodo("dose-2", sortOrder: 2_000, windowStart: windowStart, minInterval: DateComponents(day: 10))
        todo.status = .done
        return todo
    }

    private func intervalTodo(
        _ id: String,
        sortOrder: Int,
        windowStart: String,
        minInterval: DateComponents?
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "sub-1",
            title: id,
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder), minIntervalFromPrevious: minInterval),
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private func family(_ todos: [Todo]) -> FamilyDataStore {
        let store = FamilyDataStore()
        store.todos = todos
        return store
    }

    @Test("N9: a pending Todo asks for the date, a done Todo reverts or asks for the interval")
    func intentBranches() {
        let pending = intervalTodo("dose-1", sortOrder: 1_000, windowStart: "2026-05-01", minInterval: nil)
        var done = doneDose(windowStart: "2026-05-20")
        done.id = "dose-2"
        let inside = family([pending, done])
        // 05-20 is 19 days after 05-01, so undoing keeps the 10-day interval: revert now.
        #expect(inside.completionIntent(for: "dose-2") == .revert)
        #expect(inside.completionIntent(for: "dose-1") == .recordDate)
        #expect(inside.completionIntent(for: "missing") == nil)

        let close = doneDose(windowStart: "2026-05-05")
        let violating = family([pending, close])
        if case .confirmRevert(let prompt)? = violating.completionIntent(for: close.id) {
            #expect(prompt.todoId == close.id)
        } else {
            Issue.record("a revert inside the interval must ask for confirmation")
        }
    }

    @Test("N9: the completion sheet completes only a pending Todo")
    func completeOnlyPending() {
        let pending = intervalTodo("dose-1", sortOrder: 1_000, windowStart: "2026-05-01", minInterval: nil)
        var done = doneDose(windowStart: "2026-05-20")
        done.id = "dose-2"
        let store = family([pending, done])
        #expect(store.completePendingTodo(todoId: "dose-1", occurredOn: "2026-05-01"))
        #expect(store.completePendingTodo(todoId: "dose-2", occurredOn: nil) == false)
        #expect(store.completePendingTodo(todoId: "missing", occurredOn: nil) == false)
    }
}
