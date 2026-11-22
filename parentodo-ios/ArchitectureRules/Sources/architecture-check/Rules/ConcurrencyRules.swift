import SwiftSyntax

// Escape hatches that tell the compiler to stop checking isolation. Each one needs a
// baseline entry whose reason names what protects the state.
enum ConcurrencyRules {
    static func checkAttribute(_ node: AttributeSyntax, context: TraversalContext) {
        let name = node.attributeName.trimmedDescription
        guard name == "unchecked" || name == "preconcurrency" else { return }
        let subject = name == "unchecked" ? "'@unchecked Sendable'" : "'@preconcurrency'"
        record(subject, at: node, context: context)
    }

    static func checkModifier(_ node: DeclModifierSyntax, context: TraversalContext) {
        guard node.name.text == "nonisolated", node.detail?.detail.text == "unsafe" else { return }
        record("'nonisolated(unsafe)'", at: node, context: context)
    }

    static func checkMemberAccess(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let member = node.declName.baseName.text
        let base = node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        if base == "Task", member == "detached" {
            record("'Task.detached'", at: node, context: context)
        } else if member == "assumeIsolated" {
            record("'assumeIsolated'", at: node, context: context)
        }
    }

    private static func record(_ subject: String, at node: some SyntaxProtocol, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidConcurrencyEscapeHatch(text) = rule else { continue }
            context.record(text, subject: subject, at: node)
        }
    }
}
