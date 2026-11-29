import Foundation
import SwiftSyntax

// Follow-up UI rules from the S3b-2a review: Services built in the UI, error text in other forms, a View outside Views/,
// and an error that nobody sees. The layer table in LayerConfig+UIFollowUp.swift says which paths each rule covers.
enum UIFollowUpRules {
    // MARK: Service construction

    /// A call whose callee is a type name ending in a suffix: `FamilyOnboardingService(repository: r)`, `FooService.init()`.
    static func checkConstruction(_ node: FunctionCallExprSyntax, calleeName: String, context: TraversalContext) {
        let callee = UIBoundaryRules.labeledCallName(of: node, calleeName: calleeName)
        guard callee.first?.isUppercase == true else { return }

        for rule in context.rules {
            guard case let .forbidConstructionBySuffix(suffix, allowedPathPrefixes, text) = rule,
                  callee.hasSuffix(suffix),
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: allowedPathPrefixes) else { continue }
            context.record(text, subject: "'\(callee)(...)'", at: node)
        }
    }

    // MARK: Raw error forms

    private static let errorTextMembers: Set<String> = [
        "localizedFailureReason", "localizedRecoverySuggestion", "failureReason", "recoverySuggestion", "debugDescription",
    ]

    /// `error`, `err` and any name ending in `Error`.
    static func isErrorName(_ name: String) -> Bool {
        name == "error" || name == "err" || name.hasSuffix("Error")
    }

    /// The name of an expression that is an error, looking through parentheses, `as`, `!` and `?`: an error-named identifier or
    /// member, or an identifier that a catch clause, a failure pattern or an error annotation binds in an enclosing function or closure.
    static func errorName(of expression: ExprSyntax, context: TraversalContext) -> String? {
        if let reference = expression.as(DeclReferenceExprSyntax.self) {
            let name = UIBoundaryRules.bare(reference.baseName.text)
            return isErrorName(name) || errorBindings(around: reference, context: context).contains(name) ? name : nil
        }
        if let access = expression.as(MemberAccessExprSyntax.self) { return named(access.declName.baseName.text) }
        if let inner = unwrapped(expression) { return errorName(of: inner, context: context) }
        return nil
    }

    /// The operand of a parenthesis, an `as` cast, `!` or `?`.
    private static func unwrapped(_ expression: ExprSyntax) -> ExprSyntax? {
        if let tuple = expression.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.label == nil {
            return only.expression
        }
        if let cast = expression.as(AsExprSyntax.self) { return cast.expression }
        if let unwrap = expression.as(ForceUnwrapExprSyntax.self) { return unwrap.expression }
        if let chain = expression.as(OptionalChainingExprSyntax.self) { return chain.expression }
        if let sequence = expression.as(SequenceExprSyntax.self) {
            let items = Array(sequence.elements)
            if items.count == 3, items[1].is(UnresolvedAsExprSyntax.self) { return items[0] }
        }
        return nil
    }

    private static func named(_ text: String) -> String? {
        let name = UIBoundaryRules.bare(text)
        return isErrorName(name) ? name : nil
    }

    // MARK: Errors recognized by what binds them

    private static let errorTypeNames: Set<String> = ["Error", "NSError", "LocalizedError"]

    /// `Error`, `any Error`, `some Error`, `NSError` or `LocalizedError`, optional or not, qualified or not, alone or in a composition.
    static func isErrorType(_ type: TypeSyntax) -> Bool {
        if let named = type.as(IdentifierTypeSyntax.self) { return errorTypeNames.contains(UIBoundaryRules.bare(named.name.text)) }
        if let member = type.as(MemberTypeSyntax.self) { return errorTypeNames.contains(UIBoundaryRules.bare(member.name.text)) }
        if let optional = type.as(OptionalTypeSyntax.self) { return isErrorType(optional.wrappedType) }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return isErrorType(optional.wrappedType) }
        if let attributed = type.as(AttributedTypeSyntax.self) { return isErrorType(attributed.baseType) }
        if let opaque = type.as(SomeOrAnyTypeSyntax.self) { return isErrorType(opaque.constraint) }
        if let composition = type.as(CompositionTypeSyntax.self) { return composition.elements.contains { isErrorType($0.type) } }
        if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.firstName == nil {
            return isErrorType(only.type)
        }
        return false
    }

    /// The names bound to an error in every function, initializer, closure and accessor around `node`.
    private static func errorBindings(around node: some SyntaxProtocol, context: TraversalContext) -> Set<String> {
        var names = Set<String>()
        var current = node.parent
        while let parent = current {
            if parent.is(FunctionDeclSyntax.self) || parent.is(InitializerDeclSyntax.self) || parent.is(ClosureExprSyntax.self)
                || parent.is(AccessorBlockSyntax.self) || parent.is(SubscriptDeclSyntax.self) {
                if let cached = context.errorBindings[parent.id] {
                    names.formUnion(cached)
                } else {
                    let collector = ErrorBindingCollector(viewMode: .sourceAccurate)
                    collector.walk(parent)
                    context.errorBindings[parent.id] = collector.names
                    names.formUnion(collector.names)
                }
            }
            current = parent.parent
        }
        return names
    }

    /// The names a scope binds to an error: a parameter or a variable annotated with an error type, a catch clause that binds
    /// the caught error (`catch let e`, `catch let e as X`), and the payload of a `.failure` pattern.
    private final class ErrorBindingCollector: SyntaxVisitor {
        var names = Set<String>()

        override func visit(_ node: FunctionParameterSyntax) -> SyntaxVisitorContinueKind {
            if isErrorType(node.type) { insert((node.secondName ?? node.firstName).text) }
            return .visitChildren
        }

        override func visit(_ node: ClosureParameterSyntax) -> SyntaxVisitorContinueKind {
            if let type = node.type, isErrorType(type) { insert((node.secondName ?? node.firstName).text) }
            return .visitChildren
        }

        override func visit(_ node: PatternBindingSyntax) -> SyntaxVisitorContinueKind {
            if let type = node.typeAnnotation?.type, isErrorType(type), let identifier = node.pattern.as(IdentifierPatternSyntax.self) {
                insert(identifier.identifier.text)
            }
            return .visitChildren
        }

        override func visit(_ node: CatchItemSyntax) -> SyntaxVisitorContinueKind {
            if let pattern = node.pattern, let name = caughtName(in: pattern) { insert(name) }
            return .visitChildren
        }

        override func visit(_ node: FunctionCallExprSyntax) -> SyntaxVisitorContinueKind {
            guard inPattern(node), let callee = node.calledExpression.as(MemberAccessExprSyntax.self),
                  callee.declName.baseName.text == "failure" else { return .visitChildren }
            let finder = PayloadNameFinder(viewMode: .sourceAccurate)
            for argument in node.arguments { finder.walk(argument) }
            finder.names.forEach(insert)
            return .visitChildren
        }

        private func insert(_ name: String) {
            let name = UIBoundaryRules.bare(name)
            if name != "_" { names.insert(name) }
        }

        /// `let e`, `let e as X`, `var e`: the whole caught error is bound to `e`. A pattern that matches a case and binds its
        /// payload (`Failure.bad(let payload)`) does not bind the error.
        private func caughtName(in pattern: PatternSyntax) -> String? {
            let text = pattern.trimmedDescription
            guard let keyword = ["let ", "var "].first(where: text.hasPrefix) else { return nil }
            let rest = text.dropFirst(keyword.count)
            let name = rest.components(separatedBy: " as ")[0].trimmingCharacters(in: .whitespaces)
            guard let first = name.first, first.isLetter || first == "_" || first == "`",
                  name.allSatisfy({ $0.isLetter || $0.isNumber || $0 == "_" || $0 == "`" }) else { return nil }
            return name
        }

        /// Whether the node sits in a pattern of `if case`, `guard case`, `switch` or `catch`, not in an expression that builds a Result.
        private func inPattern(_ node: some SyntaxProtocol) -> Bool {
            var current = node.parent
            while let parent = current {
                if parent.is(MatchingPatternConditionSyntax.self) || parent.is(SwitchCaseItemSyntax.self)
                    || parent.is(CatchItemSyntax.self) || parent.is(ForStmtSyntax.self) { return true }
                if parent.is(CodeBlockItemSyntax.self) || parent.is(MemberBlockItemSyntax.self) { return false }
                current = parent.parent
            }
            return false
        }
    }

    /// The identifiers inside the arguments of a `.failure(...)` pattern: `let failure`, or `failure` under an outer `let`.
    private final class PayloadNameFinder: SyntaxVisitor {
        var names: [String] = []

        override func visit(_ node: IdentifierPatternSyntax) -> SyntaxVisitorContinueKind {
            names.append(node.identifier.text)
            return .visitChildren
        }

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if node.parent?.is(MemberAccessExprSyntax.self) != true { names.append(node.baseName.text) }
            return .visitChildren
        }
    }

    private static func rawErrorFormsApply(_ rule: LayerRule, context: TraversalContext) -> RuleText? {
        guard case let .forbidRawErrorForms(enginePaths, text) = rule,
              !UIBoundaryRules.matches(path: context.relativePath, anyOf: enginePaths) else { return nil }
        return text
    }

    /// `"\(error)"`.
    static func checkInterpolation(_ node: ExpressionSegmentSyntax, context: TraversalContext) {
        for rule in context.rules {
            guard let text = rawErrorFormsApply(rule, context: context) else { continue }
            for element in node.expressions {
                guard let name = errorName(of: element.expression, context: context) else { continue }
                context.record(text, subject: "interpolates the error '\(name)'", at: element)
            }
        }
    }

    /// `String(describing: error)` and `String(reflecting: error)`.
    static func checkStringOfError(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard let callee = node.calledExpression.as(DeclReferenceExprSyntax.self), callee.baseName.text == "String",
              let first = node.arguments.first, let label = first.label?.text, label == "describing" || label == "reflecting",
              let name = errorName(of: first.expression, context: context) else { return }

        for rule in context.rules {
            guard let text = rawErrorFormsApply(rule, context: context) else { continue }
            context.record(text, subject: "'String(\(label): \(name))'", at: node)
        }
    }

    /// `error.localizedFailureReason` and the other members that carry system text.
    static func checkErrorTextMember(_ node: MemberAccessExprSyntax, context: TraversalContext) {
        let member = node.declName.baseName.text
        guard errorTextMembers.contains(member), let base = node.base, let name = errorName(of: base, context: context) else { return }

        for rule in context.rules {
            guard let text = rawErrorFormsApply(rule, context: context) else { continue }
            context.record(text, subject: "'\(name).\(member)'", at: node)
        }
    }

    /// An extension of `Error`, `LocalizedError`, `NSError` or `CustomNSError` (or of anything `where Self: Error`) with a member that reads `localizedDescription`.
    static func checkErrorExtension(_ node: ExtensionDeclSyntax, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidErrorExtensionLaundering(allowedPathPrefixes, text) = rule,
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: allowedPathPrefixes),
                  extendsError(node) else { continue }
            let finder = LocalizedDescriptionFinder(viewMode: .sourceAccurate)
            finder.walk(node.memberBlock)
            for reference in finder.references {
                context.record(text, subject: "'extension \(node.extendedType.trimmedDescription)' reads 'localizedDescription'", at: reference)
            }
        }
    }

    private static let errorProtocols: Set<String> = ["Error", "LocalizedError", "NSError", "CustomNSError"]

    private static func extendsError(_ node: ExtensionDeclSyntax) -> Bool {
        if let last = lastName(of: node.extendedType), errorProtocols.contains(last) { return true }
        guard let clause = node.genericWhereClause else { return false }
        return clause.requirements.contains { requirement in
            guard case let .conformanceRequirement(conformance) = requirement.requirement,
                  let right = lastName(of: conformance.rightType) else { return false }
            return errorProtocols.contains(right)
        }
    }

    private static func lastName(of type: TypeSyntax) -> String? {
        if let named = type.as(IdentifierTypeSyntax.self) { return UIBoundaryRules.bare(named.name.text) }
        if let member = type.as(MemberTypeSyntax.self) { return UIBoundaryRules.bare(member.name.text) }
        return nil
    }

    /// A function or initializer with a parameter typed as an error that reads that parameter's `localizedDescription`.
    static func checkErrorParameterReads(
        parameters: FunctionParameterClauseSyntax, body: CodeBlockSyntax?, context: TraversalContext
    ) {
        guard let body else { return }
        let errorParameters = Set(parameters.parameters.filter { isErrorType($0.type) }.map { UIBoundaryRules.bare(($0.secondName ?? $0.firstName).text) })
        guard !errorParameters.isEmpty else { return }

        for rule in context.rules {
            guard case let .forbidErrorParameterLaundering(enginePaths, allowedPathPrefixes, text) = rule,
                  UIBoundaryRules.matches(path: context.relativePath, anyOf: enginePaths),
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: allowedPathPrefixes) else { continue }
            let finder = ParameterReadFinder(viewMode: .sourceAccurate, parameters: errorParameters)
            finder.walk(body)
            for (access, name) in finder.reads {
                context.record(text, subject: "'\(name).localizedDescription' of the error parameter '\(name)'", at: access)
            }
        }
    }

    private final class ParameterReadFinder: SyntaxVisitor {
        private let parameters: Set<String>
        var reads: [(MemberAccessExprSyntax, String)] = []

        init(viewMode: SyntaxTreeViewMode, parameters: Set<String>) {
            self.parameters = parameters
            super.init(viewMode: viewMode)
        }

        override func visit(_ node: MemberAccessExprSyntax) -> SyntaxVisitorContinueKind {
            if node.declName.baseName.text == "localizedDescription", let base = node.base, let name = subject(of: base) { reads.append((node, name)) }
            return .visitChildren
        }

        private func subject(of expression: ExprSyntax) -> String? {
            if let reference = expression.as(DeclReferenceExprSyntax.self) {
                let name = UIBoundaryRules.bare(reference.baseName.text)
                return parameters.contains(name) ? name : nil
            }
            return unwrapped(expression).flatMap(subject(of:))
        }
    }

    private final class LocalizedDescriptionFinder: SyntaxVisitor {
        var references: [DeclReferenceExprSyntax] = []

        override func visit(_ node: DeclReferenceExprSyntax) -> SyntaxVisitorContinueKind {
            if node.baseName.text == "localizedDescription" { references.append(node) }
            return .visitChildren
        }
    }

    // MARK: A View outside Views/

    static func checkViewOutsideViews(kind: String, name: String, at node: some SyntaxProtocol, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidViewOutsideViews(allowedPathPrefixes, exceptions, text) = rule,
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: allowedPathPrefixes),
                  !exceptions.contains(where: { $0.file == context.relativePath }) else { continue }
            context.record(text, subject: "'\(kind) \(name): View'", at: node)
        }
    }

    // MARK: An error that nobody sees

    static func checkCatch(_ node: CatchClauseSyntax, context: TraversalContext) {
        guard node.body.statements.isEmpty else { return }

        for rule in context.rules {
            guard case let .forbidSwallowedError(enginePaths, emptyCatch, _) = rule,
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: enginePaths) else { continue }
            context.record(emptyCatch, subject: "'catch' with no statements", at: node)
        }
    }

    /// `Task { try await work() }`: the closure of a Task whose `try` sits outside every do/catch of that closure.
    static func checkTask(_ node: FunctionCallExprSyntax, context: TraversalContext) {
        guard isTaskCallee(node.calledExpression), let closure = taskClosure(of: node) else { return }
        let finder = UncaughtTryFinder(viewMode: .sourceAccurate)
        finder.walk(closure.statements)
        guard let site = finder.first else { return }

        for rule in context.rules {
            guard case let .forbidSwallowedError(enginePaths, _, uncaughtTry) = rule,
                  !UIBoundaryRules.matches(path: context.relativePath, anyOf: enginePaths) else { continue }
            context.record(uncaughtTry, subject: "'Task' has '\(site.trimmedDescription)' outside a do/catch", at: node)
        }
    }

    private static func isTaskCallee(_ expression: ExprSyntax) -> Bool {
        if let specialized = expression.as(GenericSpecializationExprSyntax.self) { return isTaskCallee(specialized.expression) }
        if let reference = expression.as(DeclReferenceExprSyntax.self) { return UIBoundaryRules.bare(reference.baseName.text) == "Task" }
        if let access = expression.as(MemberAccessExprSyntax.self), access.declName.baseName.text == "init", let base = access.base {
            return isTaskCallee(base)
        }
        return false
    }

    private static func taskClosure(of node: FunctionCallExprSyntax) -> ClosureExprSyntax? {
        node.trailingClosure ?? node.arguments.lazy.compactMap { $0.expression.as(ClosureExprSyntax.self) }.first
    }

    /// The first `try` (or `for try`) that can throw out of the closure: not `try?` or `try!`, not in the body of a `do`
    /// that has a catch clause, not in a nested closure or function.
    private final class UncaughtTryFinder: SyntaxVisitor {
        private(set) var first: Syntax?
        private var covered = 0

        override func visit(_ node: TryExprSyntax) -> SyntaxVisitorContinueKind {
            if first == nil, covered == 0, node.questionOrExclamationMark == nil { first = Syntax(node.tryKeyword) }
            return .visitChildren
        }

        override func visit(_ node: ForStmtSyntax) -> SyntaxVisitorContinueKind {
            if first == nil, covered == 0, let keyword = node.tryKeyword { first = Syntax(keyword) }
            return .visitChildren
        }

        override func visit(_ node: DoStmtSyntax) -> SyntaxVisitorContinueKind {
            let catches = !node.catchClauses.isEmpty
            if catches { covered += 1 }
            walk(node.body)
            if catches { covered -= 1 }
            for clause in node.catchClauses { walk(clause) }
            return .skipChildren
        }

        override func visit(_ node: ClosureExprSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
        override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind { .skipChildren }
    }
}
