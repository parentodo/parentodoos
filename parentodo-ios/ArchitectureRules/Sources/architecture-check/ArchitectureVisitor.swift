import Foundation
import SwiftSyntax

struct ConcreteFunctionDeclaration {
    enum Scope {
        case directTypeMember
        case directExtensionMember
        case topLevel
        case nested
        case protocolMember
    }

    let name: String
    let lexicalOwner: String?
    let scope: Scope
    let file: String
    let line: Int
    let column: Int

    func belongs(to ownerTypeName: String) -> Bool {
        guard lexicalOwner == ownerTypeName else {
            return false
        }

        switch scope {
        case .directTypeMember, .directExtensionMember:
            return true
        case .topLevel, .nested, .protocolMember:
            return false
        }
    }
}

// =============================================================================
// ArchitectureVisitor
// =============================================================================
//
// A SwiftSyntax SyntaxVisitor that walks a parsed Swift file (AST) and
// collects Violations for any LayerRules that are broken.
//
// This is the core of the SwiftSyntax-based approach: instead of matching
// text patterns with grep, we inspect actual AST nodes:
//
//   ImportDeclSyntax          → for import checks
//   ClassDeclSyntax           → for @Observable requirement + class-based View check
//   VariableDeclSyntax        → for 'var body: some View' detection in ViewModel files
//   FunctionCallExprSyntax    → for concrete Repository instantiation detection
//   AsExprSyntax              → for protocol-to-concrete downcast detection
// =============================================================================

final class ArchitectureVisitor: SyntaxVisitor {
    private(set) var violations: [Violation] = []
    private(set) var concreteFunctionDeclarations: [ConcreteFunctionDeclaration] = []

    private let filePath: String
    private let rules: [LayerRule]
    private let converter: SourceLocationConverter
    private enum OwnerKind {
        case classDeclaration
        case actorDeclaration
        case structDeclaration
        case enumDeclaration
        case extensionDeclaration
        case protocolDeclaration
    }

    private struct OwnerContext {
        let name: String
        let kind: OwnerKind
        let isTopLevel: Bool
    }

    private var ownerStack: [OwnerContext] = []
    private var functionNestingDepth = 0
    private var closureNestingDepth = 0
    private var codeBlockNestingDepth = 0

    init(filePath: String, rules: [LayerRule], converter: SourceLocationConverter) {
        self.filePath = filePath
        self.rules = rules
        self.converter = converter
        super.init(viewMode: .sourceAccurate)
    }
    // =========================================================================
    // MARK: - Source-wide comments
    //
    // Handles rules: forbidSwiftLintSuppression
    //
    // Comments live in token trivia rather than expression/declaration nodes.
    // Inspecting source-accurate trivia avoids matching string literals that
    // merely contain a SwiftLint directive-shaped string.
    // =========================================================================

    override func visit(_ node: SourceFileSyntax) -> SyntaxVisitorContinueKind {
        for rule in rules {
            guard case let .forbidSwiftLintSuppression(ruleID, message, fix) = rule else { continue }

            for token in node.tokens(viewMode: .sourceAccurate) {
                checkSwiftLintSuppression(
                    trivia: token.leadingTrivia,
                    startingAt: token.position,
                    ruleID: ruleID,
                    message: message,
                    fix: fix
                )
                checkSwiftLintSuppression(
                    trivia: token.trailingTrivia,
                    startingAt: token.endPositionBeforeTrailingTrivia,
                    ruleID: ruleID,
                    message: message,
                    fix: fix
                )
            }
        }

        return .visitChildren
    }


    // =========================================================================
    // MARK: - Import declarations
    //
    // Handles rules: forbidImport
    //
    // For `import FirebaseFirestore`:
    //   node.path = [AccessPathComponentSyntax("FirebaseFirestore")]
    //   importedModule = "FirebaseFirestore"
    //
    // For `import Firebase.Auth`:
    //   importedModule = "Firebase.Auth"
    // =========================================================================

