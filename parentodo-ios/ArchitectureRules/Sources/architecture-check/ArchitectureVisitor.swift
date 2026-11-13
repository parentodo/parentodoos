import SwiftSyntax

// =============================================================================
// ArchitectureVisitor
// =============================================================================
//
// Walks one parsed Swift file and routes each node to the rule family that owns
// it. Shared traversal state lives in `TraversalContext`; the predicates live in
// Rules/*Rules.swift:
//
//   LayerBoundaryRules  imports, class-based Views, View bodies, Repository
//                       instantiation, protocol-to-concrete downcasts
//   CallShapeRules      inline closure arguments, tap gestures over controls
//   ConfirmationRules   confirmation requests and their closures
//   DeclarationRules    annotations, return types, typed handles, deinit cleanup
//   SourceHygieneRules  SwiftLint suppression comments
// =============================================================================

final class ArchitectureVisitor: SyntaxVisitor {
    private let context: TraversalContext

    var violations: [Violation] { context.violations }

    init(filePath: String, rules: [LayerRule], converter: SourceLocationConverter) {
        self.context = TraversalContext(filePath: filePath, rules: rules, converter: converter)
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
        SourceHygieneRules.checkSwiftLintSuppression(in: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        LayerBoundaryRules.checkImport(node, context: context)
        return .skipChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        DeclarationRules.checkClassAnnotation(node, context: context)
        LayerBoundaryRules.checkClassConformsToView(node, context: context)
        DeclarationRules.checkDeinitCleanup(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        DeclarationRules.checkActorDeinitCleanup(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        LayerBoundaryRules.checkViewBody(node, context: context)
        DeclarationRules.checkUntypedStoredProperty(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        ConfirmationRules.beginFunction(node, context: context)
        DeclarationRules.checkFunctionReturnType(node, context: context)
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        ConfirmationRules.endFunction(context: context)
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        guard let calleeName = CallShapeRules.calleeName(of: node) else { return .visitChildren }

        ConfirmationRules.recordCall(calleeName, context: context)
        CallShapeRules.checkTapGestureOverControls(node, calleeName: calleeName, context: context)
        CallShapeRules.checkInlineClosureArgument(node, calleeName: calleeName, context: context)
        LayerBoundaryRules.checkRepositoryInstantiation(node, calleeName: calleeName, context: context)
        AccessibilityRules.checkInteractiveIdentifier(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        LayerBoundaryRules.checkAsExpression(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        ConfirmationRules.beginClosure(context: context)
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        ConfirmationRules.endClosure(node, context: context)
    }

    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        ConfirmationRules.checkIntentAssignment(node, context: context)
        LayerBoundaryRules.checkSequenceDowncasts(node, context: context)
        return .visitChildren
    }
}
