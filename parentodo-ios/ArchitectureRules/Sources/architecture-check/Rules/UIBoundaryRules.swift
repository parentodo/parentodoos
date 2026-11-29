import SwiftSyntax

// UI boundary rules: names that only the engine (Models/, Store/, Repositories/) may use.
// Each predicate reports one site per matching syntax node; the layer table in
// LayerConfig+UI.swift says which paths may keep them.
enum UIBoundaryRules {
    /// A type name in a type position: `let x: [GuideItem]`, `as? GuideItem`, `Models.GuideItem`.
    static func checkTypeName(_ name: TokenSyntax, at node: some SyntaxProtocol, context: TraversalContext) {
        checkTypeReference(bare(name.text), at: node, context: context)
    }

    /// An identifier in an expression: `GuideLoader()`, `ScheduleResolver.resolve(...)`, `store.todoRepo`, `familyRepository.x()`.
    /// Binding names, argument labels and parameter names are tokens, not DeclReferenceExprSyntax, so they never reach here.
    static func checkReference(_ node: DeclReferenceExprSyntax, context: TraversalContext) {
        let name = bare(node.baseName.text)
        checkTypeReference(name, at: node, context: context)
        let unwrapped = withoutWrapperPrefix(name)

        for rule in context.rules {
            guard case let .forbidIdentifier(names, allowedPathPrefixes, text) = rule,
                  names.contains(unwrapped),
                  !isAllowed(allowedPathPrefixes, context: context) else { continue }
            context.record(text, subject: "'\(name)'", at: node)
        }
        checkMemberOnCallResult(node, name: unwrapped, context: context)
    }

    /// `$selectedGuides` (projected value) and `_selectedGuides` (storage of a property wrapper) are the wrapped name.
    private static func withoutWrapperPrefix(_ name: String) -> String {
        guard name.count > 1, name.hasPrefix("$") || name.hasPrefix("_") else { return name }
        return String(name.dropFirst())
    }

