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
//   AmbientTimeRules    device clock and calendar reads outside the clock seam
//   SilentFailureRules  try? around codecs and awaits, raw error text, member bans
//   ConcurrencyRules    isolation escape hatches
//   CivilMonthRules     Foundation year and month arithmetic, RecurrenceRule and month component moves outside
//                       Models/CivilMonthMath.swift
//   ViewDriftRules      ViewModel instantiation, store writes, accessibility ids
//   UIFollowUpRules     Services built in the UI, error text in other forms, a View outside Views/, empty catches and Tasks
//                       that drop a thrown error
//   UIBoundaryRules     engine type and name references, labeled date calls, store extensions, typealiases of
//                       engine types, View declarations and UI types or their extensions outside the paths that may
//                       hold them
// =============================================================================

final class ArchitectureVisitor: SyntaxVisitor {
    private let context: TraversalContext

    var violations: [Violation] { context.violations }

    init(
        filePath: String, relativePath: String, rules: [LayerRule], converter: SourceLocationConverter,
        uiTypes: UIBoundaryRules.UITypeSets = UIBoundaryRules.UITypeSets()
    ) {
        self.context = TraversalContext(
            filePath: filePath,
            relativePath: relativePath,
            rules: rules,
            converter: converter,
            uiTypes: uiTypes
        )
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
        SourceHygieneRules.checkSwiftLintSuppression(in: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        LayerBoundaryRules.checkImport(node, context: context)
        for case let .attribute(attribute) in node.attributes {
            ConcurrencyRules.checkAttribute(attribute, context: context)
        }
        return .skipChildren
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        DeclarationRules.checkClassAnnotation(node, context: context)
        LayerBoundaryRules.checkClassConformsToView(node, context: context)
        UIBoundaryRules.checkViewDeclaration(
            kind: "class", name: node.name.text, inheritance: node.inheritanceClause, at: node, context: context
        )
        UIBoundaryRules.checkTypeDeclaration(kind: "class", name: node.name.text, at: node, context: context)
        DeclarationRules.checkDeinitCleanup(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        DeclarationRules.checkActorDeinitCleanup(node, context: context)
        UIBoundaryRules.checkViewDeclaration(
            kind: "actor", name: node.name.text, inheritance: node.inheritanceClause, at: node, context: context
        )
        UIBoundaryRules.checkTypeDeclaration(kind: "actor", name: node.name.text, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkViewDeclaration(
            kind: "struct", name: node.name.text, inheritance: node.inheritanceClause, at: node, context: context
        )
        UIBoundaryRules.checkTypeDeclaration(kind: "struct", name: node.name.text, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkViewDeclaration(
            kind: "enum", name: node.name.text, inheritance: node.inheritanceClause, at: node, context: context
        )
        UIBoundaryRules.checkTypeDeclaration(kind: "enum", name: node.name.text, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: KeyPathPropertyComponentSyntax) -> SyntaxVisitorContinueKind {
        SilentFailureRules.checkKeyPathComponent(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        LayerBoundaryRules.checkViewBody(node, context: context)
        for binding in node.bindings {
            UIBoundaryRules.checkViewValue(
                kind: "var", name: binding.pattern.trimmedDescription, type: binding.typeAnnotation?.type, at: binding, context: context
            )
            AmbientTimeRules.checkDefault(
                type: binding.typeAnnotation?.type,
                value: binding.initializer?.value,
                context: context
            )
        }
        DeclarationRules.checkUntypedStoredProperty(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkProtocol(node, context: context)
        UIBoundaryRules.checkTypeDeclaration(kind: "protocol", name: node.name.text, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkViewValue(
            kind: "subscript", name: "subscript", type: node.returnClause.type, at: node, context: context
        )
        return .visitChildren
    }

    override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkTypeAlias(node, context: context)
        UIBoundaryRules.checkTypeDeclaration(kind: "typealias", name: node.name.text, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        UIBoundaryRules.checkViewValue(
            kind: "func", name: node.name.text, type: node.signature.returnClause?.type, at: node, context: context
        )
        ConfirmationRules.beginFunction(node, context: context)
        DeclarationRules.checkFunctionReturnType(node, context: context)
        UIFollowUpRules.checkErrorParameterReads(parameters: node.signature.parameterClause, body: node.body, context: context)
        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        ConfirmationRules.endFunction(context: context)
    }

    override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
        AmbientTimeRules.checkDefault(type: node.type, value: node.defaultValue?.value, context: context)
        return .visitChildren
    }

    override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkMember(node, context: context)
        AmbientTimeRules.checkMemberAccess(node, context: context)
        SilentFailureRules.checkMemberReference(node, context: context)
        UIFollowUpRules.checkErrorTextMember(node, context: context)
        ConcurrencyRules.checkMemberAccess(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
        SilentFailureRules.checkTry(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: AttributeSyntax) -> SyntaxVisitorContinueKind {
        ConcurrencyRules.checkAttribute(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: DeclModifierSyntax) -> SyntaxVisitorContinueKind {
        ConcurrencyRules.checkModifier(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
        if node.parent?.is(MemberAccessExprSyntax.self) != true {
            CivilMonthRules.checkReference(node, context: context)
        }
        UIBoundaryRules.checkReference(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkTypeName(node.name, at: node, context: context)
        UIBoundaryRules.checkTypeName(node.name, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkTypeName(node.name, at: node, context: context)
        UIBoundaryRules.checkTypeName(node.name, at: node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkExtension(node, context: context)
        UIBoundaryRules.checkExtension(node, context: context)
        UIFollowUpRules.checkErrorExtension(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: ExpressionSegmentSyntax) -> SyntaxVisitorContinueKind {
        UIFollowUpRules.checkInterpolation(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: CatchClauseSyntax) -> SyntaxVisitorContinueKind {
        UIFollowUpRules.checkCatch(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkInitializer(node, context: context)
        UIFollowUpRules.checkErrorParameterReads(parameters: node.signature.parameterClause, body: node.body, context: context)
        return .visitChildren
    }

    override func visit(_ node: InOutExprSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkInOut(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: FunctionTypeSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkFunctionType(node, context: context)
        return .visitChildren
    }

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        CivilMonthRules.checkCall(node, context: context)
        AmbientTimeRules.checkCall(node, context: context)
        ViewDriftRules.checkCall(node, context: context)
        UIFollowUpRules.checkStringOfError(node, context: context)
        UIFollowUpRules.checkTask(node, context: context)
        guard let calleeName = CallShapeRules.calleeName(of: node) else { return .visitChildren }

        ConfirmationRules.recordCall(calleeName, context: context)
        CallShapeRules.checkTapGestureOverControls(node, calleeName: calleeName, context: context)
        CallShapeRules.checkInlineClosureArgument(node, calleeName: calleeName, context: context)
        LayerBoundaryRules.checkRepositoryInstantiation(node, calleeName: calleeName, context: context)
        AccessibilityRules.checkInteractiveIdentifier(node, context: context)
        UIBoundaryRules.checkCall(node, calleeName: calleeName, context: context)
        UIFollowUpRules.checkConstruction(node, calleeName: calleeName, context: context)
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
        CivilMonthRules.checkAssignment(node, context: context)
        ConfirmationRules.checkIntentAssignment(node, context: context)
        LayerBoundaryRules.checkSequenceDowncasts(node, context: context)
        ViewDriftRules.checkAssignment(node, context: context)
        return .visitChildren
    }
}
