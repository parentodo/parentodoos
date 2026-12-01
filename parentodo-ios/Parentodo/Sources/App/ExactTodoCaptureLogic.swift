import AppIntents
import Foundation

// Exact-day capture decisions live outside the 6.4 guard so the app's toolchain can
// compile and test them; only the @AppIntent(.tool) wrapper in CaptureExactTodoToolIntent
// needs 6.4. The wrapper is the only Sources/ caller.
enum ExactTodoCaptureRequest {
    case ready(CustomTodoCreationRequest)
    case refusedPastWindow
}

enum ExactTodoCaptureDecision {
    static func request(
        title: String,
        day: Date,
        calendar: Calendar,
        today: Date
    ) -> ExactTodoCaptureRequest {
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
        return .ready(CustomTodoCreationRequest(
            title: title,
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: nil,
            selection: TodoDateSelection(
                kind: .month, year: year, month: month, portion: .date, day: dayOfMonth
            ),
            today: todayString,
            firstWeekday: calendar.firstWeekday
        ))
    }

    static func reply(for state: TodoMutationState, title: String, day: Date, spoken: String) -> String {
        switch state {
        case .queued:
            return ExactTodoCaptureText.queued(title: title, spoken: spoken)
        case .acknowledged:
            return ExactTodoCaptureText.saved(title: title, day: day, spoken: spoken)
        case .rejected:
            return ExactTodoCaptureText.failed(spoken: spoken)
        }
    }
}

enum ExactTodoCaptureText {
    static func queued(title: String, spoken: String) -> String {
        String(
            format: SiriDialog.text("I'll add \"%@\" to ParenTodo once it's saved.", spoken: spoken),
            title
        )
    }

    static func saved(title: String, day: Date, spoken: String) -> String {
        String(
            format: SiriDialog.text("Saved \"%@\" in ParenTodo for %@.", spoken: spoken),
            title,
            SiriDialog.spokenDate(day, spoken: spoken)
        )
    }

    static func refusedPastWindow(day: Date, spoken: String) -> String {
        String(
            format: SiriDialog.text(
                "I can't add a Todo for %@ because that day has already passed.",
                spoken: spoken
            ),
            SiriDialog.spokenDate(day, spoken: spoken)
        )
    }

    static func failed(spoken: String) -> String {
        SiriDialog.text("I couldn't save that. Open ParenTodo to check.", spoken: spoken)
    }
}
