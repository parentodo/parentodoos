import Foundation

extension FuzzyTodoPhrase {
    static func accepts(
        token: String,
        in body: String,
        range: Range<String.Index>
    ) -> Bool {
        let before = range.lowerBound > body.startIndex
            ? body[body.index(before: range.lowerBound)] : nil
        let after = range.upperBound < body.endIndex ? body[range.upperBound] : nil

        if token.unicodeScalars.allSatisfy({ $0.isASCII }) {
            return isLatinBoundary(before) && isLatinBoundary(after)
        }
        if token.unicodeScalars.contains(where: isHangul) {
            return isHangulBoundary(before) && isHangulBoundary(after)
        }
        return isCJKBoundary(token: token, after: after)
    }

    static func isLatinBoundary(_ character: Character?) -> Bool {
        guard let character else { return true }
        return !(character.isLetter || character.isNumber || character == "-")
    }

    static func isHangulBoundary(_ character: Character?) -> Bool {
        guard let character else { return true }
        if character.isWhitespace { return true }
        if character.isASCII, !character.isLetter, !character.isNumber { return true }
        return FuzzyTodoVocabulary.koreanParticleFollowers.contains(character)
    }

    static func isCJKBoundary(token: String, after: Character?) -> Bool {
        if let last = token.last, last == "の" || last == "に" { return true }
        guard let after else { return true }
        if after.isWhitespace { return true }
        guard let scalar = after.unicodeScalars.first else { return true }
        let isIdeograph = (0x4E00...0x9FFF).contains(scalar.value)
        let isKana = (0x3040...0x30FF).contains(scalar.value)
        return !(isIdeograph || isKana)
    }

    static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7AF).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value)
    }

    static func cleanedTitle(_ body: String) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let text = stripTrailingNoise(stripTrailingParticle(stripLeadingParticle(trimmed)))
        return text.trimmingCharacters(in: CharacterSet(charactersIn: " .,!?~。、"))
    }

    static func stripTrailingNoise(_ text: String) -> String {
        var result = text
        for word in FuzzyTodoVocabulary.trailingNoiseWords where result.hasSuffix(word) {
            let rest = result.dropLast(word.count)
            guard rest.isEmpty || rest.last?.isWhitespace == true else { continue }
            result = String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return result
    }

    static func stripLeadingParticle(_ text: String) -> String {
        for particle in FuzzyTodoVocabulary.leadingParticles
        where text.hasPrefix(particle) {
            let rest = text.dropFirst(particle.count)
            guard rest.isEmpty || rest.first?.isWhitespace == true else { continue }
            return String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }

    static func stripTrailingParticle(_ text: String) -> String {
        for word in FuzzyTodoVocabulary.englishTrailingWords where text.hasSuffix(word) {
            let rest = text.dropLast(word.count)
            guard rest.last?.isWhitespace == true else { continue }
            return String(rest).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        for particle in FuzzyTodoVocabulary.trailingParticles
        where text.hasSuffix(particle) {
            return String(text.dropLast(particle.count))
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text
    }
}
