import SwiftSyntax

// Logic drifting into the wrong layer: a ViewModel that builds another ViewModel, a
// View that writes the store, and accessibility ids a UI test cannot match.
enum ViewDriftRules {
    static func checkCall(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        for rule in context.rules {
            switch rule {
            case let .forbidInstantiationOfSuffix(suffix, text):
                guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
                      callee.hasSuffix(suffix) else { continue }
                context.record(text, subject: "'\(callee)(...)'", at: node)
            case let .requireKebabCaseAccessibilityIdentifier(text):
                guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "accessibilityIdentifier",
                      let literal = node.arguments.first?.expression.as(StringLiteralExprSyntax.self),
                      !isKebabCase(literal) else { continue }
                context.record(text, subject: "accessibilityIdentifier \(literal.trimmedDescription)", at: literal)
            default:
                continue
            }
        }
    }

    static func checkAssignment(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)
        guard let index = elements.firstIndex(where: { $0.is(AssignmentExprSyntax.self) }), index > 0,
              let target = elements[index - 1].as(MemberAccessExprSyntax.self),
              let receiver = receiverName(of: target) else { return }

        for rule in context.rules {
            guard case let .forbidAssignmentThrough(receiverNames, text) = rule,
                  receiverNames.contains(receiver) else { continue }
            context.record(text, subject: "'\(target.trimmedDescription) = ...'", at: target)
        }
    }

    /// `store.a.b` and `self.store.a` both have receiver `store`.
    private static func receiverName(of target: MemberAccessExprSyntax) -> String? {
        var names: [String] = []
        var current: ExprSyntax? = ExprSyntax(target)
        while let expr = current {
            if let member = expr.as(MemberAccessExprSyntax.self) {
                names.append(member.declName.baseName.text)
                current = member.base
            } else if let reference = expr.as(DeclReferenceExprSyntax.self) {
                names.append(reference.baseName.text)
                current = nil
            } else {
                return nil
            }
        }
        names.reverse()
        if names.first == "self" { names.removeFirst() }
        return names.count >= 2 ? names.first : nil
    }

    private static func isKebabCase(_ literal: StringLiteralExprSyntax) -> Bool {
        literal.segments.allSatisfy { segment in
            guard let text = segment.as(StringSegmentSyntax.self)?.content.text else { return true }
            return text.allSatisfy { $0 == "-" || ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }
}
