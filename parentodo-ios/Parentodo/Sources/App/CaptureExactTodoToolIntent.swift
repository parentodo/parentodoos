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
        let calendar = FuzzyTodoCaptureFlow.captureCalendar
        let title = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else {
            return .result(dialog: SiriDialog.dialog("What is the task?", spoken: taskTitle))
        }
        switch ExactTodoCaptureDecision.request(
            title: title, day: day, calendar: calendar, today: AppClock.device.now()
        ) {
        case .refusedPastWindow:
            return .result(dialog: IntentDialog(
                stringLiteral: ExactTodoCaptureText.refusedPastWindow(day: day, spoken: taskTitle)
            ))
        case .ready(let request):
            do {
                guard let state = try await FuzzyTodoCaptureRuntime.submitReportingServer(request) else {
                    return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: .appNotReady, spoken: taskTitle))
                }
                return .result(dialog: IntentDialog(
                    stringLiteral: ExactTodoCaptureDecision.reply(
                        for: state, title: title, day: day, spoken: taskTitle
                    )
                ))
            } catch {
                return .result(dialog: IntentDialog(
                    stringLiteral: ExactTodoCaptureText.failed(spoken: taskTitle)
                ))
            }
        }
    }
}
#endif
