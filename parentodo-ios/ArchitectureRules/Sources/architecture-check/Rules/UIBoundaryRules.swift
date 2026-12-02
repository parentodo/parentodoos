import SwiftSyntax

// Rules that keep Guide state, repository access, date and domain calculation, and
// FamilyDataStore extensions out of the UI layer. An allow list names the paths that
// may keep the code (Models, Store, Repositories, a few App files).
enum UIBoundaryRules {
    /// `.forbidTypeReference` — a type name in a type position, a call's base, or an
    /// expression's base. A pattern ending in `*` matches a name prefix.
    static func checkTypeReference(_ name: String, at node: some SyntaxProtocol, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidTypeReference(typeNames, allowedPathPrefixes, text) = rule,
                  matches(name, patterns: typeNames),
                  !isAllowed(allowedPathPrefixes, context) else { continue }
            context.record(text, subject: "references '\(name)'", at: node)
        }
    }

    /// `.forbidIdentifier` — an identifier as an expression base or as a member name.
    /// `MemberAccessExprSyntax.declName` is a `DeclReferenceExprSyntax`, so the visitor's
    /// declaration-reference pass already sees both sides of `store.todoRepo`; checking the
    /// member access node too would count one site twice.
    static func checkIdentifier(_ name: String, at node: some SyntaxProtocol, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidIdentifier(names, allowedPathPrefixes, text) = rule,
                  names.contains(name),
                  !isAllowed(allowedPathPrefixes, context) else { continue }
            context.record(text, subject: "references '\(name)'", at: node)
        }
    }

    /// `.forbidLabeledCall` — the callee name plus the first argument's label. A call
    /// whose first argument is unlabelled is compared by its second argument's label
    /// (`component(.year, from:)`).
    static func checkLabeledCall(_ node: FunctionCallExprSyntax, calleeName: String, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidLabeledCall(name, firstArgumentLabel, allowedPathPrefixes, text) = rule,
                  calleeName == name,
                  !isAllowed(allowedPathPrefixes, context) else { continue }
            if let firstArgumentLabel {
                guard argumentLabel(of: node) == firstArgumentLabel else { continue }
            }
            context.record(text, subject: "calls '\(calleeName)(...)'", at: node)
        }
    }

    /// `.forbidExtension` — `extension FamilyDataStore` outside Store/.
    static func checkExtension(_ node: ExtensionDeclSyntax, context: TraversalContext) {
        let typeName = node.extendedType.trimmedDescription
        for rule in context.rules {
            guard case let .forbidExtension(of: allowedType, allowedPathPrefixes, text) = rule,
                  typeName == allowedType,
                  !isAllowed(allowedPathPrefixes, context) else { continue }
            context.record(text, subject: "extends '\(typeName)'", at: node)
        }
    }

    /// `.forbidViewDeclaration` — a type declared as `: View` in a file the UI rules
    /// allow by name would turn that allow into a hiding place for a View.
    static func checkViewDeclaration(
        _ name: String, inheritance: InheritanceClauseSyntax?, at node: some SyntaxProtocol, context: TraversalContext
    ) {
        guard let inheritance,
              inheritance.inheritedTypes.contains(where: { $0.type.trimmedDescription == "View" }) else { return }
        for rule in context.rules {
            guard case let .forbidViewDeclaration(inFiles, text) = rule,
                  inFiles.contains(context.relativePath) else { continue }
            context.record(text, subject: "declares '\(name): View'", at: node)
        }
    }

    /// A key path component is not a member access node, so `.map(\.windowEnd)` and the
    /// Guide state names are read from the key path text here.
    static func checkKeyPath(_ node: KeyPathExprSyntax, context: TraversalContext) {
        let keyPath = node.trimmedDescription
        for rule in context.rules {
            switch rule {
            case let .forbidIdentifier(names, allowedPathPrefixes, text):
                guard !isAllowed(allowedPathPrefixes, context) else { continue }
                for name in names where mentionsMember(keyPath, name) {
                    context.record(text, subject: "reads key path '\(keyPath)'", at: node)
                }
            case let .forbidMemberReference(baseName, memberName, allowedPathPrefixes, text):
                guard baseName == nil,
                      !isAllowed(allowedPathPrefixes, context),
                      mentionsMember(keyPath, memberName) else { continue }
                context.record(text, subject: "reads key path '\(keyPath)'", at: node)
            default:
                continue
            }
        }
    }

    private static func argumentLabel(of node: FunctionCallExprSyntax) -> String? {
        let arguments = Array(node.arguments)
        if let firstLabel = arguments.first?.label?.text { return firstLabel }
        if arguments.count > 1 { return arguments[1].label?.text }
        return nil
    }

    private static func matches(_ name: String, patterns: [String]) -> Bool {
        patterns.contains { pattern in
            if pattern.hasSuffix("*") { return name.hasPrefix(String(pattern.dropLast())) }
            return name == pattern
        }
    }

    private static func isAllowed(_ prefixes: [String], _ context: TraversalContext) -> Bool {
        prefixes.contains { context.relativePath.hasPrefix($0) }
    }

    /// True when the text holds `.<name>` as a whole member, so `.windowEnd` does not
    /// match `.windowEnds`.
    private static func mentionsMember(_ text: String, _ name: String) -> Bool {
        var search = text.startIndex
        while let dot = text[search...].firstIndex(of: ".") {
            let start = text.index(after: dot)
            if text[start...].hasPrefix(name) {
                let end = text.index(start, offsetBy: name.count)
                if end == text.endIndex || !isIdentifierCharacter(text[end]) { return true }
            }
            search = start
        }
        return false
    }

    private static func isIdentifierCharacter(_ character: Character) -> Bool {
        character.isLetter || character.isNumber || character == "_"
    }
}
