import Foundation

struct FuzzyTodoCapturePlan: Equatable, Sendable {
    let title: String
    let year: Int
    let month: Int
    let portion: TodoDateSelection.Portion

    var monthPortion: MonthPortionSelection {
        switch portion {
        case .early: return .early
        case .mid: return .mid
        case .late: return .late
        case .all, .date: return .whole
        }
    }
}

enum FuzzyTodoPhraseError: Error, Equatable {
    case missingYear(month: Int, portion: TodoDateSelection.Portion, title: String)
    case unrecognized
}

enum FuzzyTodoPhrase {
    private static let nextMonthTokens = ["다음 달", "다음달", "내달", "다음 월"]
    private static let thisMonthTokens = ["이번 달", "이번달", "이번 월", "금월"]
    private static let previousMonthTokens = ["지난 달", "지난달", "저번 달", "전월"]
    private static let nextYearTokens = ["내년"]
    private static let thisYearTokens = ["올해", "금년"]
    private static let previousYearTokens = ["작년"]
    private static let lateTokens = ["하순", "월말", "말경"]
    private static let earlyTokens = ["초순", "상순"]
    private static let midTokens = ["중순"]
    private static let commandTokens = [
        "일정 잡아줘", "일정 등록해줘", "일정 추가해줘", "일정 만들어줘",
        "등록해줘", "추가해줘", "잡아줘", "만들어줘", "할 일 추가", "투두 추가"
    ]
    private static let leadingParticles = [
        "경에는", "경에", "경", "쯤에는", "쯤에", "쯤", "무렵에는", "무렵에", "무렵",
        "에는", "에", "까지", "부터", "으로", "로"
    ]
    private static let trailingParticles = ["에는", "에"]

    static func parse(
        _ phrase: String,
        today: Date,
        calendar: Calendar = .current,
        explicitYear: Int? = nil
    ) throws -> FuzzyTodoCapturePlan {
        var body = phrase
        var year = explicitYear
        if year == nil {
            year = consumeAnyYear(from: &body, today: today, calendar: calendar)
        }

        let relative = consumeRelativeMonth(from: &body, today: today, calendar: calendar)
        let explicitMonth = relative == nil ? consumeMonthNumber(from: &body) : nil
        let portion = consumePortion(from: &body)
        consumeCommandPhrases(from: &body)

        let title = cleanedTitle(body)
        guard !title.isEmpty else { throw FuzzyTodoPhraseError.unrecognized }
        guard let month = relative?.month ?? explicitMonth else {
            throw FuzzyTodoPhraseError.unrecognized
        }

        guard let resolvedYear = resolvedYear(
            explicitYear: year,
            relative: relative,
            explicitMonth: explicitMonth,
            today: today,
            calendar: calendar
        ) else {
            throw FuzzyTodoPhraseError.missingYear(month: month, portion: portion, title: title)
        }
        return FuzzyTodoCapturePlan(
            title: title, year: resolvedYear, month: month, portion: portion
        )
    }

    static func request(
        for plan: FuzzyTodoCapturePlan,
        today: Date,
        calendar: Calendar = .current
    ) -> CustomTodoCreationRequest {
        let window = DateSelection.resolve(
            chip: .month(year: plan.year, month: plan.month),
            portion: plan.monthPortion,
            calendar: calendar
        )
        return CustomTodoCreationRequest(
            title: plan.title,
            memberIds: [],
            subjectKind: .family,
            guideId: nil,
            windowStart: window.windowStart,
            windowEnd: window.windowEnd,
            precision: window.precision,
            dueAt: nil,
            selection: TodoDateSelection(
                kind: .month,
                year: plan.year,
                month: plan.month,
                portion: plan.portion
            ),
            today: today.isoDateString,
            firstWeekday: calendar.firstWeekday
        )
    }
}

