import AppIntents
import FirebaseAuth
import Foundation
import Intents

@MainActor
protocol FuzzyTodoCapturing: AnyObject {
    func prepareForSiriCapture() async
    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws
    func captureCustomTodoReport(_ request: CustomTodoCreationRequest) async throws -> TodoMutationState
}

@MainActor
extension FuzzyTodoCapturing {
    /// A capture that only enqueues locally must not report a server save.
    func captureCustomTodoReport(
        _ request: CustomTodoCreationRequest
    ) async throws -> TodoMutationState {
        try await captureCustomTodo(request)
        return .queued
    }
}

extension FamilyDataStore: FuzzyTodoCapturing {
    func prepareForSiriCapture() async {
        guard familyId == nil, let uid = Auth.auth().currentUser?.uid else { return }
        await loadIfNeeded(uid: uid)
    }

    func captureCustomTodo(_ request: CustomTodoCreationRequest) async throws {
        try await createCustomTodos(request: request)
    }
}

@MainActor
enum FuzzyTodoCaptureRuntime {
    static weak var capture: (any FuzzyTodoCapturing)?

    static func submit(_ request: CustomTodoCreationRequest) async throws -> Bool {
        guard let capture else { return false }
        await capture.prepareForSiriCapture()
        try await capture.captureCustomTodo(request)
        return true
    }

    static func submitReportingServer(
        _ request: CustomTodoCreationRequest
    ) async throws -> TodoMutationState? {
        guard let capture else { return nil }
        await capture.prepareForSiriCapture()
        return try await capture.captureCustomTodoReport(request)
    }
}

enum FuzzyTodoCaptureOutcome: Error {
    case queued(FuzzyTodoCapturePlan)
    case saved(FuzzyTodoCapturePlan)
    case needsYear
    case missingTask
    case missingSchedule
    case needsInfo(String)
    case unsupportedAction(String)
    case unsupported(String)
    case unrecognized
    case appNotReady
    case failed
}

enum FuzzyTodoCaptureFlow {
    static func run(
        _ request: String,
        year: Int?,
        isSupported: Bool = FuzzyTodoCaptureAvailability.isSupported,
        resolve: (@Sendable (String, Int?) async -> Result<FuzzyTodoCapturePlan, FuzzyTodoCaptureOutcome>)? = nil
    ) async -> FuzzyTodoCaptureOutcome {
        let now = Date()
        let calendar = captureCalendar
        guard isSupported else {
            let reason = FuzzyTodoCaptureAvailability.reason
            SiriDialog.record("model=unsupported reason=\(reason)")
            return .unsupported(reason)
        }
        let resolution: Result<FuzzyTodoCapturePlan, FuzzyTodoCaptureOutcome>
        if let resolve {
            resolution = await resolve(request, year)
        } else {
            resolution = await resolvePlan(request, year: year, now: now, calendar: calendar)
        }
        switch resolution {
        case .failure(let outcome):
            return outcome
        case .success(let plan):
            return await submit(plan, now: now, calendar: calendar)
        }
    }

    static func submit(
        _ plan: FuzzyTodoCapturePlan,
        now: Date,
        calendar: Calendar
    ) async -> FuzzyTodoCaptureOutcome {
        SiriDialog.record("plan title=\(plan.title) scope=\(plan.scope)")
        do {
            let state = try await FuzzyTodoCaptureRuntime.submitReportingServer(
                FuzzyTodoCapturePlan.request(for: plan, today: now, calendar: calendar)
            )
            switch state {
            case nil: return .appNotReady
            case .queued: return .queued(plan)
            case .acknowledged: return .saved(plan)
            case .rejected: return .failed
            }
        } catch {
            return .failed
        }
    }

    static func resolvePlan(
        _ request: String,
        year: Int?,
        now: Date,
        calendar: Calendar
    ) async -> Result<FuzzyTodoCapturePlan, FuzzyTodoCaptureOutcome> {
        guard #available(iOS 26.0, *),
              let spec = await FuzzyTodoModelReader.read(request, today: now) else {
            SiriDialog.record("model=miss request=\(request)")
            return .failure(.unrecognized)
        }
        let intent = spec.intent.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if intent == "unsupported" {
            let text = spec.question.trimmingCharacters(in: .whitespacesAndNewlines)
            SiriDialog.record("model=unsupported-action request=\(request)")
            return .failure(.unsupportedAction(
                text.isEmpty ? SiriDialog.text("ParenTodo cannot do that.", spoken: request) : text
            ))
        }
        if let plan = TodoCaptureSpecMapping.plan(
            from: spec, today: now, calendar: calendar, explicitYear: year
        ) {
            SiriDialog.record("model=primary title=\(plan.title) request=\(request)")
            return .success(plan)
        }
        let question = spec.question.trimmingCharacters(in: .whitespacesAndNewlines)
        if !question.isEmpty {
            SiriDialog.record("model=question \(question)")
            return .failure(.needsInfo(question))
        }
        return .failure(missingValue(for: spec))
    }

    static func unsupportedText(for reason: String) -> String {
        switch reason {
        case "modelNotReady":
            return "Apple Intelligence is still preparing on this device. Try again in a few minutes."
        case "appleIntelligenceNotEnabled":
            return "Turn on Apple Intelligence in Settings, then ask again."
        case "deviceNotEligible":
            return "This device does not support Apple Intelligence."
        default:
            return "This device cannot add a Todo by voice. Apple Intelligence is not available."
        }
    }

