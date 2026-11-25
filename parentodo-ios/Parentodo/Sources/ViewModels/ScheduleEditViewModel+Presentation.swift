import Foundation

extension ScheduleEditViewModel {
    var currentStartDate: Date? {
        Date.fromISODateString(todo.windowStart)
    }

    var currentEndDate: Date? {
        Date.fromISODateString(todo.windowEnd)
    }

    var shiftedStartDate: Date? {
        applyStepperDelta(to: currentStartDate)
    }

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

    var hasStepperChanges: Bool {
        totalDeltaDays != 0
    }

    var isGuideTodo: Bool {
        todo.guideId != nil
    }

    var guideName: String? {
        guard let guideId = todo.guideId else { return nil }
        guard let guideRecord = store.activeGuides.first(where: { $0.id == guideId }) else {
            return nil
        }
        return store.availableGuides.first(
            where: { $0.id == guideRecord.sourceGuideId }
        )?.displayTitle
    }

    var resolvedTargetDate: Date? {
        if let selectedDate {
            return normalizedDateOnly(selectedDate)
        }
        if hasStepperChanges {
            return shiftedStartDate
        }
        return nil
    }

    var deltaDays: Int? {
        guard let targetDate = resolvedTargetDate else { return nil }
        return try? ScheduleShiftService.daysBetween(
            todo.windowStart,
            targetDate.isoDateString
        )
    }

    var formattedCurrentStart: String {
        formatDate(currentStartDate)
    }

    var formattedCurrentEnd: String {
        formatDate(currentEndDate)
    }

    var formattedShiftedStart: String {
        formatDate(shiftedStartDate)
    }

    var formattedShiftedEnd: String {
        formatDate(shiftedEndDate)
    }

    var deltaDescription: String {
        let days = totalDeltaDays
        guard days != 0 else { return "" }
        let direction = days > 0
            ? AppStrings.guides("schedule.shift.direction.forward", defaultValue: "later")
            : AppStrings.guides("schedule.shift.direction.backward", defaultValue: "earlier")
        return "\(periodText(for: abs(days))) \(direction)"
    }

    var shiftDirectionText: String {
        (deltaDays ?? 0) > 0
            ? AppStrings.guides("schedule.shift.direction.forward", defaultValue: "later")
            : AppStrings.guides("schedule.shift.direction.backward", defaultValue: "earlier")
    }

    var shiftPeriodText: String {
        periodText(for: abs(deltaDays ?? 0))
    }

    var shiftConfirmText: String {
        String(
            format: AppStrings.guides(
                "schedule.shift.confirm",
                defaultValue: "\"%@\" will move %@ %@.\nMove following todos too?"
            ),
            store.displayTitle(for: todo),
            shiftPeriodText,
            shiftDirectionText
        )
    }

    func applyStepperDelta(to base: Date?) -> Date? {
        guard let base else { return nil }
        return stepperShiftOffset.applyingAsSingleTodoOffset(
            to: base,
            calendar: calendar
        )
    }

    var stepperShiftOffset: DateComponents {
        DateComponents(
            month: shiftMonths.nilIfZero,
            day: shiftDays.nilIfZero,
            weekOfYear: shiftWeeks.nilIfZero
        )
    }

    func normalizedDateOnly(_ date: Date) -> Date {
        Date.fromISODateString(date.isoDateString) ?? date
    }

    private func periodText(for absDays: Int) -> String {
        if absDays == 0 { return "" }
        if absDays < 7 {
            let key = absDays == 1 ? "schedule.period.day" : "schedule.period.days"
            let fallback = absDays == 1 ? "%d day" : "%d days"
            return String(
                format: AppStrings.guides(key, defaultValue: fallback),
                absDays
            )
        }
        let weeks = absDays / 7
        let remainDays = absDays % 7
        let weekKey = weeks == 1 ? "schedule.period.week" : "schedule.period.weeks"
        let weekFallback = weeks == 1 ? "%d week" : "%d weeks"
        let weekText = String(
            format: AppStrings.guides(weekKey, defaultValue: weekFallback),
            weeks
        )
        guard remainDays > 0 else { return weekText }
        let dayKey = remainDays == 1 ? "schedule.period.day" : "schedule.period.days"
        let dayFallback = remainDays == 1 ? "%d day" : "%d days"
        let dayText = String(
            format: AppStrings.guides(dayKey, defaultValue: dayFallback),
            remainDays
        )
        return "\(weekText) \(dayText)"
    }

    private func formatDate(_ date: Date?) -> String {
        guard let date else {
            return AppStrings.guides(
                "schedule.error.invalid_date",
                defaultValue: "This Todo has invalid schedule dates."
            )
        }
        let dateString = date.isoDateString
        return WindowDisplayFormatter.format(
            windowStart: dateString,
            windowEnd: dateString,
            precision: .day
        )
    }
}
