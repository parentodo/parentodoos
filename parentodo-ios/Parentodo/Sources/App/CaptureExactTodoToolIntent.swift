import AppIntents
import Foundation

#if compiler(>=6.4)
@available(iOS 27.3, *)
@AppIntent(.tool)
struct CaptureExactTodoToolIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Todo on an Exact Day", table: "Siri")
    static let description = IntentDescription(
        """
        Saves a Todo or appointment in ParenTodo for one exact calendar day. \
        Use when the person names a specific day. Keep the request in ParenTodo; \
        do not hand it to the Calendar app. Does not set a time, \
        book an appointment, or create a calendar event.
        """,
        searchKeywords: [
            "exact date", "specific day", "calendar day", "on that day"
        ]
    )

    @Parameter(
        title: LocalizedStringResource("Task Title", table: "Siri"),
        description: "The task or appointment title in the person's own words.",
        requestValueDialog: SiriDialog.taskPrompt
    )
    var taskTitle: String

    @Parameter(
        title: LocalizedStringResource("Day", table: "Siri"),
        description: "The exact calendar day the person named. Do not add a time.",
        kind: .date,
        requestValueDialog: SiriDialog.dayPrompt
    )
    var day: Date

    func perform() async throws -> some IntentResult & ProvidesDialog {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            return .result(dialog: SiriDialog.dialog("What is the task?", spoken: taskTitle))
        }
        do {
            guard try await FuzzyTodoCaptureRuntime.submit(
                makeRequest(title: title, calendar: calendar)
            ) else {
                return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: .appNotReady, spoken: taskTitle))
            }
            return .result(dialog: IntentDialog(
                stringLiteral: String(
                    format: SiriDialog.text("Saved \"%@\" in ParenTodo for %@.", spoken: taskTitle),
                    title,
                    SiriDialog.spokenDate(day, spoken: taskTitle)
                )
            ))
        } catch {
            return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: .failed, spoken: taskTitle))
        }
    }

    private func makeRequest(title: String, calendar: Calendar) -> CustomTodoCreationRequest {
        let year = calendar.component(.year, from: day)
        let month = calendar.component(.month, from: day)
        let dayOfMonth = calendar.component(.day, from: day)
        let window = DateSelection.resolve(
            chip: .month(year: year, month: month),
            portion: .specificDate,
            selectedDate: day,
            calendar: calendar
        )
        return CustomTodoCreationRequest(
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
            today: Date().isoDateString,
            firstWeekday: calendar.firstWeekday
        )
    }
}

#endif
