// =============================================================================
// LayerRule.swift — the architecture rule schema
// =============================================================================
//
// One case per predicate the visitor can enforce. Adding a case is the first step
// of adding a rule: the visitor implements it in Rules/*Rules.swift and the layer
// table in LayerConfig declares where it applies.
// =============================================================================

// A rule that applies to files in a specific layer directory.
enum LayerRule {
    /// The layer must not contain an import statement matching `pattern`.
    case forbidImport(
        pattern: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// Every `class *<suffix>` in the layer must have the given attribute annotation.
    /// Only classes whose name ends with `classNameSuffix` are checked.
    case requireAnnotationOnClass(
        annotation: String,
        classNameSuffix: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// No `var body: some View` declaration is allowed in this layer.
    /// Used to detect Views accidentally placed inside ViewModel files.
    case forbidViewBody(
        ruleID: String,
        message: String,
        fix: String
    )

    /// No `class ... : View` declaration allowed — Views must be structs.
    case forbidClassConformingToView(
        ruleID: String,
        message: String,
        fix: String
    )

    /// Every Swift file in this layer must have a filename ending with `suffix`.
    /// Checked at the filename level (no AST needed).
    case requireFileSuffix(
        suffix: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// No expression matching `callPattern` (a suffix/fragment of a call expression) is allowed.
    /// Used to detect concrete type instantiation: `TodoRepository()`, `FooRepository()`, etc.
    /// `callPattern` is matched against the full text of function call expressions.
    case forbidCallExpression(
        callPattern: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// No `as? <pattern>` type-cast expression is allowed where the target type matches `typePattern`.
    /// Used to detect protocol-to-concrete downcasts: `repo as? TodoRepository`.
    case forbidTypeDowncast(
        typePattern: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// Stored properties whose name ends in any `nameSuffixes` are forbidden to
    /// have a type matching any `forbiddenTypes` (case-insensitive suffix match
    /// against the trimmed type description, stripping trailing `?`/`!`).
    /// Catches "type-erased subscription handles" that bypass cleanup enforcement.
    case forbidUntypedStoredProperty(
        forbiddenTypes: [String],
        nameSuffixes: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// Any class/actor that stores a property whose type contains `propertyTypePattern`
    /// must declare a `deinit` whose body references `.<cleanupMethodName>(`.
    /// Catches "holder of a cancellable resource without a cleanup path".
    case requireDeinitCleanup(
        propertyTypePattern: String,
        cleanupMethodName: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// Every function whose name starts with `funcNamePrefix` must declare a
    /// return type matching one of `allowedReturnTypes` (trimmed descriptions
    /// compared exactly). Catches regressions to untyped `AnyObject?` or
    /// missing return types on listener-style APIs.
    case requireFunctionReturnType(
        funcNamePrefix: String,
        allowedReturnTypes: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// The first argument passed to the named function must be a direct `Self`
    /// factory call. This prevents inline or indirect transaction blocks from
    /// reaching Firestore's transaction queue.
    case forbidInlineClosureArgument(
        functionName: String,
        ruleID: String,
        message: String,
        fix: String
    )

    /// SwiftLint suppression directives are prohibited in app Sources.
    case forbidSwiftLintSuppression(
        ruleID: String,
        message: String,
        fix: String
    )

    /// A function whose name starts with one of `functionNamePrefixes` asks the user to confirm
    /// something. It must not change what the screen shows: only assignments whose root name is
    /// outside `forbiddenTargetPrefixes` are allowed (pending flags, presented flags, error text).
    /// Catches "the row left the list before the user pressed the button".
    case forbidIntentFunctionVisibleStateMutation(
        functionNamePrefixes: [String],
        forbiddenTargetPrefixes: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// A closure that asks for a confirmation must not also change what the screen shows. Any call in
    /// the same closure whose callee starts with one of `forbiddenCallPrefixes` (collapse, clear,
    /// reset, dismiss) is a side effect that lands before the user answers.
    case forbidConfirmationClosureSideEffects(
        requestCallSuffix: String,
        forbiddenCallPrefixes: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// `.onTapGesture` must not be attached to an expression whose text contains one of
    /// `forbiddenCallees` (a container or a subtree that renders controls). The container's tap
    /// fires on the same touch as the control inside it, so the row collapses while the user is
    /// still reading it.
    case forbidTapGestureOverControls(
        forbiddenCallees: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// An interactive SwiftUI construct must carry `.accessibilityIdentifier` in its statement so a
    /// UI test can address it. `excludedPathFragments` skips generic components whose identifier
    /// arrives from the call site.
    case requireAccessibilityIdentifier(
        interactiveTypes: [String],
        excludedPathFragments: [String],
        ruleID: String,
        message: String,
        fix: String
    )

    /// Reading the device clock or calendar outside the clock seam (`seamFiles`). `Date()`,
    /// `Date.now` and `Date.init` report `now`; the same read after `??` reports `fallback`;
    /// `Calendar.current`, `TimeZone.current` and a `= .current` default report `calendar`.
    case forbidAmbientTime(seamFiles: [String], calendar: RuleText, now: RuleText, fallback: RuleText)

    /// `<typeName>(<label>: ...)` is allowed only in `allowedFiles` (one named factory).
    case forbidInitializerLabel(typeName: String, label: String, allowedFiles: [String], text: RuleText)

    /// `<baseName>.<memberName>` (any base when `baseName` is nil) is allowed only in files
    /// whose Sources-relative path starts with one of `allowedPathPrefixes`.
    case forbidMemberReference(baseName: String?, memberName: String, allowedPathPrefixes: [String], text: RuleText)

    /// `try?` around a call whose name is in `calleeNames` (encode, decode, write) drops the error.
    case forbidSilentTry(calleeNames: [String], text: RuleText)

    /// `try? await` drops an async error; calls named in `exemptCalleeNames` (Task.sleep) are allowed.
    case forbidTryOptionalAwait(exemptCalleeNames: [String], text: RuleText)

    /// `@unchecked Sendable`, `nonisolated(unsafe)`, `@preconcurrency`, `Task.detached` and
    /// `assumeIsolated` hide isolation from the compiler.
    case forbidConcurrencyEscapeHatch(text: RuleText)

    /// A call to a type whose name ends in `suffix` (a ViewModel building another ViewModel).
    case forbidInstantiationOfSuffix(suffix: String, text: RuleText)

    /// A write through a member of a receiver named in `receiverNames`, in a View: `store.x = y`,
    /// `store.x += 1`, `store.x[i]?.y = z`, or a mutating collection call such as `store.list.append(y)`.
    /// A call on the receiver itself (`store.dismissMutationError()`) passes.
    case forbidAssignmentThrough(receiverNames: [String], text: RuleText)

    /// The literal parts of `.accessibilityIdentifier("...")` must be lowercase kebab-case.
    case requireKebabCaseAccessibilityIdentifier(text: RuleText)

    /// Year and month arithmetic with Foundation outside the named helper functions of `helperFile`
    /// (Rules/CivilMonthRules.swift lists the forms and what the check cannot see).
    case forbidFoundationMonthMath(
        helperFile: String, helperFunctions: [String], allowedExtensions: [AllowedDateExtension], text: RuleText
    )

    /// A reference to one of `typeNames` is allowed only in files whose Sources-relative path starts with one of
    /// `allowedPathPrefixes`. A name in a type position, as a call's base, or as an expression's base all count.
    /// A name ending in `*` matches every name with that prefix.
    case forbidTypeReference(typeNames: [String], allowedPathPrefixes: [String], text: RuleText)

    /// A call named `name` is allowed only in files whose Sources-relative path starts with one of
    /// `allowedPathPrefixes`. When `firstArgumentLabel` is set, the call's first argument must carry that label;
    /// when the first argument has no label, the second argument's label is compared. A nil label matches the name
    /// whatever its arguments.
    case forbidLabeledCall(name: String, firstArgumentLabel: String?, allowedPathPrefixes: [String], text: RuleText)

    /// A reference to one of `names`, as an expression, a member name, or a key path component, is allowed only in
    /// files whose Sources-relative path starts with one of `allowedPathPrefixes`.
    case forbidIdentifier(names: [String], allowedPathPrefixes: [String], text: RuleText)

    /// `extension <typeName>` is allowed only in files whose Sources-relative path starts with one of
    /// `allowedPathPrefixes`.
    case forbidExtension(of: String, allowedPathPrefixes: [String], text: RuleText)

    /// A type that conforms to `View` is forbidden in the named files (paths below Sources/).
    case forbidViewDeclaration(inFiles: [String], text: RuleText)
}

/// An extension of a date type that may stay outside the CIVIL_MONTH_MATH helper file, with the only members it may
/// declare. A new member, or the same type extended in another file, is refused.
struct AllowedDateExtension {
    let file: String
    let type: String
    let members: [String]
    let reason: String
}

/// The id, message and fix of one rule; the newer rule cases carry one of these.
struct RuleText {
    let ruleID: String
    let message: String
    let fix: String
}