extension FuzzyTodoPhrase {
    static func resolvedYear(
        explicitYear: Int?,
        relative: (year: Int, month: Int)?,
        explicitMonth: Int?,
        today: Date,
        calendar: Calendar
    ) -> Int? {
        if let explicitYear { return explicitYear }
        if let relative { return relative.year }
        guard let explicitMonth,
              explicitMonth >= calendar.component(.month, from: today) else { return nil }
        return calendar.component(.year, from: today)
    }
}

private extension FuzzyTodoPhrase {
    static func consume(_ token: String, from body: inout String) -> Bool {
        guard let range = body.range(of: token) else { return false }
        body.removeSubrange(range)
        return true
    }

    static func consumeAny(_ tokens: [String], from body: inout String) -> Bool {
        for token in tokens where consume(token, from: &body) {
            return true
        }
        return false
    }

    static func consumeAnyYear(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> Int? {
        if let year = consumeYear(from: &body) { return year }
        if let shifted = consumeRelativeYear(from: &body, today: today, calendar: calendar) {
            return shifted
        }
        return nil
    }

    static func consumeRelativeYear(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> Int? {
        for (tokens, delta) in [
            (nextYearTokens, 1),
            (thisYearTokens, 0),
            (previousYearTokens, -1)
        ] where consumeAny(tokens, from: &body) {
            let currentYear = calendar.component(.year, from: today)
            return currentYear + delta
        }
        return nil
    }

    static func consumeYear(from body: inout String) -> Int? {
        guard let marker = body.range(of: "년") else { return nil }
        let digits = body[body.startIndex..<marker.lowerBound].reversed().prefix { $0.isNumber }
        guard digits.count == 4, let year = Int(String(digits.reversed())) else { return nil }
        let start = body.index(marker.lowerBound, offsetBy: -4)
        body.removeSubrange(start..<marker.upperBound)
        return (1970...9999).contains(year) ? year : nil
    }

    static func consumeMonthNumber(from body: inout String) -> Int? {
        guard let marker = body.range(of: "월") else { return nil }
        let digits = body[body.startIndex..<marker.lowerBound].reversed().prefix { $0.isNumber }
        guard (1...2).contains(digits.count),
              let month = Int(String(digits.reversed())),
              (1...12).contains(month) else { return nil }
        let start = body.index(marker.lowerBound, offsetBy: -digits.count)
        body.removeSubrange(start..<marker.upperBound)
        return month
    }

    static func consumeRelativeMonth(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> (year: Int, month: Int)? {
        for (tokens, delta) in [
            (nextMonthTokens, 1),
            (thisMonthTokens, 0),
            (previousMonthTokens, -1)
        ] where consumeAny(tokens, from: &body) {
            return shiftedMonth(delta: delta, today: today, calendar: calendar)
        }
        return nil
    }

    static func shiftedMonth(
        delta: Int,
        today: Date,
        calendar: Calendar
    ) -> (year: Int, month: Int)? {
        var components = calendar.dateComponents([.year, .month], from: today)
        components.day = 1
        guard let anchor = calendar.date(from: components),
              let shifted = calendar.date(byAdding: .month, value: delta, to: anchor) else {
            return nil
        }
        let shiftedComponents = calendar.dateComponents([.year, .month], from: shifted)
        guard let year = shiftedComponents.year, let month = shiftedComponents.month else {
            return nil
        }
        return (year, month)
    }

    static func consumePortion(from body: inout String) -> TodoDateSelection.Portion {
        if consumeAny(lateTokens, from: &body) { return .late }
        if consumeAny(earlyTokens, from: &body) { return .early }
        if consumeAny(midTokens, from: &body) { return .mid }
        return .all
    }

    static func consumeCommandPhrases(from body: inout String) {
        _ = consumeAny(commandTokens, from: &body)
    }

    static func cleanedTitle(_ body: String) -> String {
        var text = body.trimmingCharacters(in: .whitespacesAndNewlines)
        for particle in leadingParticles where text.hasPrefix(particle) {
            text = String(text.dropFirst(particle.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        for particle in trailingParticles where text.hasSuffix(particle) {
            text = String(text.dropLast(particle.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            break
        }
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?~"))
    }
}
