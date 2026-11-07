import SwiftSyntax

// Rules about asking the user to confirm something: neither the request
// function nor the closure that requests it may change what the screen shows.
enum ConfirmationRules {
    /// `.forbidIntentFunctionVisibleStateMutation` — push the innermost
    /// function's intent rule (or nil) for the assignments inside its body.
    static func beginFunction(_ node: FunctionDeclSyntax, context: TraversalContext) {
        context.intentFunctions.append(matchingIntentRule(for: node.name.text, context: context))
    }

    static func endFunction(context: TraversalContext) {
        if !context.intentFunctions.isEmpty {
            context.intentFunctions.removeLast()
        }
    }

    static func recordCall(_ calleeName: String, context: TraversalContext) {
        guard !context.closures.isEmpty else { return }
        context.closures[context.closures.count - 1].calls.append(calleeName)
    }

    static func beginClosure(context: TraversalContext) {
        context.closures.append(.init())
    }

    /// `.forbidConfirmationClosureSideEffects` — a closure that asks for a
    /// confirmation must not also collapse, clear, reset, or dismiss anything.
    static func endClosure(_ node: ClosureExprSyntax, context: TraversalContext) {
        guard !context.closures.isEmpty else { return }
        let frame = context.closures.removeLast()

        let asksForConfirmation = frame.calls.contains {
            $0.hasSuffix("Confirmation") && !$0.lowercased().hasPrefix("cancel")
        }

        if asksForConfirmation {
            for rule in context.rules {
                guard case let .forbidConfirmationClosureSideEffects(suffix, forbidden, ruleID, message, fix) = rule else { continue }

                let matchedCall = frame.calls.first { call in
                    !call.hasSuffix(suffix)
                        && forbidden.contains { call.lowercased().contains($0.lowercased()) }
                }
                let matchedAssign = frame.assigns.first { target in
                    let root = target.split(separator: ".").first.map(String.init) ?? target
                    return ["expanded", "todos", "selected", "pending", "presented"].contains { root.hasPrefix($0) }
                }
                guard let offender = matchedCall ?? matchedAssign else { continue }

                context.record(
                    ruleID: ruleID,
                    message: "this closure asks for a confirmation and also changes visible state ('\(offender)'), so the screen changes before the user answers. \(message)",
                    fix: fix,
                    at: context.location(of: node)
                )
            }
        }

        if !context.closures.isEmpty {
            context.closures[context.closures.count - 1].calls.append(contentsOf: frame.calls)
            context.closures[context.closures.count - 1].assigns.append(contentsOf: frame.assigns)
        }
    }

    /// `.forbidIntentFunctionVisibleStateMutation` — records the assignment in
    /// the enclosing closure and flags it when the innermost function is a
    /// confirmation request.
    static func checkIntentAssignment(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)
        guard elements.count >= 3, elements[1].is(AssignmentExprSyntax.self) else { return }

        let target = elements[0].trimmedDescription
        if !context.closures.isEmpty {
            context.closures[context.closures.count - 1].assigns.append(target)
        }

        guard let intent = context.intentFunctions.last ?? nil else { return }
        let root = target.split(separator: ".").first.map(String.init) ?? target
        guard intent.forbiddenTargetPrefixes.contains(where: { root.hasPrefix($0) }) else { return }

        context.record(
            ruleID: intent.ruleID,
            message: "this function asks the user to confirm something but assigns '\(root)', so the screen changes before the user acted. \(intent.message)",
            fix: intent.fix,
            at: context.location(of: node)
        )
    }

    private static func matchingIntentRule(
        for funcName: String,
        context: TraversalContext
    ) -> TraversalContext.IntentFunction? {
        for rule in context.rules {
            guard case let .forbidIntentFunctionVisibleStateMutation(prefixes, forbidden, ruleID, message, fix) = rule else { continue }
            if prefixes.contains(where: { funcName.hasPrefix($0) }) {
                return .init(forbiddenTargetPrefixes: forbidden, ruleID: ruleID, message: message, fix: fix)
            }
        }
        return nil
    }
}
