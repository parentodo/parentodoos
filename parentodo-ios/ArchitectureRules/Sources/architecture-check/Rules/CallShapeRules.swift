import SwiftSyntax

// Rules about the shape of a call: who it calls, what it passes as its first
// argument, and which view subtree carries a tap gesture.
enum CallShapeRules {
    /// Base name of the callee (`TodoRepository()` and `repo.fetch()` both yield
    /// an identifier); nil for callees that are neither a reference nor a member
    /// access.
    static func calleeName(of node: FunctionCallExprSyntax) -> String? {
        if let declRef = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            return declRef.baseName.text
        }
        if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text
        }
        return nil
    }

    /// `.forbidInlineClosureArgument` — the first argument must be a direct
    /// `Self` factory call so the block is not created inline in an
    /// actor-isolated Repository method.
    static func checkInlineClosureArgument(
        _ node: FunctionCallExprSyntax,
        calleeName: String,
        context: TraversalContext
    ) {
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidInlineClosureArgument(functionName, ruleID, message, fix) = rule else { continue }
            guard calleeName == functionName else { continue }
            guard let firstArgument = node.arguments.first?.expression,
                  isSelfFactoryCall(firstArgument) else {
                context.record(
                    ruleID: ruleID,
                    message: "'\(calleeName)' receives an inline closure or a non-factory expression; only a direct Self factory call is allowed as its first argument. \(message)",
                    fix: fix,
                    at: location
                )
                continue
            }
        }
    }

    /// `.forbidTapGestureOverControls` — the container's tap fires on the same
    /// touch as the control inside it.
    static func checkTapGestureOverControls(
        _ node: FunctionCallExprSyntax,
        calleeName: String,
        context: TraversalContext
    ) {
        guard calleeName == "onTapGesture" else { return }

        let subtree = outermostChainText(from: node)
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidTapGestureOverControls(forbiddenCallees, ruleID, message, fix) = rule else { continue }
            guard let matched = forbiddenCallees.first(where: { subtree.contains($0) }) else { continue }

            context.record(
                ruleID: ruleID,
                message: "'.onTapGesture' covers a subtree that renders '\(matched.dropLast())'; the container tap fires on the same touch as that control. \(message)",
                fix: fix,
                at: location
            )
        }
    }

    private static func outermostChainText(from node: FunctionCallExprSyntax) -> String {
        var current: Syntax = Syntax(node)
        while let parent = current.parent,
              parent.is(ExprSyntax.self) || parent.is(FunctionCallExprSyntax.self) {
            current = parent
        }
        return current.trimmedDescription
    }

    private static func isSelfFactoryCall(_ expression: ExprSyntax) -> Bool {
        guard let factoryCall = expression.as(FunctionCallExprSyntax.self),
              let memberAccess = factoryCall.calledExpression.as(MemberAccessExprSyntax.self),
              let base = memberAccess.base?.as(DeclReferenceExprSyntax.self) else {
            return false
        }
        return base.baseName.text == "Self"
    }
}
