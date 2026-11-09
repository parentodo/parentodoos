import Foundation

struct TodoCaptureSpec: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case relativeMonth(offset: Int, portion: TodoDateSelection.Portion)
        case namedMonth(year: Int?, month: Int, portion: TodoDateSelection.Portion)
        case week(kind: TodoDateSelection.Kind)
    }

    var title: String
    var scope: Scope?
    var question: String = ""
    var intent: String = "createTodo"
}

extension TodoCaptureSpec {
    struct Fields: Equatable, Sendable {
        var kind: String
        var monthOffset: Int
        var month: Int
        var year: Int
        var portion: String
    }

    static func scope(from fields: Fields, weekOffset: Int) -> Scope? {
        switch fields.kind.lowercased() {
        case "relativemonth":
            guard (-1...1).contains(fields.monthOffset),
                  let portion = portionValue(fields.portion) else { return nil }
            return .relativeMonth(offset: fields.monthOffset, portion: portion)
        case "namedmonth":
            guard (1...12).contains(fields.month),
                  let portion = portionValue(fields.portion) else { return nil }
            if fields.year > 0, !(1970...9999).contains(fields.year) { return nil }
            return .namedMonth(
                year: fields.year > 0 ? fields.year : nil,
                month: fields.month,
                portion: portion
            )
        case "week":
            guard (0...1).contains(weekOffset) else { return nil }
            return .week(kind: weekOffset == 1 ? .nextWeek : .thisWeek)
        default:
            return nil
        }
    }

    private static func portionValue(_ value: String) -> TodoDateSelection.Portion? {
        switch value.lowercased() {
        case "", "all": return .all
        case "early": return .early
        case "mid", "middle": return .mid
        case "late": return .late
        default: return nil
        }
    }
}

enum TodoCaptureSpecMapping {
    static func plan(
        from spec: TodoCaptureSpec,
        today: Date,
        calendar: Calendar,
        explicitYear: Int? = nil
    ) -> FuzzyTodoCapturePlan? {
        let title = spec.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, let scope = spec.scope else { return nil }

        switch scope {
        case let .relativeMonth(offset, portion):
            guard let shifted = shiftedMonth(offset: offset, today: today, calendar: calendar) else {
                return nil
            }
            return FuzzyTodoCapturePlan(
                title: title,
                scope: .month(year: shifted.year, month: shifted.month, portion: portion)
            )
        case let .namedMonth(year, month, portion):
            guard let resolvedYear = explicitYear ?? year ?? currentYearWhenNotPast(
                month: month, today: today, calendar: calendar
            ) else { return nil }
            return FuzzyTodoCapturePlan(
                title: title,
                scope: .month(year: resolvedYear, month: month, portion: portion)
            )
        case let .week(kind):
            return FuzzyTodoCapturePlan(title: title, scope: .week(kind: kind))
        }
    }

    private static func shiftedMonth(
        offset: Int,
        today: Date,
        calendar: Calendar
    ) -> (year: Int, month: Int)? {
        var components = calendar.dateComponents([.year, .month], from: today)
        components.day = 1
        guard let base = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .month, value: offset, to: base) else {
            return nil
        }
        let parts = calendar.dateComponents([.year, .month], from: shifted)
        guard let year = parts.year, let month = parts.month else { return nil }
        return (year, month)
    }

    private static func currentYearWhenNotPast(month: Int, today: Date, calendar: Calendar) -> Int? {
        let year = calendar.component(.year, from: today)
        return month >= calendar.component(.month, from: today) ? year : nil
    }
}
