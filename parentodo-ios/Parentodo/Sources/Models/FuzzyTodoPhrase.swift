import Foundation

struct FuzzyTodoCapturePlan: Equatable, Sendable {
    enum Scope: Equatable, Sendable {
        case month(year: Int, month: Int, portion: TodoDateSelection.Portion)
        case week(TodoDateSelection.Kind)
    }

    let title: String
    let scope: Scope
}

enum FuzzyTodoPhraseError: Error, Equatable {
    case missingYear(month: Int, portion: TodoDateSelection.Portion, title: String)
    case missingTitle
    case unrecognized
}

struct FuzzyTodoTimeMatch {
    var year: Int?
    var week: TodoDateSelection.Kind?
    var relativeMonth: (year: Int, month: Int)?
    var explicitMonth: Int?
    var portion: TodoDateSelection.Portion = .all

    var hasSchedule: Bool {
        year != nil || week != nil || relativeMonth != nil || explicitMonth != nil
    }
}

enum FuzzyTodoPhrase {
    static func parse(
        _ phrase: String,
        today: Date,
        calendar: Calendar = .current,
        explicitYear: Int? = nil
    ) throws -> FuzzyTodoCapturePlan {
        var body = phrase
        let time = consumeTime(
            from: &body, today: today, calendar: calendar, explicitYear: explicitYear
        )
        consumeCommandPhrases(from: &body)
        let title = cleanedTitle(body)
        guard !title.isEmpty else {
            throw time.hasSchedule ? FuzzyTodoPhraseError.missingTitle : FuzzyTodoPhraseError.unrecognized
        }
        return try plan(time: time, title: title, today: today, calendar: calendar)
    }
}

extension FuzzyTodoPhrase {
    static func plan(
        time: FuzzyTodoTimeMatch,
        title: String,
        today: Date,
        calendar: Calendar
    ) throws -> FuzzyTodoCapturePlan {
        if let week = time.week {
            return FuzzyTodoCapturePlan(title: title, scope: .week(week))
        }
        guard let month = time.relativeMonth?.month ?? time.explicitMonth else {
            throw FuzzyTodoPhraseError.unrecognized
        }
        guard let year = resolvedYear(
            explicitYear: time.year,
            relative: time.relativeMonth,
            explicitMonth: time.explicitMonth,
            today: today,
            calendar: calendar
        ) else {
            throw FuzzyTodoPhraseError.missingYear(
                month: month, portion: time.portion, title: title
            )
        }
        return FuzzyTodoCapturePlan(
            title: title,
            scope: .month(year: year, month: month, portion: time.portion)
        )
    }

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

    static func consumeTime(
        from body: inout String,
        today: Date,
        calendar: Calendar,
        explicitYear: Int?
    ) -> FuzzyTodoTimeMatch {
        var time = FuzzyTodoTimeMatch(year: explicitYear)
        if time.year == nil {
            time.year = consumeAnyYear(from: &body, today: today, calendar: calendar)
            if time.year == nil {
                time.year = consumeBareYear(from: &body)
            }
        } else {
            _ = consumeAnyYear(from: &body, today: today, calendar: calendar)
            _ = consumeBareYear(from: &body)
        }
        time.portion = consumePortion(from: &body)
        time.week = consumeWeek(from: &body)
        guard time.week == nil else { return time }
        time.relativeMonth = consumeRelativeMonth(
            from: &body, today: today, calendar: calendar
        )
        guard time.relativeMonth == nil else { return time }
        if time.explicitMonth == nil {
            var year = time.year
            time.explicitMonth = consumeMonthNumber(from: &body, year: &year)
            time.year = year
        }
        return time
    }
}

private extension FuzzyTodoPhrase {
    static func consume(_ token: String, from body: inout String) -> Bool {
        var start = body.startIndex
        while let range = body.range(
            of: token, options: [.caseInsensitive], range: start..<body.endIndex
        ) {
            if accepts(token: token, in: body, range: range) {
                body.removeSubrange(range)
                return true
            }
            start = range.upperBound
        }
        return false
    }

    static func consumeAny(_ tokens: [String], from body: inout String) -> Bool {
        for token in tokens where consume(token, from: &body) {
            return true
        }
        return false
    }

    static func consumeYear(from body: inout String) -> Int? {
        for marker in ["년", "年"] {
            guard let range = body.range(of: marker) else { continue }
            let digits = body[body.startIndex..<range.lowerBound].reversed().prefix { $0.isNumber }
            guard digits.count == 4, let year = Int(String(digits.reversed())),
                  (1970...9999).contains(year) else { continue }
            let start = body.index(range.lowerBound, offsetBy: -4)
            body.removeSubrange(start..<range.upperBound)
            return year
        }
        return nil
    }

