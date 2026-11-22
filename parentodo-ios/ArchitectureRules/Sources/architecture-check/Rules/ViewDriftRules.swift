import SwiftSyntax

// Logic drifting into the wrong layer: a ViewModel that builds another ViewModel, a
// View that writes the store, and accessibility ids a UI test cannot match.
// Not caught (documented in Parentodo/Sources/AGENTS.md): an alias (`let s = store`), a
// binding (`$store.x`), inout (`&store.x`), a mutating method outside mutatingMethodNames,
// a write through a call result (`store.todo(for: id).title = x`), a store reached through
// another object (`viewModel.store.count += 1`), a subscript on the store itself
// (`store[0] = x`), and tuple assignment (`(store.a, store.b) = (1, 2)`).
enum ViewDriftRules {
    /// Standard-library methods that change a collection or a Bool in place, so
    /// `store.todos.append(x)` writes the store as surely as `store.todos = ...`.
    static let mutatingMethodNames: Set<String> = [
        "append", "insert", "remove", "removeAll", "removeFirst", "removeLast", "removeSubrange",
        "removeValue", "popFirst", "popLast", "updateValue", "merge", "formUnion", "formIntersection",
        "formSymmetricDifference", "subtract", "sort", "reverse", "shuffle", "swapAt", "replaceSubrange",
        "toggle",
    ]

    /// Compound assignments. `==`, `!=`, `<=`, `>=`, `~=`, `===` and `!==` also end in `=` but only read.
    static let compoundAssignmentOperators: Set<String> = [
        "+=", "-=", "*=", "/=", "%=", "&=", "|=", "^=", "<<=", ">>=", "&+=", "&-=", "&*=", "&<<=", "&>>=",
    ]

    static func checkCall(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        for rule in context.rules {
            switch rule {
            case let .forbidInstantiationOfSuffix(suffix, text):
                guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text,
                      callee.hasSuffix(suffix), callee != enclosingTypeName(of: node) else { continue }
                context.record(text, subject: "'\(callee)(...)'", at: node)
            case let .requireKebabCaseAccessibilityIdentifier(text):
                guard let member = node.calledExpression.as(MemberAccessExprSyntax.self),
                      member.declName.baseName.text == "accessibilityIdentifier",
                      let literal = node.arguments.first?.expression.as(StringLiteralExprSyntax.self),
                      !isKebabCase(literal) else { continue }
                context.record(text, subject: "accessibilityIdentifier \(literal.trimmedDescription)", at: literal)
            case let .forbidAssignmentThrough(receiverNames, text):
                guard let method = node.calledExpression.as(MemberAccessExprSyntax.self),
                      mutatingMethodNames.contains(method.declName.baseName.text),
                      let base = method.base, let receiver = receiverName(of: base),
                      receiverNames.contains(receiver) else { continue }
                context.record(text, subject: "'\(method.trimmedDescription)(...)'", at: node)
            default:
                continue
            }
        }
    }

    static func checkAssignment(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)
        guard let index = elements.firstIndex(where: isAssignment), index > 0,
              let receiver = receiverName(of: elements[index - 1]) else { return }
        let target = elements[index - 1]
        let assignment = elements[index].as(BinaryOperatorExprSyntax.self)?.operator.text ?? "="

        for rule in context.rules {
            guard case let .forbidAssignmentThrough(receiverNames, text) = rule,
                  receiverNames.contains(receiver) else { continue }
            context.record(text, subject: "'\(target.trimmedDescription) \(assignment) ...'", at: target)
        }
    }

    private static func isAssignment(_ element: ExprSyntax) -> Bool {
        if element.is(AssignmentExprSyntax.self) { return true }
        guard let binary = element.as(BinaryOperatorExprSyntax.self) else { return false }
        return compoundAssignmentOperators.contains(binary.operator.text)
    }

    /// `store.a.b`, `self.store.a` and `store.a[i]?.b` all have receiver `store`; a bare
    /// `store` has none, so a call on the store itself (its own intent method) passes.
    private static func receiverName(of target: ExprSyntax) -> String? {
        var names: [String] = []
        var current: ExprSyntax? = target
        while let expr = current {
            if let member = expr.as(MemberAccessExprSyntax.self) {
                names.append(member.declName.baseName.text)
                current = member.base
            } else if let subscriptCall = expr.as(SubscriptCallExprSyntax.self) {
                current = subscriptCall.calledExpression
            } else if let chained = expr.as(OptionalChainingExprSyntax.self) {
                current = chained.expression
            } else if let unwrapped = expr.as(ForceUnwrapExprSyntax.self) {
                current = unwrapped.expression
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

    /// The type the code sits in: `HomeViewModel` inside the class or an extension of it.
    private static func enclosingTypeName(of node: some SyntaxProtocol) -> String? {
        var current = node.parent
        while let syntax = current {
            if let decl = syntax.as(ClassDeclSyntax.self) { return decl.name.text }
            if let decl = syntax.as(StructDeclSyntax.self) { return decl.name.text }
            if let decl = syntax.as(ActorDeclSyntax.self) { return decl.name.text }
            if let decl = syntax.as(EnumDeclSyntax.self) { return decl.name.text }
            if let decl = syntax.as(ExtensionDeclSyntax.self) { return decl.extendedType.trimmedDescription }
            current = syntax.parent
        }
        return nil
    }

    private static func isKebabCase(_ literal: StringLiteralExprSyntax) -> Bool {
        literal.segments.allSatisfy { segment in
            guard let text = segment.as(StringSegmentSyntax.self)?.content.text else { return true }
            return text.allSatisfy { $0 == "-" || ("a"..."z").contains($0) || ("0"..."9").contains($0) }
        }
    }
}
