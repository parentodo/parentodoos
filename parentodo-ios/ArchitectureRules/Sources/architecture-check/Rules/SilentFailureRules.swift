import SwiftSyntax

// Errors that vanish: `try?` around a codec or a write, `try? await` in a View, and
// raw error text shown to a parent.
enum SilentFailureRules {
    static func checkTry(_ node: TryExprSyntax, context: TraversalContext) {
        guard node.questionOrExclamationMark?.text == "?" else { return }
        let called = CalledNames(node.expression)

        for rule in context.rules {
            switch rule {
            case let .forbidSilentTry(calleeNames, text):
                guard let hit = called.names.first(where: calleeNames.contains) else { continue }
                context.record(text, subject: "'try?' around '\(hit)(...)'", at: node)
            case let .forbidTryOptionalAwait(exemptCalleeNames, text):
                guard node.expression.is(AwaitExprSyntax.self),
                      !called.names.contains(where: exemptCalleeNames.contains) else { continue }
                context.record(text, subject: "'try? await'", at: node)
            default:
                continue
            }
        }
    }

    static func checkMemberReference(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let base = node.base?.as(DeclReferenceExprSyntax.self)?.baseName.text
        checkMember(node.declName.baseName.text, base: base, at: node, context: context)
    }

    /// `\.windowEnd` is a key-path component, not a member access. It has no base, so only rules without a base name see it.
    static func checkKeyPathComponent(_ node: KeyPathPropertyComponentSyntax, context: TraversalContext) {
        checkMember(node.declName.baseName.text, base: nil, at: node, context: context)
    }

    private static func checkMember(
        _ member: String, base: String?, at node: some SyntaxProtocol, context: TraversalContext
    ) {
        for rule in context.rules {
            guard case let .forbidMemberReference(baseName, memberName, allowedPathPrefixes, text) = rule,
                  member == memberName,
                  baseName == nil || baseName == base,
                  !allowedPathPrefixes.contains(where: context.relativePath.hasPrefix) else { continue }
            let subject = baseName.map { "'\($0).\(member)'" } ?? "'.\(member)'"
            context.record(text, subject: subject, at: node)
        }
    }
}

/// Names of the calls inside one expression, not counting calls inside a closure.
private final class CalledNames: SyntaxVisitor {
    private(set) var names: [String] = []

    init(_ expression: ExprSyntax) {
        super.init(viewMode: .sourceAccurate)
        walk(expression)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        if let name = CallShapeRules.calleeName(of: node) { names.append(name) }
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        .skipChildren
    }
}