    private static func checkMemberOnCallResult(_ node: DeclReferenceExprSyntax, name: String, context: TraversalContext) {
        guard let access = node.parent?.as(MemberAccessExprSyntax.self), access.declName.id == node.id,
              var base = access.base else { return }
        while let tuple = base.as(TupleExprSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first {
            base = only.expression
        }
        guard let call = base.as(FunctionCallExprSyntax.self), let calleeName = CallShapeRules.calleeName(of: call) else { return }
        let callee = labeledCallName(of: call, calleeName: calleeName)

        for rule in context.rules {
            guard case let .forbidMemberOnCallResult(calleeType, member, allowedPathPrefixes, text) = rule,
                  callee == calleeType, name == member,
                  !isAllowed(allowedPathPrefixes, context: context) else { continue }
            context.record(text, subject: "'\(callee)(...).\(member)'", at: node)
        }
    }

    /// The name a call is judged by: `Date.init(...)` is a call of `Date`. A bare `.init(...)` keeps its name, since its type is not known here.
    static func labeledCallName(of node: FunctionCallExprSyntax, calleeName: String) -> String {
        let name = bare(calleeName)
        guard name == "init", let access = node.calledExpression.as(MemberAccessExprSyntax.self), let base = access.base else { return name }
        if let reference = base.as(DeclReferenceExprSyntax.self) { return bare(reference.baseName.text) }
        if let member = base.as(MemberAccessExprSyntax.self) { return bare(member.declName.baseName.text) }
        return name
    }

    static func checkCall(_ node: FunctionCallExprSyntax, calleeName: String, context: TraversalContext) {
        let firstLabel = node.arguments.lazy.compactMap { $0.label?.text }.first
        let callee = labeledCallName(of: node, calleeName: calleeName)

        for rule in context.rules {
            guard case let .forbidLabeledCall(name, argumentLabel, allowedPathPrefixes, text) = rule,
                  callee == name,
                  argumentLabel == nil || argumentLabel == firstLabel,
                  !isAllowed(allowedPathPrefixes, context: context) else { continue }
            let shape = argumentLabel.map { "\(name)(\($0): ...)" } ?? "\(name)(...)"
            context.record(text, subject: "'\(shape)'", at: node)
        }
    }

    static func checkExtension(_ node: ExtensionDeclSyntax, context: TraversalContext) {
        let extended = node.extendedType.trimmedDescription
        let extendedName = nominalNames(of: node.extendedType)
        let whereNames = node.genericWhereClause.map(typeNames(in:)) ?? []

        for rule in context.rules {
            guard case let .forbidExtension(typeName, allowedPathPrefixes, text) = rule,
                  extendedName.contains(typeName) || whereNames.contains(typeName),
                  !isAllowed(allowedPathPrefixes, context: context) else { continue }
            let shown = node.genericWhereClause.map { "\(extended) \($0.trimmedDescription)" } ?? extended
            context.record(text, subject: "'extension \(shown)'", at: node)
        }
        checkViewDeclaration(
            kind: "extension", name: extended, inheritance: node.inheritanceClause, at: node, context: context
        )

        let headerNames = typeNames(in: node.extendedType)
            .union(node.inheritanceClause.map(typeNames(in:)) ?? [])
            .union(whereNames)
        let extendsAdoptedProtocol = !node.memberBlock.members.isEmpty
            && nominalNames(of: node.extendedType).contains(where: context.uiTypes.adoptedProtocols.contains)

        for rule in context.rules {
            guard case let .forbidUITypeOutsideUI(enginePaths, suffixes, _, _, _, assemblyFiles, text) = rule,
                  isAllowed(enginePaths, context: context) else { continue }
            let names = uiTypeNames(assemblyFiles: assemblyFiles, context: context)
            if headerNames.contains(where: { isUIType($0, suffixes: suffixes, among: names) }) {
                context.record(text, subject: "'extension \(extended)'", at: node)
            } else if extendsAdoptedProtocol {
                context.record(text, subject: "'extension \(extended)' of a protocol that a UI type adopts", at: node)
            }
        }
    }

    /// A struct, class, enum, actor, protocol or typealias that is a UI type, in a file on an engine path. A nested type is
    /// judged by its own name and what it is built on: its bare name says nothing about the unrelated types that share it.
    static func checkTypeDeclaration(kind: String, name: String, at node: some SyntaxProtocol, context: TraversalContext) {
        let declared = bare(name)
        let nested = isNested(node)

        for rule in context.rules {
            guard case let .forbidUITypeOutsideUI(enginePaths, suffixes, _, _, _, assemblyFiles, text) = rule,
                  isAllowed(enginePaths, context: context) else { continue }
            let names = uiTypeNames(assemblyFiles: assemblyFiles, context: context)
            let isUI = nested
                ? suffixes.contains(where: declared.hasSuffix)
                    || references(of: node).contains { isUIType($0, suffixes: suffixes, among: names) }
                : isUIType(declared, suffixes: suffixes, among: names)
            if isUI { context.record(text, subject: "'\(kind) \(declared)'", at: node) }
        }
    }

    private static func isNested(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            if parent.is(StructDeclSyntax.self) || parent.is(ClassDeclSyntax.self) || parent.is(EnumDeclSyntax.self)
                || parent.is(ActorDeclSyntax.self) || parent.is(ProtocolDeclSyntax.self) || parent.is(ExtensionDeclSyntax.self) {
                return true
            }
            current = parent.parent
        }
        return false
    }

    /// The type names a declaration is built on: the inheritance clause of a type, the inheritance and `where` clauses of a
    /// protocol, the target of a typealias.
    private static func references(of node: some SyntaxProtocol) -> Set<String> {
        if let node = node.as(StructDeclSyntax.self) { return node.inheritanceClause.map(typeNames(in:)) ?? [] }
        if let node = node.as(ClassDeclSyntax.self) { return node.inheritanceClause.map(typeNames(in:)) ?? [] }
        if let node = node.as(EnumDeclSyntax.self) { return node.inheritanceClause.map(typeNames(in:)) ?? [] }
        if let node = node.as(ActorDeclSyntax.self) { return node.inheritanceClause.map(typeNames(in:)) ?? [] }
        if let node = node.as(ProtocolDeclSyntax.self) {
            return (node.inheritanceClause.map(typeNames(in:)) ?? []).union(node.genericWhereClause.map(typeNames(in:)) ?? [])
        }
        if let node = node.as(TypeAliasDeclSyntax.self) { return typeNames(in: node.initializer.value) }
        return []
    }

