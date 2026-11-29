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
    /// whose Sources-relative path starts with one of `allowedPathPrefixes`. With a nil `baseName` a key-path
    /// property component (`\.windowEnd`, `\Todo.windowEnd`) also counts.
    case forbidMemberReference(baseName: String?, memberName: String, allowedPathPrefixes: [String], text: RuleText)

    /// A type name from `typeNames` used as a type or as an expression head, outside `allowedPathPrefixes`
    /// (Sources-relative prefixes). A name ending in "*" matches by prefix (`GuideAnchor*`), any other exactly.
    /// A site is one IdentifierTypeSyntax name, one MemberTypeSyntax name, or one DeclReferenceExprSyntax
    /// baseName, so `ScheduleResolver.resolve(...)`, `GuideLoader()` and `let x: [GuideItem]` count once each.
    /// Declaring a type with that name is not a reference.
    case forbidTypeReference(typeNames: [String], allowedPathPrefixes: [String], text: RuleText)

    /// A site is one DeclReferenceExprSyntax whose baseName is in `names`, in any position: bare, base of a
    /// member access (`familyRepository.departParent(...)`), or member name (`store.todoRepo`,
    /// `session.graph.userRepository.checkOnboarded(uid:)`). Binding/pattern names, argument labels and
    /// parameter names are not sites.
    case forbidIdentifier(names: [String], allowedPathPrefixes: [String], text: RuleText)

    /// A call whose callee name (the last name component) is `name` and, when `argumentLabel` is not nil,
    /// whose first labeled argument carries that label: `component(.year, from: d)` has label "from" and
    /// `date(byAdding: .day, ...)` has "byAdding". A nil label matches any call with that name.
    case forbidLabeledCall(name: String, argumentLabel: String?, allowedPathPrefixes: [String], text: RuleText)

    /// `extension <of>` outside `allowedPathPrefixes`: the extended type's last dotted component with generic arguments
    /// dropped equals `of` (`Parentodo.FamilyDataStore`), or the extension's generic where clause names `of`
    /// (`extension P where Self: FamilyDataStore`).
    case forbidExtension(of: String, allowedPathPrefixes: [String], text: RuleText)

    /// In a file whose Sources-relative path starts with one of `inPathPrefixes`: a struct, class, enum, actor or
    /// extension whose inheritance clause is or contains `View` (`View & Equatable`, `SwiftUI.View`), and a function
    /// property or subscript whose type is or contains `View` or `AnyView` (`some View`, `any View`, `[any View]`). Members
    /// of a type that is already a site are not counted again.
    case forbidViewDeclaration(inPathPrefixes: [String], text: RuleText)

    /// `typealias <name> = <target>` where the target's last dotted component (generic arguments, `?`, `some`/`any`
    /// and protocol compositions looked through) is in `targetNames`. Applies in every folder: an alias renames an
    /// engine type, so a path rule that names the type would miss the alias. A trailing "*" matches by prefix.
    case forbidTypeAlias(targetNames: [String], text: RuleText)

    /// A protocol whose inheritance clause or `where Self:` clause names `View` (backticks and `SwiftUI.` looked through), in
    /// every folder: a type conforming to such a protocol is a View that no rule keyed on the name `View` can see.
    case forbidViewRefiningProtocol(text: RuleText)

    /// The engine paths are the files that may not hold a UI type; every other path is a UI path, so a new folder is one
    /// the day it appears. A UI type is a struct, class, enum, actor, protocol or typealias whose name ends in one of
    /// `nameSuffixes`, that is declared on a UI path, or that is built on a UI type: its inheritance clause names one
    /// (`View` included), its protocol `where` clause does, or its typealias target does anywhere inside it. The checker
    /// finds the set over every file, to a fixpoint, before it checks any file. On an engine path, declaring a UI type and an
    /// `extension` whose extended type, inheritance clause or `where` clause names one are sites. A path ending in ".swift"
    /// names one file.
    ///
    /// App/ is not a UI folder: a file under `appFolder` is a UI path only when it is one of `appUIFiles`. A type declared
    /// there is a UI type by its name, or because it is built on `uiConformances` or on another UI type. These names seed the
    /// set wherever the type that adopts them is declared.
    ///
    /// A type declared in one of `assemblyFiles` (the file of the @main App) is a UI type there by its name or by what it adopts other than `App`; an extension of it from an engine path is still a site.
    ///
    /// An extension of a protocol that a UI type adopts, in its declaration or in an extension, is also a site on an engine
    /// path when it declares a member: the member is then a member of the UI type.
    case forbidUITypeOutsideUI(
        enginePaths: [String], nameSuffixes: [String], appFolder: String, appUIFiles: [String], uiConformances: [String],
        assemblyFiles: [String], text: RuleText
    )

    /// `<callee>(...).<member>` (`DateComponents(calendar: c, year: y).date`) outside `allowedPathPrefixes`; `X.init(...)` counts as `X(...)`.
    case forbidMemberOnCallResult(callee: String, member: String, allowedPathPrefixes: [String], text: RuleText)

    /// A call to a type whose name starts with an uppercase letter and ends in `suffix` (`FamilyOnboardingService(repository: r)`,
    /// `FooService.init()`) outside `allowedPathPrefixes`.
    case forbidConstructionBySuffix(suffix: String, allowedPathPrefixes: [String], text: RuleText)

    /// On every path outside `enginePaths`: a string interpolation, `String(describing:)` or `String(reflecting:)` of an
    /// error-named identifier or member (`error`, `err`, a name ending in `Error`), and a reason, suggestion or
    /// `debugDescription` member read on one.
    case forbidRawErrorForms(enginePaths: [String], text: RuleText)

    /// An extension of `Error`, `LocalizedError`, `NSError` or `CustomNSError`, or one with a where clause naming them, that
    /// has a member reading `localizedDescription`, outside `allowedPathPrefixes`.
    case forbidErrorExtensionLaundering(allowedPathPrefixes: [String], text: RuleText)

    /// On `enginePaths` outside `allowedPathPrefixes`: a function or initializer with a parameter typed as an error (`Error`,
    /// `any Error`, `some Error`, `NSError`, `LocalizedError`, optional or not) that reads that parameter's `localizedDescription`.
    case forbidErrorParameterLaundering(enginePaths: [String], allowedPathPrefixes: [String], text: RuleText)

    /// A struct, class, enum, actor or extension that conforms to `View`, in a file outside `allowedPathPrefixes` that is not
    /// one of the `exceptions`.
    case forbidViewOutsideViews(allowedPathPrefixes: [String], exceptions: [AllowedViewFile], text: RuleText)

    /// On every path outside `enginePaths`: a `catch` with no statements, and a `Task` closure with a `try` that is not inside
    /// a do/catch of that closure.
    case forbidSwallowedError(enginePaths: [String], emptyCatch: RuleText, uncaughtTry: RuleText)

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

