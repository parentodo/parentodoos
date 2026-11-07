import SwiftSyntax

// Rules that keep one layer from reaching into another: imports, class-based
// Views, View bodies in a ViewModel layer, concrete Repository instantiation,
// and protocol-to-concrete downcasts.
enum LayerBoundaryRules {
    /// `.forbidImport` — `Firebase` also matches `FirebaseFirestore`,
    /// `Firebase.Auth`, and other SDK modules.
    static func checkImport(_ node: ImportDeclSyntax, context: TraversalContext) {
        let importedModule = node.path.map(\.name.text).joined(separator: ".")
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidImport(pattern, ruleID, message, fix) = rule else { continue }

            let isMatch = importedModule == pattern
                || importedModule.hasPrefix(pattern + ".")
                || importedModule.hasPrefix(pattern + "F")
                || importedModule.hasPrefix(pattern) && importedModule.count > pattern.count

            guard isMatch else { continue }

            context.record(
                ruleID: ruleID,
                message: "import '\(importedModule)' is forbidden in this layer. \(message)",
                fix: fix,
                at: location
            )
        }
    }

    /// `.forbidClassConformingToView` — `class FooView: View` must be a struct.
    static func checkClassConformsToView(_ node: ClassDeclSyntax, context: TraversalContext) {
        let conformsToView = node.inheritanceClause?.inheritedTypes.contains { inherited in
            inherited.type.trimmedDescription == "View"
        } ?? false
        guard conformsToView else { return }

        let className = node.name.text
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidClassConformingToView(ruleID, message, fix) = rule else { continue }
            context.record(
                ruleID: ruleID,
                message: "'class \(className): View' \(message)",
                fix: fix,
                at: location
            )
        }
    }

    /// `.forbidViewBody` — `var body: some View` means a View landed in the
    /// ViewModel layer.
    static func checkViewBody(_ node: VariableDeclSyntax, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidViewBody(ruleID, message, fix) = rule else { continue }

            for binding in node.bindings {
                guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                      pattern.identifier.text == "body" else { continue }
                guard let typeAnnotation = binding.typeAnnotation else { continue }
                guard typeAnnotation.type.trimmedDescription.contains("View") else { continue }

                context.record(ruleID: ruleID, message: message, fix: fix, at: context.location(of: node))
            }
        }
    }

    /// `.forbidCallExpression` — a zero-argument `XxxRepository()` is a direct
    /// concrete instantiation.
    static func checkRepositoryInstantiation(
        _ node: FunctionCallExprSyntax,
        calleeName: String,
        context: TraversalContext
    ) {
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidCallExpression(callPattern, ruleID, message, fix) = rule else { continue }

            let typeSuffix = callPattern.hasSuffix("()") ? String(callPattern.dropLast(2)) : callPattern
            guard calleeName.hasSuffix(typeSuffix) else { continue }
            guard node.arguments.isEmpty else { continue }

            context.record(
                ruleID: ruleID,
                message: "'\(calleeName)()' is a direct Repository instantiation. \(message)",
                fix: fix,
                at: location
            )
        }
    }

    /// `.forbidTypeDowncast` for `x as? Type` / `x as! Type`.
    static func checkAsExpression(_ node: AsExprSyntax, context: TraversalContext) {
        guard let operatorToken = node.questionOrExclamationMark,
              operatorToken.text == "?" || operatorToken.text == "!" else {
            return
        }

        recordDowncast(
            operatorText: "as\(operatorToken.text)",
            targetName: node.type.trimmedDescription,
            at: node,
            context: context
        )
    }

    /// The parser keeps `value as? Type` as an unresolved pair inside a
    /// SequenceExpr: `UnresolvedAsExprSyntax('as?')` then `TypeExprSyntax(Type)`.
    /// AsExprSyntax only appears after semantic folding, which the parser never runs.
    static func checkSequenceDowncasts(_ node: SequenceExprSyntax, context: TraversalContext) {
        let elements = Array(node.elements)

        for (index, element) in elements.enumerated() {
            guard let unresolved = element.as(UnresolvedAsExprSyntax.self),
                  let operatorToken = unresolved.questionOrExclamationMark,
                  operatorToken.text == "?" || operatorToken.text == "!" else {
                continue
            }
            guard index + 1 < elements.count,
                  let typeExpression = elements[index + 1].as(TypeExprSyntax.self) else {
                continue
            }

            recordDowncast(
                operatorText: "as\(operatorToken.text)",
                targetName: typeExpression.type.trimmedDescription,
                at: unresolved,
                context: context
            )
        }
    }

    private static func recordDowncast(
        operatorText: String,
        targetName: String,
        at node: some SyntaxProtocol,
        context: TraversalContext
    ) {
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .forbidTypeDowncast(typePattern, ruleID, message, fix) = rule else { continue }
            guard targetName.hasSuffix(typePattern) else { continue }

            context.record(
                ruleID: ruleID,
                message: "'\(operatorText) \(targetName)' is a forbidden downcast. \(message)",
                fix: fix,
                at: location
            )
        }
    }
}