    /// The UI types as this file sees them: in an assembly file, the `App` of the @main type does not make a type a UI type.
    private static func uiTypeNames(assemblyFiles: [String], context: TraversalContext) -> Set<String> {
        assemblyFiles.contains(context.relativePath) ? context.uiTypes.namesWithoutApp : context.uiTypes.names
    }

    private static func isUIType(_ name: String, suffixes: [String], among uiTypeNames: Set<String>) -> Bool {
        suffixes.contains(where: name.hasSuffix) || uiTypeNames.contains(name)
    }

    /// The UI types of the whole tree and the protocols that a UI type adopts.
    struct UITypeSets {
        var names: Set<String> = []
        var adoptedProtocols: Set<String> = []
        var namesWithoutApp: Set<String> = []
    }

    /// The conformance of the @main type, which the files named as assembly files may declare and extend.
    private static let appConformance = "App"

    /// A top-level struct, class, enum, actor, protocol or typealias and the type names it is built on. A top-level extension
    /// of a plain type name is one too, built on what its inheritance clause names; it makes no type a UI type by its path.
    struct TypeDeclaration {
        let name: String
        let references: Set<String>
        let inUIPath: Bool
        var isProtocol = false
    }

    /// Every top-level struct, class, enum, actor, protocol, typealias and extension of a plain type name declared in `tree`.
    /// Nested types are left out: they are reached through their outer type, and their bare names collide across unrelated
    /// types (`State`, `Kind`).
    static func typeDeclarations(in tree: SourceFileSyntax, inUIPath: Bool) -> [TypeDeclaration] {
        let collector = DeclaredTypeCollector(viewMode: .sourceAccurate, inUIPath: inUIPath)
        collector.walk(tree)
        return collector.declarations
    }

    /// Whether a file is on a UI path: not an engine path, and, under `appFolder`, only one of `appUIFiles`.
    static func isUIPath(_ path: String, enginePaths: [String], appFolder: String, appUIFiles: [String]) -> Bool {
        guard !matches(path: path, anyOf: enginePaths) else { return false }
        return !path.hasPrefix(appFolder) || appUIFiles.contains(path)
    }

    /// The UI types: names ending in a suffix, the `conformances`, types declared in a UI path, and, until nothing changes,
    /// every declaration built on a UI type (a conformance, a refined protocol, an alias of one, an extension that adds one). A
    /// name declared twice is a UI type if either is. The adopted protocols are the declared protocols that a UI type is built
    /// on, and the protocols those refine.
    static func uiTypes(of declarations: [TypeDeclaration], suffixes: [String], conformances: [String]) -> UITypeSets {
        let names = uiTypeNames(of: declarations, suffixes: suffixes, conformances: conformances)
        let protocols = Set(declarations.filter(\.isProtocol).map(\.name))
        var adopted = declarations
            .filter { isUIType($0.name, suffixes: suffixes, among: names) }
            .reduce(into: Set<String>()) { $0.formUnion($1.references) }
            .intersection(protocols)
        var changed = true
        while changed {
            changed = false
            for declaration in declarations where declaration.isProtocol && adopted.contains(declaration.name) {
                let refined = declaration.references.intersection(protocols).subtracting(adopted)
                if !refined.isEmpty {
                    adopted.formUnion(refined)
                    changed = true
                }
            }
        }
        let withoutApp = uiTypeNames(of: declarations, suffixes: suffixes, conformances: conformances.filter { $0 != appConformance })
        return UITypeSets(names: names, adoptedProtocols: adopted, namesWithoutApp: withoutApp)
    }

    private static func uiTypeNames(of declarations: [TypeDeclaration], suffixes: [String], conformances: [String]) -> Set<String> {
        var names = Set(declarations.filter { $0.inUIPath || suffixes.contains(where: $0.name.hasSuffix) }.map(\.name))
        names.formUnion(conformances)
        var changed = true
        while changed {
            changed = false
            for declaration in declarations where !names.contains(declaration.name) {
                guard declaration.references.contains(where: { isUIType($0, suffixes: suffixes, among: names) }) else { continue }
                names.insert(declaration.name)
                changed = true
            }
        }
        return names
    }

