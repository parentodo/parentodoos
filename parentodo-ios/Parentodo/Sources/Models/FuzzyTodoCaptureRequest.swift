import Foundation

extension FuzzyTodoCapturePlan {
    static func request(
        for plan: FuzzyTodoCapturePlan,
        today: Date,
        calendar: Calendar = .current
    ) -> CustomTodoCreationRequest {
        let window: ResolvedWindow
        let selection: TodoDateSelection

        switch plan.scope {
        case let .month(year, month, portion):
            window = DateSelection.resolve(
                chip: .month(year: year, month: month),
                portion: monthPortion(portion),
                calendar: calendar,
                today: today
            )
            selection = TodoDateSelection(
                kind: .month, year: year, month: month, portion: portion
            )
        case let .week(kind):
            window = DateSelection.resolve(
                chip: kind == .nextWeek ? .nextWeek : .thisWeek,
                calendar: calendar,
                today: today
            )
            selection = TodoDateSelection(kind: kind)
        }

        return CustomTodoCreationRequest(
            title: plan.title,
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: nil,
            selection: selection,
            today: today.isoDateString,
            firstWeekday: calendar.firstWeekday
        )
    }

    static func monthPortion(
        _ portion: TodoDateSelection.Portion
    ) -> MonthPortionSelection {
        switch portion {
        case .early: return .early
        case .mid: return .mid
        case .late: return .late
        case .all, .date: return .whole
        }
    }
}
