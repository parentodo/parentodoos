import SwiftSyntax

// Rules about declarations themselves: required annotations, required return
// types, typed cancellable properties, and the deinit that must accompany them.
enum DeclarationRules {
    /// `.requireAnnotationOnClass` — only classes whose name ends with the
    /// configured suffix are checked.
    static func checkClassAnnotation(_ node: ClassDeclSyntax, context: TraversalContext) {
        let className = node.name.text
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .requireAnnotationOnClass(annotation, classNameSuffix, ruleID, message, fix) = rule else { continue }
            guard className.hasSuffix(classNameSuffix) else { continue }

            let hasAnnotation = node.attributes.contains { element in
                element.as(AttributeSyntax.self)?.attributeName.trimmedDescription == annotation
            }
            guard !hasAnnotation else { continue }

            context.record(ruleID: ruleID, message: "'\(className)': \(message)", fix: fix, at: location)
        }
    }

    /// `.requireDeinitCleanup` — a stored property whose type contains
    /// `propertyTypePattern` needs a deinit that references `.<cleanupMethod>(`.
    static func checkDeinitCleanup(_ node: ClassDeclSyntax, context: TraversalContext) {
        checkDeinitCleanup(
            members: node.memberBlock.members,
            typeName: node.name.text,
            location: context.location(of: node),
            context: context
        )
    }

    /// Actors follow the same deinit-cleanup contract as classes.
    static func checkActorDeinitCleanup(_ node: ActorDeclSyntax, context: TraversalContext) {
        checkDeinitCleanup(
            members: node.memberBlock.members,
            typeName: node.name.text,
            location: context.location(of: node),
            context: context
        )
    }

    /// `.forbidUntypedStoredProperty` — type-erased handles (`AnyObject?`,
    /// `Any?`) defeat the typed `ListenerHandle?` cleanup contract.
    static func checkUntypedStoredProperty(_ node: VariableDeclSyntax, context: TraversalContext) {
        for rule in context.rules {
            guard case let .forbidUntypedStoredProperty(forbiddenTypes, nameSuffixes, ruleID, message, fix) = rule else { continue }

            for binding in node.bindings {
                guard let pattern = binding.pattern.as(IdentifierPatternSyntax.self) else { continue }
                let varName = pattern.identifier.text

                guard nameSuffixes.contains(where: { varName.hasSuffix($0) }) else { continue }
                guard let typeAnnotation = binding.typeAnnotation else { continue }

                var baseType = typeAnnotation.type.trimmedDescription
                while baseType.hasSuffix("?") || baseType.hasSuffix("!") {
                    baseType = String(baseType.dropLast())
                }
                guard forbiddenTypes.contains(baseType) else { continue }

                context.record(
                    ruleID: ruleID,
                    message: "'\(varName): \(typeAnnotation.type.trimmedDescription)' \(message)",
                    fix: fix,
                    at: context.location(of: node)
                )
            }
        }
    }

    /// `.requireFunctionReturnType` — every function matching the configured
    /// name prefix must declare one of the allowed return types.
    static func checkFunctionReturnType(_ node: FunctionDeclSyntax, context: TraversalContext) {
        let funcName = node.name.text
        let location = context.location(of: node)

        for rule in context.rules {
            guard case let .requireFunctionReturnType(prefix, allowed, ruleID, message, fix) = rule else { continue }
            guard funcName.hasPrefix(prefix) else { continue }

            let returnType: String
            if let returnClause = node.signature.returnClause {
                returnType = returnClause.type.trimmedDescription
            } else {
                returnType = "Void"
            }

            guard !allowed.contains(returnType) else { continue }

            context.record(
                ruleID: ruleID,
                message: "'func \(funcName)(...) -> \(returnType)' — \(message)",
                fix: fix,
                at: location
            )
        }
    }

    private static func checkDeinitCleanup(
        members: MemberBlockItemListSyntax,
        typeName: String,
        location: SourceLocation,
        context: TraversalContext
    ) {
        for rule in context.rules {
            guard case let .requireDeinitCleanup(propPattern, cleanupMethod, ruleID, message, fix) = rule else { continue }

            let hasTargetProperty = members.contains { member in
                guard let varDecl = member.decl.as(VariableDeclSyntax.self) else { return false }
                return varDecl.bindings.contains { binding in
                    guard let typeAnnotation = binding.typeAnnotation else { return false }
                    return typeAnnotation.type.trimmedDescription.contains(propPattern)
                }
            }
            guard hasTargetProperty else { continue }

            let deinitCallsCleanup = members.contains { member in
                guard let deinitDecl = member.decl.as(DeinitializerDeclSyntax.self) else { return false }
                let bodyText = deinitDecl.body?.description ?? ""
                return bodyText.contains(".\(cleanupMethod)(")
            }
            guard !deinitCallsCleanup else { continue }

            context.record(ruleID: ruleID, message: "'\(typeName)': \(message)", fix: fix, at: location)
        }
    }
}
