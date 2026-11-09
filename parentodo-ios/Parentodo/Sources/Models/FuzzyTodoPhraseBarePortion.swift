import Foundation

extension FuzzyTodoPhrase {
    static func consumeBarePortion(from body: inout String) -> TodoDateSelection.Portion? {
        for entry in FuzzyTodoVocabulary.barePortions {
            var start = body.startIndex
            while let range = body.range(of: entry.token, range: start..<body.endIndex) {
                let after = range.upperBound < body.endIndex ? body[range.upperBound] : nil
                if isAfterMonthWord(body, before: range.lowerBound), isBarePortionTail(after) {
                    body.removeSubrange(range)
                    return entry.portion
                }
                start = range.upperBound
            }
        }
        return nil
    }

    static func isBarePortionTail(_ character: Character?) -> Bool {
        guard let character else { return true }
        if character.isWhitespace { return true }
        if character.isASCII, !character.isLetter, !character.isNumber { return true }
        return ["에", "는", "은", "부", "로", "으", "까", "쯤"].contains(character)
    }

    static func isAfterMonthWord(_ body: String, before index: String.Index) -> Bool {
        var cursor = index
        while cursor > body.startIndex {
            cursor = body.index(before: cursor)
            let character = body[cursor]
            if character == " " { continue }
            return character == "달" || character == "월" || character == "月"
        }
        return false
    }
}
