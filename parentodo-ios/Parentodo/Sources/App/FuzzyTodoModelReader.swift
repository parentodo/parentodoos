import Foundation

#if canImport(FoundationModels)
import FoundationModels

@available(iOS 26.0, *)
@Generable
struct FuzzyTodoModelReading {
    @Guide(description: "The task title in the person's own words, with date words and command words removed.")
    var title: String

    @Guide(description: "The schedule shape: relativeMonth, namedMonth, week, or none.")
    var kind: String

    @Guide(description: "For relativeMonth: -1 for last month, 0 for this month, 1 for next month. Otherwise 0.")
    var monthOffset: Int

    @Guide(description: "For namedMonth: the month number 1 to 12. Otherwise 0.")
    var month: Int

    @Guide(description: "For namedMonth: a four digit year the person named. Otherwise 0.")
    var year: Int

    @Guide(description: "For a month: all, early, mid, or late.")
    var portion: String

    @Guide(description: "For week: 0 for this week, 1 for next week. Otherwise 0.")
    var weekOffset: Int

    @Guide(description: "The one question to ask when a value is missing, in the person's language. Empty otherwise.")
    var question: String

    @Guide(description: "createTodo to add a Todo or appointment. unsupported when ParenTodo cannot do it.")
    var intent: String
}

@available(iOS 26.0, *)
enum FuzzyTodoModelReader {
    static var isAvailable: Bool {
        if case .available = SystemLanguageModel.default.availability { return true }
        return false
    }

    static func read(_ request: String, today: Date) async -> TodoCaptureSpec? {
        guard isAvailable else { return nil }
        let session = LanguageModelSession(
            instructions: """
            You read a short request to add a Todo in the ParenTodo app and report its title and \
            schedule shape. The person may speak Korean, Japanese, or English. Do not compute dates.
            Report only the words the person used, as one of the supported shapes.
            """
        )
        let prompt = """
        Request: \(request)
        Today is \(today.isoDateString).
        Use kind none when the request names no month, no week, and no part of a month.
        """
        do {
            let response = try await session.respond(
                to: prompt,
                generating: FuzzyTodoModelReading.self
            )
            let reading = response.content
            return TodoCaptureSpec(
                title: reading.title,
                scope: TodoCaptureSpec.scope(from: .init(
                    kind: reading.kind,
                    monthOffset: reading.monthOffset,
                    month: reading.month,
                    year: reading.year,
                    portion: reading.portion
                ), weekOffset: reading.weekOffset),
                question: reading.question,
                intent: reading.intent
            )
        } catch {
            return nil
        }
    }
}
#endif

enum FuzzyTodoCaptureAvailability {
    static var isSupported: Bool { reason == "available" }

    static var reason: String {
        if #available(iOS 26.0, *) {
            switch SystemLanguageModel.default.availability {
            case .available:
                return "available"
            case .unavailable(let cause):
                return String(describing: cause)
            }
        }
        return "os"
    }
}