    static func consumeBareYear(from body: inout String) -> Int? {
        let pattern = #"\b(19|20|21)\d{2}\b"#
        guard let range = body.range(of: pattern, options: .regularExpression),
              let year = Int(body[range]),
              (1970...9999).contains(year) else { return nil }
        body.removeSubrange(range)
        return year
    }

    static func consumeAnyYear(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> Int? {
        if let year = consumeYear(from: &body) { return year }
        return consumeRelativeYear(from: &body, today: today, calendar: calendar)
    }

    static func consumeRelativeYear(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> Int? {
        for entry in FuzzyTodoVocabulary.yearOffsets where consumeAny(entry.tokens, from: &body) {
            return calendar.component(.year, from: today) + entry.offset
        }
        return nil
    }

    static func consumeRelativeMonth(
        from body: inout String,
        today: Date,
        calendar: Calendar
    ) -> (year: Int, month: Int)? {
        for entry in FuzzyTodoVocabulary.monthOffsets
        where consumeAny(entry.tokens, from: &body) {
            return shiftedMonth(delta: entry.offset, today: today, calendar: calendar)
        }
        return nil
    }

    static func consumeWeek(from body: inout String) -> TodoDateSelection.Kind? {
        for entry in FuzzyTodoVocabulary.weeks where consumeAny(entry.tokens, from: &body) {
            return entry.kind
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

    static func consumeMonthNumber(from body: inout String, year: inout Int?) -> Int? {
        if let named = consumeNamedMonth(from: &body, year: &year) { return named }
        return consumeDigitMonth(from: &body)
    }

    static func consumeNamedMonth(from body: inout String, year: inout Int?) -> Int? {
        for entry in FuzzyTodoVocabulary.koreanMonthNumbers
        where consume(entry.token, from: &body) {
            return entry.month
        }
        for entry in FuzzyTodoVocabulary.monthNames where consume(entry.token, from: &body) {
            if year == nil { year = consumeBareYear(from: &body) }
            return entry.month
        }
        return nil
    }

    static func consumeDigitMonth(from body: inout String) -> Int? {
        for marker in ["월", "月"] {
            guard let range = body.range(of: marker) else { continue }
            let digits = body[body.startIndex..<range.lowerBound].reversed().prefix { $0.isNumber }
            guard (1...2).contains(digits.count),
                  let month = Int(String(digits.reversed())),
                  (1...12).contains(month) else { continue }
            let start = body.index(range.lowerBound, offsetBy: -digits.count)
            body.removeSubrange(start..<range.upperBound)
            return month
        }
        return nil
    }

    static func consumePortion(from body: inout String) -> TodoDateSelection.Portion {
        for entry in FuzzyTodoVocabulary.portions where consumeAny(entry.tokens, from: &body) {
            return entry.portion
        }
        if let portion = consumeBarePortion(from: &body) { return portion }
        return consumeEnglishPortion(from: &body) ?? .all
    }

    static func consumeEnglishPortion(
        from body: inout String
    ) -> TodoDateSelection.Portion? {
        for entry in FuzzyTodoVocabulary.englishPortions {
            for token in entry.tokens where consumeEnglishToken(token, from: &body) {
                return entry.portion
            }
        }
        return nil
    }

    static func consumeEnglishToken(_ token: String, from body: inout String) -> Bool {
        var start = body.startIndex
        while let range = body.range(
            of: token, options: [.caseInsensitive], range: start..<body.endIndex
        ) {
            if accepts(token: token, in: body, range: range),
               followedByMonthWord(body, after: range.upperBound) {
                body.removeSubrange(range)
                return true
            }
            start = range.upperBound
        }
        return false
    }

    static func followedByMonthWord(_ body: String, after index: String.Index) -> Bool {
        let tail = body[index...].trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if tail.isEmpty { return false }
        if FuzzyTodoVocabulary.englishMonthPhrases.contains(where: { tail.hasPrefix($0) }) {
            return true
        }
        return FuzzyTodoVocabulary.monthNames.contains { tail.hasPrefix($0.token) }
    }

    static func consumeCommandPhrases(from body: inout String) {
        consumeTrailingCommandPhrase(from: &body)
        _ = consumeAny(FuzzyTodoVocabulary.commandPhrases, from: &body)
    }

    static func consumeTrailingCommandPhrase(from body: inout String) {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        for token in FuzzyTodoVocabulary.commandPhrases where trimmed.hasSuffix(token) {
            body = String(trimmed.dropLast(token.count))
            return
        }
    }
}