    static func missingValue(for spec: TodoCaptureSpec) -> FuzzyTodoCaptureOutcome {
        if spec.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return .missingTask }
        if spec.scope == nil { return .missingSchedule }
        return .needsYear
    }

    // A Gregorian calendar with the device locale keeps firstWeekday right on non-Gregorian devices.
    static var captureCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = .current
        calendar.timeZone = .current
        return calendar
    }

    static func dialog(for outcome: FuzzyTodoCaptureOutcome, spoken: String) -> IntentDialog {
        switch outcome {
        case .queued(let plan):
            return IntentDialog(stringLiteral: queuedText(for: plan, spoken: spoken))
        case .saved(let plan):
            return IntentDialog(stringLiteral: savedText(for: plan, spoken: spoken))
        case .needsYear:
            return SiriDialog.dialog(
                "Which year is this for? Please include it, for example, 'the middle of January 2027'.",
                spoken: spoken
            )
        case .missingTask:
            return SiriDialog.dialog("What should I add?", spoken: spoken)
        case .needsInfo(let question):
            return IntentDialog(stringLiteral: question)
        case .unsupportedAction(let text):
            return IntentDialog(stringLiteral: text)
        case .missingSchedule:
            return SiriDialog.dialog(
                "When should I add it? A day or a period such as next week works.",
                spoken: spoken
            )
        case .unsupported(let reason):
            return SiriDialog.dialog(unsupportedText(for: reason), spoken: spoken)
        case .unrecognized:
            return SiriDialog.dialog(
                "I couldn't tell when that is. Please name a period such as 'the middle of next month'.",
                spoken: spoken
            )
        case .appNotReady:
            return SiriDialog.dialog("Open ParenTodo and sign in, then try again.", spoken: spoken)
        case .failed:
            return SiriDialog.dialog("I couldn't save that. Open ParenTodo to check.", spoken: spoken)
        }
    }

    static func queuedText(for plan: FuzzyTodoCapturePlan, spoken: String) -> String {
        String(
            format: SiriDialog.text("I'll add \"%@\" to ParenTodo once it's saved.", spoken: spoken),
            plan.title
        )
    }

    static func savedText(for plan: FuzzyTodoCapturePlan, spoken: String) -> String {
        switch plan.scope {
        case let .month(year, month, portion):
            let template: String
            switch portion {
            case .early:
                template = "Saved \"%@\" in ParenTodo for the early part of %@ %d."
            case .mid:
                template = "Saved \"%@\" in ParenTodo for the middle of %@ %d."
            case .late:
                template = "Saved \"%@\" in ParenTodo for the late part of %@ %d."
            default:
                template = "Saved \"%@\" in ParenTodo for all of %@ %d."
            }
            return String(
                format: SiriDialog.text(template, spoken: spoken),
                plan.title,
                monthName(month, spoken: spoken),
                year
            )
        case let .week(kind):
            let template = kind == .nextWeek
                ? "Saved \"%@\" in ParenTodo for next week."
                : "Saved \"%@\" in ParenTodo for this week."
            return String(format: SiriDialog.text(template, spoken: spoken), plan.title)
        }
    }

    private static func monthName(_ month: Int, spoken: String) -> String {
        let names = [
            "January", "February", "March", "April", "May", "June",
            "July", "August", "September", "October", "November", "December"
        ]
        guard (1...12).contains(month) else { return "\(month)" }
        return SiriDialog.text(names[month - 1], spoken: spoken)
    }
}

struct CaptureFuzzyTodoIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Todo by Time Period", table: "Siri")
    static let description = IntentDescription(
        "Adds a Todo to ParenTodo when a time period is spoken, such as next month or this week."
    )
    static var openAppWhenRun: Bool { false }

    @Parameter(
        title: LocalizedStringResource("Request", table: "Siri"),
        description: "Full request with the task and period in the person's original language.",
        requestValueDialog: SiriDialog.addPrompt
    )
    var request: String

    @Parameter(title: LocalizedStringResource("Year", table: "Siri"), requestValueDialog: SiriDialog.yearPrompt)
    var year: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Add \(\.$request)", table: "Siri")
    }

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await FuzzyTodoCaptureFlow.run(request, year: year)
        if case .needsYear = outcome {
            throw $year.needsValueError(SiriDialog.yearPrompt)
        }
        return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: outcome, spoken: request))
    }
}

#if compiler(>=6.4)
@available(iOS 27.3, *)
@AppIntent(.tool)
struct CaptureFuzzyTodoToolIntent: AppIntent {
    static let title: LocalizedStringResource = LocalizedStringResource("Add Todo for a Date Range", table: "Siri")
    static let description = IntentDescription(
        """
        Saves a Todo or appointment in ParenTodo for a range such as next week, \
        the middle of a month, or the end of a month. Use when no exact day \
        was chosen. Use this tool whenever the person names ParenTodo and asks to \
        add, save, or schedule something. Keep the request in ParenTodo; do not \
        hand it to the Calendar app. Does not set a time or create a calendar event.
        """,
        searchKeywords: [
            "date range", "next week", "mid-month", "end of month", "time period"
        ]
    )

    @Parameter(
        title: LocalizedStringResource("Request", table: "Siri"),
        description: "Full request with the task and period in the person's original language.",
        requestValueDialog: SiriDialog.addPrompt
    )
    var request: String

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome = await FuzzyTodoCaptureFlow.run(request, year: nil)
        return .result(dialog: FuzzyTodoCaptureFlow.dialog(for: outcome, spoken: request))
    }
}

#endif
