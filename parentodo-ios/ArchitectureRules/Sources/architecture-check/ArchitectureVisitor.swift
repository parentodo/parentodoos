import Foundation
import SwiftSyntax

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

    private var intentFunctionStack: [(forbiddenTargetPrefixes: [String], ruleID: String, message: String, fix: String)?] = []

    private var closureFrames: [(calls: [String], assigns: [String], position: AbsolutePosition)] = []

    private let filePath: String
    private let rules: [LayerRule]
    private let converter: SourceLocationConverter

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
        return .visitChildren
    }

    // Actors follow the same deinit-cleanup contract as classes.
    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        let actorName = node.name.text
        let location = node.startLocation(converter: converter)
        checkDeinitCleanup(members: node.memberBlock.members, typeName: actorName, location: location)
        return .visitChildren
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

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        let funcName = node.name.text
        let location = node.startLocation(converter: converter)

        intentFunctionStack.append(matchingIntentRule(for: funcName))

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

            default:
                break
            }
        }

        return .visitChildren
    }

    override func visitPost(_ node: FunctionDeclSyntax) {
        if !intentFunctionStack.isEmpty { intentFunctionStack.removeLast() }
    }

    private func matchingIntentRule(for funcName: String)
        -> (forbiddenTargetPrefixes: [String], ruleID: String, message: String, fix: String)? {
        for rule in rules {
            guard case let .forbidIntentFunctionVisibleStateMutation(prefixes, forbidden, ruleID, message, fix) = rule else { continue }
            if prefixes.contains(where: { funcName.hasPrefix($0) }) {
                return (forbidden, ruleID, message, fix)
            }
        }
        return nil
    }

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

        if !closureFrames.isEmpty {
            closureFrames[closureFrames.count - 1].calls.append(calleeName)
        }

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
                      isSelfFactoryCall(firstArgument) else {
                    violations.append(Violation(
                        file: filePath,
                        line: location.line,
                        column: location.column,
                        ruleID: ruleID,
                        message: "'\(calleeName)' receives an inline closure or a non-factory expression; only a direct Self factory call is allowed as its first argument. \(message)",
                        fix: fix
                    ))
                    continue
                }

            case let .forbidTapGestureOverControls(forbiddenCallees, ruleID, message, fix):
                guard calleeName == "onTapGesture" else { continue }
                let subtree = Self.outermostChainText(from: node)
                guard let matched = forbiddenCallees.first(where: { subtree.contains($0) }) else { continue }
                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "'.onTapGesture' covers a subtree that renders '\(matched.dropLast())'; the container tap fires on the same touch as that control. \(message)",
                    fix: fix
                ))

            default:
                continue
            }
        }

        return .visitChildren
    }

    private static func outermostChainText(from node: FunctionCallExprSyntax) -> String {
        var current: Syntax = Syntax(node)
        while let parent = current.parent,
              parent.is(ExprSyntax.self) || parent.is(FunctionCallExprSyntax.self) {
            current = parent
        }
        return current.trimmedDescription
    }

    private func isSelfFactoryCall(_ expression: ExprSyntax) -> Bool {
        guard let factoryCall = expression.as(FunctionCallExprSyntax.self),
              let memberAccess = factoryCall.calledExpression.as(MemberAccessExprSyntax.self),
              let base = memberAccess.base?.as(DeclReferenceExprSyntax.self) else {
            return false
        }
        return base.baseName.text == "Self"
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

    // =========================================================================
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

    // =========================================================================
    // MARK: - Type-cast expressions
    //
    // Handles rules: forbidTypeDowncast
    //
    // Detects protocol-to-concrete downcast patterns (`as?` and `as!`):
    //   todoRepo as? TodoRepository    ← AsExprSyntax with questionOrExclamationMark = "?"
    //
    // AST for `x as? TodoRepository`:
    //   AsExprSyntax
    //     questionOrExclamationMark: "?"
    //     type: IdentifierTypeSyntax(name: "TodoRepository")
    // =========================================================================

    override func visit(_ node: AsExprSyntax) -> SyntaxVisitorContinueKind {
        // Plain `as` conversions are allowed; `as?` and `as!` downcasts are not.
        guard let operatorToken = node.questionOrExclamationMark,
              operatorToken.text == "?" || operatorToken.text == "!" else {
            return .visitChildren
        }

        recordDowncastViolation(
            operatorText: "as\(operatorToken.text)",
            targetName: node.type.trimmedDescription,
            at: node
        )
        return .visitChildren
    }

    override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind {
        closureFrames.append((calls: [], assigns: [], position: node.positionAfterSkippingLeadingTrivia))
        return .visitChildren
    }

    override func visitPost(_ node: ClosureExprSyntax) {
        guard !closureFrames.isEmpty else { return }
        let frame = closureFrames.removeLast()
        let asksForConfirmation = frame.calls.contains {
            $0.hasSuffix("Confirmation") && !$0.lowercased().hasPrefix("cancel")
        }
        if asksForConfirmation {
            for rule in rules {
                guard case let .forbidConfirmationClosureSideEffects(suffix, forbidden, ruleID, message, fix) = rule else { continue }
                let sideEffect = frame.calls.first {
                    !$0.hasSuffix(suffix) && forbidden.contains { $0.lowercased() == $0 && $0.isEmpty }
                }
                let matchedCall = frame.calls.first { call in
                    !call.hasSuffix(suffix)
                        && forbidden.contains { call.lowercased().contains($0.lowercased()) }
                }
                let matchedAssign = frame.assigns.first { target in
                    let root = target.split(separator: ".").first.map(String.init) ?? target
                    return root.hasPrefix("expanded") || root.hasPrefix("todos") || root.hasPrefix("selected")
                }
                _ = sideEffect
                guard let offender = matchedCall ?? matchedAssign else { continue }
                let location = node.startLocation(converter: converter)
                violations.append(Violation(
                    file: filePath,
                    line: location.line,
                    column: location.column,
                    ruleID: ruleID,
                    message: "this closure asks for a confirmation and also changes visible state ('\(offender)'), so the screen changes before the user answers. \(message)",
                    fix: fix
                ))
            }
        }
        if !closureFrames.isEmpty {
            closureFrames[closureFrames.count - 1].calls.append(contentsOf: frame.calls)
            closureFrames[closureFrames.count - 1].assigns.append(contentsOf: frame.assigns)
        }
    }

    // The parser keeps `value as? Type` as an unresolved sequence element pair:
    //   SequenceExprSyntax -> UnresolvedAsExprSyntax('as?'), TypeExprSyntax(Type)
    // AsExprSyntax only appears after semantic folding, which the parser never runs.
    override func visit(_ node: SequenceExprSyntax) -> SyntaxVisitorContinueKind {
        checkIntentAssignment(in: node)
        let elements = Array(node.elements)
        for (index, element) in elements.enumerated() {
            guard let unresolved = element.as(UnresolvedAsExprSyntax.self),
                  let operatorToken = unresolved.questionOrExclamationMark,
                  operatorToken.text == "?" || operatorToken.text == "!",
                  index + 1 < elements.count,
                  let typeExpression = elements[index + 1].as(TypeExprSyntax.self) else {
                continue
            }

            recordDowncastViolation(
                operatorText: "as\(operatorToken.text)",
                targetName: typeExpression.type.trimmedDescription,
                at: unresolved
            )
        }

        return .visitChildren
    }

    private func checkIntentAssignment(in node: SequenceExprSyntax) {
        let elements = Array(node.elements)
        guard elements.count >= 3,
              elements[1].is(AssignmentExprSyntax.self) else { return }
        let target = elements[0].trimmedDescription
        if !closureFrames.isEmpty { closureFrames[closureFrames.count - 1].assigns.append(target) }
        guard let intent = intentFunctionStack.last ?? nil else { return }
        let root = target.split(separator: ".").first.map(String.init) ?? target
        guard intent.forbiddenTargetPrefixes.contains(where: { root.hasPrefix($0) }) else { return }
        let location = node.startLocation(converter: converter)
        violations.append(Violation(
            file: filePath,
            line: location.line,
            column: location.column,
            ruleID: intent.ruleID,
            message: "this function asks the user to confirm something but assigns '\(root)', so the screen changes before the user acted. \(intent.message)",
            fix: intent.fix
        ))
    }

    private func recordDowncastViolation(
        operatorText: String,
        targetName: String,
        at node: some SyntaxProtocol
    ) {
        let location = node.startLocation(converter: converter)

        for rule in rules {
            guard case let .forbidTypeDowncast(typePattern, ruleID, message, fix) = rule else { continue }
            guard targetName.hasSuffix(typePattern) else { continue }

            violations.append(Violation(
                file: filePath,
                line: location.line,
                column: location.column,
                ruleID: ruleID,
                message: "'\(operatorText) \(targetName)' is a forbidden downcast. \(message)",
                fix: fix
            ))
        }
    }
}
