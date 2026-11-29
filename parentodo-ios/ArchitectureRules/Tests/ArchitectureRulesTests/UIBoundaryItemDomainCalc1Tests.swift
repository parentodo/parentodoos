import XCTest
@testable import architecture_check

// The code each UI_NO_DOMAIN_CALC item moves out of the UI layer, copied from commit 8756773e (before the move).
// Each fixture sits at the path it came from and must report UI_NO_DOMAIN_CALC; the same text in Store/ must not.
final class UIBoundaryItemDomainCalc1Tests: XCTestCase {
    // Views/Contents/GuideDetailView.swift:59-65 at 8756773e
    func testU3() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/Contents/GuideDetailView.swift", #"""
        struct Fixture {
            private var baseEntryYear: Int? {
                let birthDate = selectedChild?.birthDate ?? (showDatePicker ? nil : pickedDate)
                guard isSchoolGuide, let birthDate else { return nil }
                let birthYear = Calendar.gregorian(matching: .current).component(.year, from: birthDate)
                let offset = guide.schoolSystem?.birthYearOffset ?? 6
                return birthYear + offset
            }
        }
        """#)
    }

    // Views/Contents/GuideDetailView.swift:72-83 at 8756773e
    func testU4() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/Contents/GuideDetailView.swift", #"""
        struct Fixture {
            private var resolvedAnchorDate: Date? {
                guard let child = selectedChild else { return nil }
                let birthDate = child.birthDate ?? pickedDate
                guard child.birthDate != nil || !showDatePicker else { return nil }
                return ScheduleResolver.resolveAnchorDate(
                    anchorType: guide.anchorType,
                    birthDate: birthDate,
                    isBorn: child.isBorn,
                    schoolSystem: guide.schoolSystem,
                    schoolEntryYearOverride: isSchoolGuide ? adjustedEntryYear : nil
                )
            }
        }
        """#)
    }

    // Views/Contents/GuideDetailView.swift:85-98 at 8756773e
    func testU5() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/Contents/GuideDetailView.swift", #"""
        struct Fixture {
            private var resolvedItems: [ResolvedGuideEntry] {
                guard let anchorDate = resolvedAnchorDate else { return [] }
                // SR-029: the same clock createFromGuide filters with, so the marker matches what is saved.
                let today = store.clock().isoDateString
                return guide.items.map { item in
                    let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
                    let isPast = GuideCreationItems.hasEnded(window, today: today)
                    return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
                }.sorted { $0.item.sortOrder < $1.item.sortOrder }
            }

            private var futureItemCount: Int {
                resolvedItems.count { !$0.isPast }
            }
        }
        """#)
    }

    // Views/Contents/GuideDetailView.swift:85-98 at 8756773e
    func testMutant1_ResolveBlockInViewsX() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "Views/X.swift", #"""
        struct Fixture {
            private var resolvedItems: [ResolvedGuideEntry] {
                guard let anchorDate = resolvedAnchorDate else { return [] }
                // SR-029: the same clock createFromGuide filters with, so the marker matches what is saved.
                let today = store.clock().isoDateString
                return guide.items.map { item in
                    let window = ScheduleResolver.resolve(anchor: anchorDate, rule: item.scheduleRule)
                    let isPast = GuideCreationItems.hasEnded(window, today: today)
                    return ResolvedGuideEntry(item: item, window: window, isPast: isPast)
                }.sorted { $0.item.sortOrder < $1.item.sortOrder }
            }

