import SwiftSyntax

enum AccessibilityRules {
    static func checkInteractiveIdentifier(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self) else { return }
        for rule in context.rules {
            guard case let .requireAccessibilityIdentifier(interactiveTypes, excludedPathFragments, ruleID, message, fix) = rule else {
                continue
            }
            guard interactiveTypes.contains(callee.baseName.text) else { continue }
            guard !excludedPathFragments.contains(where: { context.filePath.contains($0) }) else { continue }
            guard !isInsideAlertActions(node) else { continue }
            guard !enclosingStatementText(node).contains(".accessibilityIdentifier(") else { continue }

            context.record(
                ruleID: ruleID,
                message: "\(callee.baseName.text): \(message)",
                fix: fix,
                at: context.location(of: node)
            )
        }
    }

    // Alert and confirmationDialog actions are reached by label in a UI test.
    private static func isInsideAlertActions(_ node: FunctionCallExprSyntax) -> Bool {
        var current: Syntax? = node.parent
        while let candidate = current {
            if let call = candidate.as(FunctionCallExprSyntax.self),
               let member = call.calledExpression.as(MemberAccessExprSyntax.self),
               ["alert", "confirmationDialog"].contains(member.declName.baseName.text) {
                return true
            }
            current = candidate.parent
        }
        return false
    }

    // Statement, not modifier chain: SwiftUI applies modifiers along one statement, so an
    // identifier written before the interactive call still addresses the same element.
    private static func enclosingStatementText(_ node: FunctionCallExprSyntax) -> String {
        var current: Syntax? = Syntax(node)
        while let candidate = current {
            if let item = candidate.as(CodeBlockItemSyntax.self) {
                return item.trimmedDescription
            }
            current = candidate.parent
        }
        return node.trimmedDescription
    }
}
