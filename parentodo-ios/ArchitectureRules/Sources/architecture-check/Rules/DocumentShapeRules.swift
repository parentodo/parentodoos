import SwiftSyntax

// Rules about the keys of a dictionary literal that is written as a Firestore document.
enum DocumentShapeRules {
    /// `.requireDictionaryKey`: a literal with every key of `whenKeys` must carry `requiredKey` too.
    static func checkDictionary(_ node: DictionaryExprSyntax, context: TraversalContext) {
        guard case let .elements(elements) = node.content else { return }
        let keys = Set(elements.compactMap { element in
            element.key.as(StringLiteralExprSyntax.self)?.segments.trimmedDescription
        })
        for rule in context.rules {
            guard case let .requireDictionaryKey(whenKeys, requiredKey, text) = rule else { continue }
            guard whenKeys.allSatisfy(keys.contains), !keys.contains(requiredKey) else { continue }
            context.record(
                ruleID: text.ruleID,
                message: "this dictionary has the keys \(whenKeys.sorted().joined(separator: ", ")) but not '\(requiredKey)'. \(text.message)",
                fix: text.fix,
                at: context.location(of: node)
            )
        }
    }
}