    override func visit(_ node: ImportDeclSyntax) -> SyntaxVisitorContinueKind {
        let importedModule = node.path.map(\.name.text).joined(separator: ".")
        let location = node.startLocation(converter: converter)

        for rule in rules {
            guard case let .forbidImport(pattern, ruleID, message, fix) = rule else { continue }

            // Match: "Firebase" pattern catches "Firebase", "FirebaseFirestore", "Firebase.Auth", etc.
            let isMatch = importedModule == pattern
                || importedModule.hasPrefix(pattern + ".")
                || importedModule.hasPrefix(pattern + "F") // e.g. FirebaseFirestore
                || importedModule.hasPrefix(pattern) && importedModule.count > pattern.count

            guard isMatch else { continue }

            violations.append(Violation(
                file: filePath,
                line: location.line,
                column: location.column,
                ruleID: ruleID,
                message: "import '\(importedModule)' is forbidden in this layer. \(message)",
                fix: fix
            ))
        }

        return .skipChildren
    }

    // =========================================================================
    // MARK: - Class declarations
    //
    // Handles rules: requireAnnotationOnClass, forbidClassConformingToView
    //
    // Example 1 — ViewModel must be @Observable:
    //   @Observable          ← AttributeSyntax with attributeName "Observable"
    //   final class HomeViewModel { ... }
    //
    // Example 2 — View must not be a class:
    //   class HomeView: View { ... }  ← ClassDeclSyntax with inheritance "View"
    // =========================================================================

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        let className = node.name.text
        let location = node.startLocation(converter: converter)

        for rule in rules {
            switch rule {

            // -----------------------------------------------------------------
            // requireAnnotationOnClass:
            // Only checks classes whose name ends with classNameSuffix.
            // e.g. suffix "ViewModel" → only checks "HomeViewModel", not helpers.
            // -----------------------------------------------------------------
            case let .requireAnnotationOnClass(annotation, classNameSuffix, ruleID, message, fix):
                guard className.hasSuffix(classNameSuffix) else { break }

                let hasAnnotation = node.attributes.contains { element in
                    // AttributeSyntax.attributeName is IdentifierTypeSyntax in SwiftSyntax 600
                    element.as(AttributeSyntax.self)?.attributeName.trimmedDescription == annotation
                }

                guard !hasAnnotation else { break }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'\(className)': \(message)",
                    fix: fix
                ))

            // -----------------------------------------------------------------
            // forbidClassConformingToView:
            // Detects `class FooView: View` — should always be `struct FooView: View`.
            // Checks inheritanceClause for "View" type conformance.
            // -----------------------------------------------------------------
            case let .forbidClassConformingToView(ruleID, message, fix):
                let conformsToView = node.inheritanceClause?.inheritedTypes.contains { inherited in
                    inherited.type.trimmedDescription == "View"
                } ?? false