            private var futureItemCount: Int {
                resolvedItems.count { !$0.isPast }
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Feasibility.swift:72-83 at 8756773e
    func testU19() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Feasibility.swift", #"""
        struct Fixture {
            private func stepperOffsetIsApplicable(_ offset: DateComponents) -> Bool {
                let live = liveTodo
                guard isGuideTodo else {
                    guard let start = Date.fromISODateString(live.windowStart),
                          let targetStart = offset.applyingAsSingleTodoOffset(to: start, calendar: calendar) else {
                        return false
                    }
                    return (try? customWindowEndsOnOrAfterToday(live: live, targetStart: targetStart)) ?? false
                }
                guard let rows = try? shiftedRows(target: live, offset: offset, mode: .soloRelative) else { return false }
                return rows.allSatisfy { $0.windowEnd >= today }
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Execution.swift:191-221 at 8756773e
    func testU20() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Execution.swift", #"""
        struct Fixture {
            func validateGuideIntervalSelection() -> Bool {
                guard let shift = liveTodoAndTargetDate(
                    invalidTargetMessage: AppStrings.guides(
                        "schedule.error.invalid_schedule",
                        defaultValue: "The selected Todo has an invalid schedule."
                    )
                ) else {
                    return false
                }

                do {
                    let offset = try liveShiftOffset(
                        live: shift.live,
                        targetDate: shift.targetDate
                    )
                    let changed = try shiftedRows(target: shift.live, offset: offset, mode: .soloRelative)
                    guard changed.allSatisfy({ $0.windowEnd >= today }) else {
                        errorMessage = invalidTargetGuidance
                        isLoading = false
                        isDismissed = false
                        return false
                    }
                    errorMessage = nil
                    return true
                } catch {
                    errorMessage = error.localizedDescription
                    isLoading = false
                    isDismissed = false
                    return false
                }
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Feasibility.swift:41-54 at 8756773e
    func testN1() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Feasibility.swift", #"""
        struct Fixture {
            func shiftedRows(target: Todo, offset: DateComponents, mode: ShiftMode) throws -> [Todo] {
                let anchorDates = store.scheduleAnchorDates(for: store.todos)
                switch mode {
                case .withChain:
                    return try ScheduleShiftService.shiftWithChain(
                        target: target, allTodos: store.todos, offset: offset, anchorDates: anchorDates, today: today
                    )
                case .soloRelative, .soloPinned:
                    return try ScheduleShiftService.shiftSolo(
                        target: target, allTodos: store.todos, offset: offset,
                        intent: mode == .soloPinned ? .pinned : .relative, anchorDates: anchorDates, today: today
                    )
                }
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Execution.swift:92-104 at 8756773e
    func testN2() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Execution.swift", #"""
        struct Fixture {
            private func plannedRowsEndOnOrAfterToday(_ plan: () throws -> [Todo]) -> Bool {
                do {
                    let rows = try plan()
                    guard rows.allSatisfy({ $0.windowEnd >= today }) else {
                        setInvalidTargetErrorIfNeeded(invalidTargetGuidance)
                        return false
                    }
                    return true
                } catch {
                    errorMessage = error.localizedDescription
                    return false
                }
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Execution.swift:134-145, 244-247 at 8756773e
    func testN3() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Execution.swift", #"""
        struct Fixture {
            func liveShiftOffset(
                live: Todo,
                targetDate: Date
            ) throws -> DateComponents {
                guard selectedDate != nil else { return stepperShiftOffset }
                return DateComponents(
                    day: try ScheduleShiftService.daysBetween(
                        live.windowStart,
                        targetDate.isoDateString
                    )
                )
            }

            func validatedDeltaDays() throws -> Int {
                let targetString = resolvedTargetDate?.isoDateString ?? todo.windowStart
                return try ScheduleShiftService.daysBetween(todo.windowStart, targetString)
            }
        }
        """#)
    }

    // ViewModels/ScheduleEditViewModel+Presentation.swift:16-38 at 8756773e
    func testN4() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/ScheduleEditViewModel+Presentation.swift", #"""
        struct Fixture {
            var shiftedEndDate: Date? {
                guard let currentEndDate, let shiftedStartDate else { return nil }
                guard isGuideTodo else {
                    let end = try? ScheduleShiftService.customWindowEnd(
                        start: todo.windowStart, end: todo.windowEnd, newStart: shiftedStartDate.isoDateString
                    )
                    return end.flatMap(Date.fromISODateString)
                }
                return stepperShiftOffset.applyingAsSingleTodoOffset(
                    toWindowEnd: currentEndDate,
                    shiftedStart: shiftedStartDate,
                    calendar: calendar
                )
            }

            var totalDeltaDays: Int {
                guard let currentStartDate, let shiftedStartDate else { return 0 }
                return calendar.dateComponents(
                    [.day],
                    from: currentStartDate,
                    to: shiftedStartDate
                ).day ?? 0
            }
        }
        """#)
    }

    // ViewModels/NewEditViewModel+DateSelection.swift:12-19, 22-28 at 8756773e
    func testN5() throws {
        try expectRedHere("UI_NO_DOMAIN_CALC", at: "ViewModels/NewEditViewModel+DateSelection.swift", #"""
        struct Fixture {
            var monthScope: ClosedRange<Date>? {
                guard case .month(let year, let month) = selectedChip else { return nil }
                guard let start = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
                      let nextMonthStart = calendar.addingCivilMonths(1, to: start),
                      let end = calendar.date(byAdding: .second, value: -1, to: nextMonthStart)
                else { return nil }
                return start...end
            }

            var datePickerSeedDate: Date {
                let now = clock.now()
                guard case .month(let year, let month) = selectedChip else { return now }
                let today = calendar.dateComponents([.year, .month], from: now)
                if today.year == year, today.month == month { return calendar.startOfDay(for: now) }
                return calendar.date(from: DateComponents(year: year, month: month, day: 1)) ?? now
            }
        }
        """#)
    }
}