    private final class DeclaredTypeCollector: SyntaxVisitor {
        var declarations: [TypeDeclaration] = []
        private let inUIPath: Bool

        init(viewMode: SyntaxTreeViewMode, inUIPath: Bool) {
            self.inUIPath = inUIPath
            super.init(viewMode: viewMode)
        }

        override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }
        override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }
        override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }
        override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }

        override func visit(_ node: ProtocolDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }
        override func visit(_ node: TypeAliasDeclSyntax) -> SyntaxVisitorContinueKind { add(node.name, node) }

        override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
            if !isNested(node), let named = node.extendedType.as(IdentifierTypeSyntax.self) {
                declarations.append(TypeDeclaration(
                    name: bare(named.name.text), references: node.inheritanceClause.map(typeNames(in:)) ?? [], inUIPath: false
                ))
            }
            return .visitChildren
        }

        private func add(_ name: TokenSyntax, _ node: some SyntaxProtocol) -> SyntaxVisitorContinueKind {
            if !isNested(node) {
                declarations.append(TypeDeclaration(
                    name: bare(name.text), references: references(of: node), inUIPath: inUIPath, isProtocol: node.is(ProtocolDeclSyntax.self)
                ))
            }
            return .visitChildren
        }
    }

    static func checkViewDeclaration(
        kind: String,
        name: String,
        inheritance: InheritanceClauseSyntax?,
        at node: some SyntaxProtocol,
        context: TraversalContext
    ) {
        guard inheritsView(inheritance) else { return }

        UIFollowUpRules.checkViewOutsideViews(kind: kind, name: name, at: node, context: context)
        for rule in context.rules {
            guard case let .forbidViewDeclaration(prefixes, text) = rule, isAllowed(prefixes, context: context) else { continue }
            context.record(text, subject: "'\(kind) \(name): View'", at: node)
        }
    }

    /// A function or property whose type is or contains a View: `func row() -> some View`, `var cell: any View`.
    static func checkViewValue(
        kind: String, name: String, type: TypeSyntax?, at node: some SyntaxProtocol, context: TraversalContext
    ) {
        guard let type, !typeNames(in: type).isDisjoint(with: viewTypeNames),
              !insideViewDeclaration(node) else { return }

        for rule in context.rules {
            guard case let .forbidViewDeclaration(prefixes, text) = rule, isAllowed(prefixes, context: context) else { continue }
            context.record(text, subject: "'\(kind) \(name)' of type '\(type.trimmedDescription)'", at: node)
        }
    }

    static func checkTypeAlias(_ node: TypeAliasDeclSyntax, context: TraversalContext) {
        let targets = nominalNames(of: node.initializer.value) + typeNames(in: node.initializer.value).sorted()

        for rule in context.rules {
            guard case let .forbidTypeAlias(targetNames, text) = rule,
                  let hit = targets.first(where: { target in targetNames.contains { matches(target, pattern: $0) } })
            else { continue }
            context.record(text, subject: "'typealias \(node.name.text) = \(hit)'", at: node)
        }
    }

    /// `protocol MyView: View {}` and `protocol MyView where Self: View {}`.
    static func checkProtocol(_ node: ProtocolDeclSyntax, context: TraversalContext) {
        let refines = inheritsView(node.inheritanceClause)
            || !(node.genericWhereClause.map(typeNames(in:)) ?? []).isDisjoint(with: ["View"])
        guard refines else { return }

        for rule in context.rules {
            guard case let .forbidViewRefiningProtocol(text) = rule else { continue }
            context.record(text, subject: "'protocol \(node.name.text)'", at: node)
        }
    }

    private static let viewTypeNames: Set<String> = ["View", "AnyView"]

    private static func inheritsView(_ inheritance: InheritanceClauseSyntax?) -> Bool {
        inheritance?.inheritedTypes.contains { !typeNames(in: $0.type).isDisjoint(with: ["View"]) } ?? false
    }

    /// A member of a struct, class, enum, actor or extension that is already reported as a View is not a second site.
    private static func insideViewDeclaration(_ node: some SyntaxProtocol) -> Bool {
        var current = node.parent
        while let parent = current {
            let inheritance = parent.as(StructDeclSyntax.self)?.inheritanceClause
                ?? parent.as(ClassDeclSyntax.self)?.inheritanceClause
                ?? parent.as(EnumDeclSyntax.self)?.inheritanceClause
                ?? parent.as(ActorDeclSyntax.self)?.inheritanceClause
                ?? parent.as(ExtensionDeclSyntax.self)?.inheritanceClause
            if inheritsView(inheritance) { return true }
            current = parent.parent
        }
        return false
    }

    /// The names a type is spelled with: the last dotted component, with generic arguments, `?`, `!`, attributes and
    /// `some`/`any` looked through, one name per member of a composition (`A & B`).
    private static func nominalNames(of type: TypeSyntax) -> [String] {
        if let named = type.as(IdentifierTypeSyntax.self) { return [bare(named.name.text)] }
        if let member = type.as(MemberTypeSyntax.self) { return [bare(member.name.text)] }
        if let optional = type.as(OptionalTypeSyntax.self) { return nominalNames(of: optional.wrappedType) }
        if let optional = type.as(ImplicitlyUnwrappedOptionalTypeSyntax.self) { return nominalNames(of: optional.wrappedType) }
        if let attributed = type.as(AttributedTypeSyntax.self) { return nominalNames(of: attributed.baseType) }
        if let opaque = type.as(SomeOrAnyTypeSyntax.self) { return nominalNames(of: opaque.constraint) }
        if let composition = type.as(CompositionTypeSyntax.self) { return composition.elements.flatMap { nominalNames(of: $0.type) } }
        if let tuple = type.as(TupleTypeSyntax.self), tuple.elements.count == 1, let only = tuple.elements.first, only.firstName == nil {
            return nominalNames(of: only.type)
        }
        return []
    }

    /// Every type name written anywhere inside `node`, generic arguments and where clauses included.
    private static func typeNames(in node: some SyntaxProtocol) -> Set<String> {
        let collector = TypeNameCollector(viewMode: .sourceAccurate)
        collector.walk(node)
        return collector.names
    }

    private final class TypeNameCollector: SyntaxVisitor {
        var names: Set<String> = []

        override func visit(_ node: IdentifierTypeSyntax) -> SyntaxVisitorContinueKind {
            names.insert(bare(node.name.text))
            return .visitChildren
        }

        override func visit(_ node: MemberTypeSyntax) -> SyntaxVisitorContinueKind {
            names.insert(bare(node.name.text))
            return .visitChildren
        }
    }

    private static func checkTypeReference(_ name: String, at node: some SyntaxProtocol, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidTypeReference(typeNames, allowedPathPrefixes, text) = rule,
                  typeNames.contains(where: { matches(name, pattern: $0) }),
                  !isAllowed(allowedPathPrefixes, context: context) else { continue }
            context.record(text, subject: "'\(name)'", at: node)
        }
    }

    /// A trailing "*" matches by prefix; anything else must match exactly.
    private static func matches(_ name: String, pattern: String) -> Bool {
        pattern.hasSuffix("*") ? name.hasPrefix(String(pattern.dropLast())) : name == pattern
    }

    static func bare(_ text: String) -> String { text.count > 2 && text.hasPrefix("`") && text.hasSuffix("`") ? String(text.dropFirst().dropLast()) : text }

    private static func isAllowed(_ paths: [String], context: TraversalContext) -> Bool {
        matches(path: context.relativePath, anyOf: paths)
    }

    /// An entry ending in ".swift" names one file; any other entry is a prefix, so `Store/` covers the folder and
    /// `App/RescheduleCoordinator+` covers the files named after it.
    static func matches(path: String, anyOf entries: [String]) -> Bool {
        entries.contains { $0.hasSuffix(".swift") ? path == $0 : path.hasPrefix($0) }
    }
}
