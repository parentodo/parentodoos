import Foundation

/// N11: the exact-day Siri capture's date building, moved out of the App intent so it runs on Models.
enum ExactCaptureResolver {
    /// A request ready to build, or a day that already ended.
    enum Outcome: Equatable {
        case ready(ResolvedCapture)
        case refusedPastWindow
    }

    struct ResolvedCapture: Equatable {
        let window: ResolvedWindow
        let selection: TodoDateSelection
        let today: String
        let firstWeekday: Int
    }

    static func resolve(
        day: Date,
        calendar: Calendar,
        today: Date
    ) -> Outcome {
        let year = calendar.component(.year, from: day)
        let month = calendar.component(.month, from: day)
        let dayOfMonth = calendar.component(.day, from: day)
        let window = DateSelection.resolve(
            chip: .month(year: year, month: month),
            portion: .specificDate,
            selectedDate: day,
            calendar: calendar
        )
        let todayString = today.isoDateString(in: calendar.timeZone)
        guard !GuideCreationItems.hasEnded(window, today: todayString) else {
            return .refusedPastWindow
        }
        return .ready(ResolvedCapture(
            window: window,
            selection: TodoDateSelection(
                kind: .month, year: year, month: month, portion: .date, day: dayOfMonth
            ),
            today: todayString,
            firstWeekday: calendar.firstWeekday
        ))
    }
}