                guard conformsToView else { break }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'class \(className): View' \(message)",
                    fix: fix
                ))

            default:
                break
            }
        }

        // requireDeinitCleanup needs full member-block context — delegated to helper.
        checkDeinitCleanup(members: node.memberBlock.members, typeName: className, location: location)
        pushOwner(named: className, kind: .classDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: ClassDeclSyntax) {
        popOwner()
    }

    // Actors follow the same deinit-cleanup contract as classes.
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        let actorName = node.name.text
        let location = node.startLocation(converter: converter)
        checkDeinitCleanup(members: node.memberBlock.members, typeName: actorName, location: location)
        pushOwner(named: actorName, kind: .actorDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: ActorDeclSyntax) {
        popOwner()
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        pushOwner(named: node.name.text, kind: .structDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: StructDeclSyntax) {
        popOwner()
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        pushOwner(named: node.name.text, kind: .enumDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: EnumDeclSyntax) {
        popOwner()
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        pushOwner(named: node.extendedType.trimmedDescription, kind: .extensionDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: ExtensionDeclSyntax) {
        popOwner()
    }

    override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind {
        pushOwner(named: node.name.text, kind: .protocolDeclaration)
        return .visitChildren
    }

    override func visitPost(_ node: ProtocolDeclSyntax) {
        popOwner()
    }

    // =========================================================================
    // MARK: - Variable declarations
    //
    // Handles rules: forbidViewBody
    //
    // Detects `var body: some View { ... }` in ViewModel files.
    // This means a SwiftUI View was accidentally placed in the ViewModel layer.
    //
    // AST for `var body: some View`:
    //   VariableDeclSyntax
    //     bindingSpecifier: "var"
    //     bindings[0]:
    //       pattern: IdentifierPatternSyntax(identifier: "body")
    //       typeAnnotation: TypeAnnotationSyntax
    //         type: SomeOrAnyTypeSyntax (trimmedDescription: "some View")
    // =========================================================================

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        for rule in rules {
            switch rule {

            // -----------------------------------------------------------------
            // forbidViewBody:
            // Detects `var body: some View { ... }` — means a SwiftUI View was
            // accidentally placed in the ViewModel layer.
            // -----------------------------------------------------------------
            case let .forbidViewBody(ruleID, message, fix):
                for binding in node.bindings {
                    guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self),
                          pattern.identifier.text == "body" else { continue }

                    guard let typeAnnotation = binding.typeAnnotation else { continue }
                    let typeText = typeAnnotation.type.trimmedDescription
                    guard typeText.contains("View") else { continue }

                    let location = node.startLocation(converter: converter)
                    violations.append(Violation(
                        file: filePath,
                        line: location.line,
                        column: location.column,
                        ruleID: ruleID,
                        message: message,
                        fix: fix
                    ))
                }

            // -----------------------------------------------------------------
            // forbidUntypedStoredProperty:
            // Detects `var xxxHandle: AnyObject?` / `var xxxListener: Any?` etc.
            // where the variable name ends in a listener-ish suffix — catches
            // type-erased cancellable resources that bypass .cancel() tracking.
            // -----------------------------------------------------------------
            case let .forbidUntypedStoredProperty(forbiddenTypes, nameSuffixes, ruleID, message, fix):
                for binding in node.bindings {
                    guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
                    let varName = pattern.identifier.text

                    guard nameSuffixes.contains(where: { varName.hasSuffix($0) }) else { continue }
                    guard let typeAnnotation = binding.typeAnnotation else { continue }

                    var baseType = typeAnnotation.type.trimmedDescription
                    // Strip trailing ? or ! to get the underlying type name.
                    while baseType.hasSuffix("?") || baseType.hasSuffix("!") {
                        baseType = String(baseType.dropLast())
                    }
                    guard forbiddenTypes.contains(baseType) else { continue }

                    let location = node.startLocation(converter: converter)
                    violations.append(Violation(
                        file: filePath,
                        line: location.line,
                        column: location.column,
                        ruleID: ruleID,
                        message: "'\(varName): \(typeAnnotation.type.trimmedDescription)' \(message)",
                        fix: fix
                    ))
                }

            default:
                break
            }
        }

        return .visitChildren
    }

    // =========================================================================
    // MARK: - Function declarations
    //
    // Handles rules: requireFunctionReturnType
    //
    // Enforces return type contracts on APIs matching a name prefix. Example:
    // all `listen*` functions in Repository protocols must return `ListenerHandle?`.
    //
    // AST for `func listenToTodos(...) -> ListenerHandle?`:
    //   FunctionDeclSyntax
    //     name.text: "listenToTodos"
    //     signature.returnClause.type.trimmedDescription: "ListenerHandle?"
    // =========================================================================

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        closureNestingDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        closureNestingDepth -= 1
    }

    override func visit(_ node: CodeBlockSyntax) -> SyntaxVisitorContinueKind {
        codeBlockNestingDepth += 1
        return .visitChildren
    }

    override func visitPost(_ node: CodeBlockSyntax) {
        codeBlockNestingDepth -= 1
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let funcName = node.name.text
        let location = node.startLocation(converter: converter)
        let concreteDeclaration = node.body.map { _ in
            ConcreteFunctionDeclaration(
                name: funcName,
                lexicalOwner: ownerStack.last?.name,
                scope: functionScope(),
                file: filePath,
                line: location.line,
                column: location.column
            )
        }

        if let concreteDeclaration {
            concreteFunctionDeclarations.append(concreteDeclaration)
        }

        for rule in rules {
            switch rule {
            case let .requireFunctionReturnType(prefix, allowed, ruleID, message, fix):
                guard funcName.hasPrefix(prefix) else { continue }

                let returnType: String
                if let returnClause = node.signature.returnClause {
                    returnType = returnClause.type.trimmedDescription
                } else {
                    returnType = "Void"
                }

                guard !allowed.contains(returnType) else { continue }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'func \(funcName)(...) -> \(returnType)' — \(message)",
                    fix: fix
                ))

            case let .requireFirestoreTransactionFactoryContract(
                factoryName,
                ownerTypeName,
                callsiteFunctionName,
                captureNames,
                ruleID,
                message,
                fix
            ):
                guard let concreteDeclaration,
                      concreteDeclaration.belongs(to: ownerTypeName) else {
                    continue
                }

                if funcName == factoryName {
                    checkFirestoreTransactionFactory(
                        node,
                        factoryName: factoryName,
                        captureNames: captureNames,
                        ruleID: ruleID,
                        message: message,
                        fix: fix
                    )
                }
                if funcName == callsiteFunctionName {
                    checkFirestoreTransactionCallsite(
                        node,
                        factoryName: factoryName,
                        captureNames: captureNames,
                        ruleID: ruleID,
                        message: message,
                        fix: fix
                    )
                }

            default:
                break
            }
        }

        functionNestingDepth += 1
        return .visitChildren
    }
    override func visitPost(_ node: FunctionDeclSyntax) {
        functionNestingDepth -= 1
    }


    // =========================================================================
    // MARK: - Class / actor deinit cleanup requirement
    //
    // Handles rules: requireDeinitCleanup
    //
    // Scans each class/actor body for:
    //   1. Stored properties whose type contains `propertyTypePattern`
    //   2. Presence of a `deinit` whose body text includes `.<cleanupMethodName>(`
    // If (1) is present without (2), emit a violation.
    //
    // This catches: `var handle: ListenerHandle?` without `deinit { handle?.cancel() }`.
    // =========================================================================

    private func checkDeinitCleanup(
        members: MemberBlockItemListSyntax,
        typeName: String,
        location: SourceLocation
    ) {
        for rule in rules {
            guard case let .requireDeinitCleanup(propPattern, cleanupMethod, ruleID, message, fix) = rule else { continue }

            // 1. Does any stored property's type contain the pattern?
            let hasTargetProperty = members.contains { member in
                guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { return false }
                return varDecl.bindings.contains { binding in
                    guard let typeAnnotation = binding.typeAnnotation else { return false }
                    return typeAnnotation.type.trimmedDescription.contains(propPattern)
                }
            }
            guard hasTargetProperty else { continue }

            // 2. Is there a deinit that references `.<cleanupMethod>(`?
            let deinitCallsCleanup = members.contains { member in
                guard let deinitDecl = member.decl.as(DeinitializerDeclSyntax.self) else { return false }
                let bodyText = deinitDecl.body?.description ?? ""
                return bodyText.contains(".\(cleanupMethod)(")
            }
            guard !deinitCallsCleanup else { continue }

            violations.append(Violation(
                file: filePath,
                line: location.line,
                column: location.column,
                ruleID: ruleID,
                message: "'\(typeName)': \(message)",
                fix: fix
            ))
        }
    }

    // =========================================================================
    // MARK: - Function call expressions
    //
    // Handles rules: forbidCallExpression
    //
    // Detects concrete Repository instantiation in Views/ViewModels:
    //   TodoRepository()        ← calledExpression = "TodoRepository", arguments empty
    //   FamilyRepository()      ← same pattern
    //
    // AST for `TodoRepository()`:
    //   FunctionCallExprSyntax
    //     calledExpression: DeclReferenceExprSyntax(baseName: "TodoRepository")
    //     arguments: []   (empty — no-arg init)
    // =========================================================================

    override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
        // Extract the base name of the called expression (e.g. "TodoRepository")
        let calleeName: String
        if let declRef = node.calledExpression.as(DeclReferenceExprSyntax.self) {
            calleeName = declRef.baseName.text
        } else if let memberAccess = node.calledExpression.as(MemberAccessExprSyntax.self) {
            calleeName = memberAccess.declName.baseName.text
        } else {
            return .visitChildren
        }

        let location = node.startLocation(converter: converter)

        for rule in rules {
            switch rule {
            case let .forbidCallExpression(callPattern, ruleID, message, fix):
                // callPattern is e.g. "Repository()" — check if calleeName ends with "Repository"
                // and the call has no arguments (i.e. it's a zero-arg init `XxxRepository()`).
                // Strip the trailing "()" from the pattern to get the type-name suffix.
                let typeSuffix = callPattern.hasSuffix("()") ? String(callPattern.dropLast(2)) : callPattern
                guard calleeName.hasSuffix(typeSuffix) else { continue }
                // Only flag zero-argument calls (direct `Type()` instantiation).
                guard node.arguments.isEmpty else { continue }

                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'\(calleeName)()' is a direct Repository instantiation. \(message)",
                    fix: fix
                ))

            case let .forbidInlineClosureArgument(functionName, ruleID, message, fix):
                guard calleeName == functionName else { continue }
                guard let firstArgument = node.arguments.first?.expression,
                      isConfiguredFirestoreTransactionFactoryCall(firstArgument) else {
                    violations.append(Violation(
                        file: filePath,
                        line: location.line,
                        column: location.column,
                        ruleID: ruleID,
                        message: "'\(calleeName)' receives an inline closure, named closure reference, or unapproved transaction-block expression; only a direct configured Self factory call is allowed as its first argument. \(message)",
                        fix: fix
                    ))
                    continue
                }

            default:
                continue
            }
        }

        return .visitChildren
    }
    // =========================================================================
    // MARK: - Firestore transaction factory contracts
    // =========================================================================

    private func checkFirestoreTransactionFactory(
        _ factory: FunctionDeclSyntax,
        factoryName: String,
        captureNames: [String],
        ruleID: String,
        message: String,
        fix: String
    ) {
        let hasNonisolated = factory.modifiers.contains {
            $0.name.text == "nonisolated" && $0.detail == nil
        }
        let hasStatic = factory.modifiers.contains { $0.name.text == "static" }
        guard hasNonisolated && hasStatic else {
            recordContractViolation(
                at: factory,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "'\(factoryName)' must be declared 'nonisolated static'."
            )
            return
        }

        let returnType = factory.signature.returnClause?.type.trimmedDescription
        guard returnType == "(Transaction, NSErrorPointer) -> Any?" else {
            recordContractViolation(
                at: factory,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "'\(factoryName)' must return exactly '(Transaction, NSErrorPointer) -> Any?'; found '\(returnType ?? "Void")'."
            )
            return
        }

        let parameterNames = factory.signature.parameterClause.parameters.map {
            ($0.secondName ?? $0.firstName).text
        }
        if parameterNames != captureNames {
            recordContractViolation(
                at: factory,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "'\(factoryName)' parameters must be exactly \(captureListDescription(captureNames)); found \(captureListDescription(parameterNames))."
            )
        }

        guard let closure = transactionClosure(in: factory) else {
            recordContractViolation(
                at: factory,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "'\(factoryName)' must return a transaction closure literal."
            )
            return
        }

        guard let captureClause = closure.signature?.capture else {
            recordContractViolation(
                at: closure,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "The transaction closure in '\(factoryName)' must declare \(captureListDescription(captureNames))."
            )
            return
        }

        let captures = Array(captureClause.items)
        for capture in captures {
            if capture.specifier != nil {
                recordContractViolation(
                    at: capture,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "Transaction captures must not use weak or unowned ownership specifiers."
                )
            }

            if capture.name.text == "self" {
                recordContractViolation(
                    at: capture,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "Transaction captures must not capture self."
                )
            }

            if capture.initializer != nil {
                recordContractViolation(
                    at: capture,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "Transaction captures must be direct factory-parameter references, not member, call, subscript, or other initializer expressions."
                )
            }

            if !parameterNames.contains(capture.name.text) {
                recordContractViolation(
                    at: capture,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "Capture '\(capture.name.text)' is not a factory parameter, so it may resolve to self, member, call, subscript, or global state."
                )
            }
        }

        let actualCaptureNames = captures.map(\.name.text)
        guard actualCaptureNames == captureNames,
              captures.allSatisfy({ $0.specifier == nil && $0.initializer == nil }) else {
            recordContractViolation(
                at: captureClause,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "The transaction capture list must be exactly \(captureListDescription(captureNames)); found \(captureListDescription(actualCaptureNames))."
            )
            return
        }

        let selfReferences = ExplicitSelfReferenceCollector()
        selfReferences.walk(closure)
        for reference in selfReferences.references {
            recordContractViolation(
                at: reference,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "The transaction closure must not explicitly reference self."
            )
        }
    }

    private func checkFirestoreTransactionCallsite(
        _ function: FunctionDeclSyntax,
        factoryName: String,
        captureNames: [String],
        ruleID: String,
        message: String,
        fix: String
    ) {
        guard let body = function.body else {
            return
        }

        let collector = ScopeAwareFunctionCallCollector()
        collector.walk(body)
        let transactionCalls = collector.calls.filter { functionCallName($0) == "runTransaction" }
        guard !transactionCalls.isEmpty else {
            recordContractViolation(
                at: function,
                ruleID: ruleID,
                message: message,
                fix: fix,
                detail: "Callsite '\(function.name.text)' must invoke runTransaction with Self.\(factoryName)(...)."
            )
            return
        }

        for transactionCall in transactionCalls {
            guard let firstArgument = transactionCall.arguments.first?.expression else {
                recordContractViolation(
                    at: transactionCall,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "The first runTransaction argument must be exactly Self.\(factoryName)(...)."
                )
                continue
            }

            guard let factoryCall = firstArgument.as(FunctionCallExprSyntax.self),
                  isSelfFactoryCall(factoryCall, named: factoryName) else {
                recordContractViolation(
                    at: firstArgument,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "The first runTransaction argument must be exactly Self.\(factoryName)(...)."
                )
                continue
            }

            let argumentNames = factoryCall.arguments.compactMap {
                $0.expression.as(DeclReferenceExprSyntax.self)?.baseName.text
            }
            guard argumentNames == captureNames,
                  factoryCall.arguments.count == captureNames.count else {
                recordContractViolation(
                    at: factoryCall,
                    ruleID: ruleID,
                    message: message,
                    fix: fix,
                    detail: "Self.\(factoryName) must receive exactly \(captureListDescription(captureNames)); found \(captureListDescription(argumentNames))."
                )
                continue
            }
        }
    }

    private func checkSwiftLintSuppression(
        trivia: Trivia,
        startingAt position: AbsolutePosition,
        ruleID: String,
        message: String,
        fix: String
    ) {
        var offset = position.utf8Offset
        for piece in trivia {
            if let comment = commentText(from: piece),
               comment.contains("swiftlint:disable") || comment.contains("swiftlint:enable") {
                let location = converter.location(for: AbsolutePosition(utf8Offset: offset))
                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "\(message) Found '\(comment.trimmingCharacters(in: .whitespacesAndNewlines))'.",
                    fix: fix
                ))
            }
            offset += piece.sourceLength.utf8Length
        }
    }

    private func transactionClosure(in factory: FunctionDeclSyntax) -> ClosureExprSyntax? {
        guard let body = factory.body else { return nil }

        for statement in body.statements {
            if let closure = statement.item.as(ClosureExprSyntax.self) {
                return closure
            }
            if let returnStatement = statement.item.as(ReturnStmtSyntax.self),
               let closure = returnStatement.expression?.as(ClosureExprSyntax.self) {
                return closure
            }
        }
        return nil
    }
    private func pushOwner(named name: String, kind: OwnerKind) {
        ownerStack.append(OwnerContext(
            name: name,
            kind: kind,
            isTopLevel: ownerStack.isEmpty
                && functionNestingDepth == 0
                && closureNestingDepth == 0
                && codeBlockNestingDepth == 0
        ))
    }

    private func popOwner() {
        ownerStack.removeLast()
    }

    private func functionScope() -> ConcreteFunctionDeclaration.Scope {
        guard functionNestingDepth == 0,
              closureNestingDepth == 0,
              codeBlockNestingDepth == 0 else {
            return .nested
        }

        guard let owner = ownerStack.last else {
            return .topLevel
        }
        guard owner.isTopLevel else {
            return .nested
        }

        switch owner.kind {
        case .extensionDeclaration:
            return .directExtensionMember
        case .protocolDeclaration:
            return .protocolMember
        case .classDeclaration, .actorDeclaration, .structDeclaration, .enumDeclaration:
            return .directTypeMember
        }
    }



    private func functionCallName(_ call: FunctionCallExprSyntax) -> String? {
        if let declaration = call.calledExpression.as(DeclReferenceExprSyntax.self) {
            return declaration.baseName.text
        }
        if let memberAccess = call.calledExpression.as(MemberAccessExprSyntax.self) {
            return memberAccess.declName.baseName.text
        }
        return nil
    }

    private func isConfiguredFirestoreTransactionFactoryCall(_ expression: ExprSyntax) -> Bool {
        guard let factoryCall = expression.as(FunctionCallExprSyntax.self),
              let factoryName = selfFactoryName(factoryCall),
              let ownerTypeName = ownerStack.last?.name else {
            return false
        }

        return rules.contains { rule in
            guard case let .requireFirestoreTransactionFactoryContract(
                configuredFactoryName,
                configuredOwnerTypeName,
                _,
                _,
                _,
                _,
                _
            ) = rule else {
                return false
            }
            return configuredFactoryName == factoryName
                && configuredOwnerTypeName == ownerTypeName
        }
    }

    private func isSelfFactoryCall(_ call: FunctionCallExprSyntax, named factoryName: String) -> Bool {
        selfFactoryName(call) == factoryName
    }

    private func selfFactoryName(_ call: FunctionCallExprSyntax) -> String? {
        guard let memberAccess = call.calledExpression.as(MemberAccessExprSyntax.self),
              let base = memberAccess.base?.as(DeclReferenceExprSyntax.self),
              base.baseName.text == "Self" else {
            return nil
        }
        return memberAccess.declName.baseName.text
    }

    private func captureListDescription(_ names: [String]) -> String {
        "[\(names.joined(separator: ", "))]"
    }

    private func commentText(from piece: TriviaPiece) -> String? {
        switch piece {
        case let .lineComment(text),
             let .blockComment(text),
             let .docLineComment(text),
             let .docBlockComment(text):
            return text
        default:
            return nil
        }
    }

    private func recordContractViolation(
        at node: some SyntaxProtocol,
        ruleID: String,
        message: String,
        fix: String,
        detail: String
    ) {
        let location = node.startLocation(converter: converter)
        violations.append(Violation(
            file: filePath,
            line: location.line,
            column: location.column,
            ruleID: ruleID,
            message: "\(detail) \(message)",
            fix: fix
        ))
    }

    private final class ScopeAwareFunctionCallCollector: SyntaxVisitor {
        private(set) var calls: [FunctionCallExprSyntax] = []

        init() {
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            calls.append(node)

            if isImmediatelyExecutedThrowingContinuation(node),
               let continuationClosure = node.trailingClosure {
                collectDirectExecutableCalls(in: continuationClosure)
            }

            return .visitChildren
        }

        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
            return .skipChildren
        }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
            return .skipChildren
        }

        private func isImmediatelyExecutedThrowingContinuation(_ call: FunctionCallExprSyntax) -> Bool {
            call.calledExpression.as(DeclReferenceExprSyntax.self)?.baseName.text
                == "withCheckedThrowingContinuation"
        }

        private func collectDirectExecutableCalls(in closure: ClosureExprSyntax) {
            let collector = DirectExecutableCallCollector()
            for statement in closure.statements {
                collector.walk(statement)
            }
            calls.append(contentsOf: collector.calls)
        }

        private final class DirectExecutableCallCollector: SyntaxVisitor {
            private(set) var calls: [FunctionCallExprSyntax] = []

            init() {
                super.init(viewMode: .sourceAccurate)
            }

            override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
                calls.append(node)
                return .visitChildren
            }

            override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
                return .skipChildren
            }

            override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
                return .skipChildren
            }
        }
    }
    private final class ExplicitSelfReferenceCollector: SyntaxVisitor {
        private(set) var references: [DeclReferenceExprSyntax] = []

        init() {
            super.init(viewMode: .sourceAccurate)
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if node.baseName.text == "self" {
                references.append(node)
            }
            return .visitChildren
        }
    }

    // =========================================================================
    // MARK: - Type-cast expressions
    //
    // Handles rules: forbidTypeDowncast
    //
    // Detects protocol-to-concrete downcast patterns in Models:
    //   todoRepo as? TodoRepository    ← AsExprSyntax with questionOrExclamationMark = "?"
    //
    // AST for `x as? TodoRepository`:
    //   AsExprSyntax
    //     questionOrExclamationMark: "?"
    //     type: IdentifierTypeSyntax(name: "TodoRepository")
    // =========================================================================

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Only flag conditional casts (`as?`), not forced (`as!`) or type conversions (`as`).
        guard node.questionOrExclamationMark?.text == "?" else { return .visitChildren }

        let castTargetName = node.type.trimmedDescription
        let location = node.startLocation(converter: converter)

        for rule in rules {
            guard case let .forbidTypeDowncast(typePattern, ruleID, message, fix) = rule else { continue }
            guard castTargetName.hasSuffix(typePattern) else { continue }

            violations.append(Violation(
                file: filePath,
                line: location.line,
                column: location.column,
                ruleID: ruleID,
                message: "'as? \(castTargetName)' is a forbidden downcast. \(message)",
                fix: fix
            ))
        }

        return .visitChildren
    }
}
