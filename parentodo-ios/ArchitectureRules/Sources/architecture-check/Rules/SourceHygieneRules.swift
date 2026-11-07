import SwiftSyntax

// Source-wide hygiene, independent of layer: no SwiftLint suppression comments.
// Comments live in token trivia rather than expression/declaration nodes, so this
// reads source-accurate trivia and cannot match a string literal that merely
// contains a directive-shaped string.
enum SourceHygieneRules {
    static func checkSwiftLintSuppression(in node: SourceFileSyntax, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidSwiftLintSuppression(ruleID, message, fix) = rule else { continue }

            for token in node.tokens(viewMode: .sourceAccurate) {
                check(
                    trivia: token.leadingTrivia,
                    startingAt: token.position,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    context: context
                )
                check(
                    trivia: token.trailingTrivia,
                    startingAt: token.endPositionBeforeTrailingTrivia,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    context: context
                )
            }
        }
    }

    private static func check(
        trivia: Trivia,
        startingAt position: AbsolutePosition,
        ruleID: String,
        message: String,
        fix: String,
        context: TraversalContext
    ) {
        var offset = position.utf8Offset
        for piece in trivia {
            if let comment = commentText(from: piece),
               comment.contains("swiftlint:disable") || comment.contains("swiftlint:enable") {
                let location = context.converter.location(for: AbsolutePosition(utf8Offset: offset))
                context.record(
                    ruleID: ruleID,
                    message: "\(message) Found '\(comment.trimmingCharacters(in: .whitespacesAndNewlines))'.",
                    fix: fix,
                    at: location
                )
            }
            offset += piece.sourceLength.utf8Length
        }
    }

    private static func commentText(from piece: TriviaPiece) -> String? {
        switch piece {
        case let .lineComment(text),
             let .blockComment(text),
             let .docLineComment(text),
             let .docBlockComment(text):
            return text
        default:
            return nil
        }
    }
}
