// =============================================================================
// LayerConfig.swift — Parentodo Architecture Layer Definitions
// =============================================================================
//
// This file is the single source of truth for ALL architecture rules.
// Adding a new rule here is all that's needed — the visitor picks it up
// automatically.
//
// ARCHITECTURE:
//   Views → ViewModels → Repositories → Firebase
//                 ↑
//   Models (domain types) / Store (observable app state)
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

}

struct LayerConfig {
    let name: String
    let subdirectory: String  // Relative to Sources/
    let rules: [LayerRule]
}

// MARK: - Parentodo Layer Definitions

extension LayerConfig {
    static let all: [LayerConfig] = [appSources, views, viewModels, models, store, repositories, designSystem]

    /// Applies source-wide rules to every file below Parentodo/Sources/, including
    /// directories that do not have a layer-specific architecture configuration.
    static let appSources = LayerConfig(
        name: "Sources",
        subdirectory: "",
        rules: [
            .forbidSwiftLintSuppression(
                ruleID: "SOURCE_NO_SWIFTLINT_SUPPRESSION",
                message: "SwiftLint suppression directives are forbidden in app Sources.",
                fix: "Remove the swiftlint:disable, swiftlint:enable, swiftlint:disable:this, or swiftlint:disable:next comment. Fix the reported code or make the architecture rule more precise instead."
            )
        ]
    )

    // -------------------------------------------------------------------------
    // VIEWS  (Sources/Views/)
    // Allowed imports: SwiftUI, Foundation
    // Forbidden: any Firebase framework
    // Views are value types (struct), not classes
    // -------------------------------------------------------------------------
    static let views = LayerConfig(
        name: "Views",
        subdirectory: "Views",
        rules: [
            .forbidIntentFunctionVisibleStateMutation(
                functionNamePrefixes: ["request", "present", "ask"],
                forbiddenTargetPrefixes: [
                    "todos", "items", "rows", "visible", "filtered", "results",
                    "expandedTodoId", "pendingSoftDeleteTodo", "selected"
                ],
                ruleID: "VIEW_INTENT_IS_PURE",
                message: "A confirmation request must leave the screen alone until the user acts.",
                fix: """
                Move the visible-state change out of the request function and into the confirm action. \
                A request* function may only set pending/presented flags, confirmation payloads and error text; \
                the list, the expansion state and the selection belong to the confirm path.
                """
            ),
            .forbidConfirmationClosureSideEffects(
                requestCallSuffix: "Confirmation",
                forbiddenCallPrefixes: ["collapse", "clear", "reset", "dismiss"],
                ruleID: "VIEW_CONFIRM_REQUEST_IS_ISOLATED",
                message: "Ask for the confirmation alone; change the screen in the confirm action.",
                fix: """
                Remove the collapse/clear/reset call from the closure that requests the confirmation. \\
                The row or the dialog may change only inside the confirm handler, after the user answers.
                """
            ),
            .forbidTapGestureOverControls(
                forbiddenCallees: ["Button(", "ScrollView(", "LazyVStack(", "List("],
                ruleID: "VIEW_TAP_GESTURE_OVER_CONTROLS",
                message: "Put the tap gesture on a background layer instead of a subtree that renders controls.",
                fix: """
                Move .onTapGesture onto a background view (for example Color.parentodoBg.onTapGesture { } inside \
                .background(...)). A gesture on the container also fires when a Button inside it is tapped, so the \
                container reacts to a touch the user aimed at the control.
                """
            ),
            .forbidImport(
                pattern: "Firebase",
                ruleID: "VIEW_NO_FIREBASE",
                message: "Views/ must not import Firebase. Views get data through ViewModels only.",
                fix: """
                Remove the Firebase import from this View file. \
                Steps: (1) Create a ViewModel in Sources/ViewModels/*ViewModel.swift. \
                (2) Create a Repository in Sources/Repositories/ that uses FirebaseFirestore. \
                (3) Inject the ViewModel into this View via @Environment or initializer.
                """
            ),
            .forbidClassConformingToView(
                ruleID: "VIEW_MUST_BE_STRUCT",
                message: "SwiftUI View declared as 'class'. Views must always be 'struct'.",
                fix: """
                Change 'class FooView: View { }' to 'struct FooView: View { }'. \
                SwiftUI's diffing algorithm and animations depend on Views being value types (structs). \
                A class-based View breaks identity tracking and can cause subtle memory and animation bugs.
                """
            ),
            .forbidCallExpression(
                callPattern: "Repository()",
                ruleID: "VIEW_NO_REPOSITORY_INSTANTIATION",
                message: "Views/ must not directly instantiate concrete Repository types. Views receive data through ViewModels only.",
                fix: """
                Remove 'XxxRepository()' from this View. \
                Steps: (1) The ViewModel (in Sources/ViewModels/) should own the Repository. \
                (2) Inject the ViewModel into this View via @Environment or let property. \
                (3) The View reads data from the ViewModel's published properties — never from a Repository directly. \
                Pattern: struct MyView: View { let viewModel: MyViewModel }
                """
            ),
            .forbidTypeDowncast(
                typePattern: "Repository",
                ruleID: "VIEW_NO_REPOSITORY_DOWNCAST",
                message: "Views/ must not downcast a Repository protocol to its concrete type.",
                fix: "Remove 'x as? XxxRepository'. Add the method you need to the Repository protocol instead."
            )
        ]
    )

    // -------------------------------------------------------------------------
    // VIEWMODELS  (Sources/ViewModels/)
    // Allowed imports: Foundation, Observation (implicit via @Observable)
    // Forbidden: SwiftUI, UIKit, Firebase (use Repository protocols instead)
    // Every *ViewModel class must be @Observable
    // No 'var body: some View' (that's a View, not a ViewModel)
    // Files must be named *ViewModel.swift
    // -------------------------------------------------------------------------
    static let viewModels = LayerConfig(
        name: "ViewModels",
        subdirectory: "ViewModels",
        rules: [
            .forbidImport(
                pattern: "SwiftUI",
                ruleID: "VIEWMODEL_NO_SWIFTUI",
                message: "ViewModels/ must not import SwiftUI. ViewModels are UI-framework independent.",
                fix: """
                Remove 'import SwiftUI'. Use Foundation-only types: \
                String (not LocalizedStringKey), Bool, URL, Data. \
                Never reference Color, Font, Image, or View in a ViewModel. \
                Convert to SwiftUI types only in the View layer.
                """
            ),
            .forbidImport(
                pattern: "UIKit",
                ruleID: "VIEWMODEL_NO_UIKIT",
                message: "ViewModels/ must not import UIKit.",
                fix: """
                Remove 'import UIKit'. Store images as Data or URL. \
                Convert to UIImage/Image in the View layer, not in the ViewModel.
                """
            ),
            .forbidImport(
                pattern: "Firebase",
                ruleID: "VIEWMODEL_NO_FIREBASE",
                message: "ViewModels/ must not import Firebase. ViewModels call Repositories (protocols), not Firebase directly.",
                fix: """
                Remove the Firebase import. \
                (1) Define a protocol in Sources/Repositories/ (e.g. TodoRepositoryProtocol). \
                (2) Implement it with Firestore in FirestoreTodoRepository. \
                (3) Inject the protocol: init(repository: TodoRepositoryProtocol). \
                This enables unit testing with a MockTodoRepository.
                """
            ),
            .requireAnnotationOnClass(
                annotation: "Observable",
                classNameSuffix: "ViewModel",
                ruleID: "VIEWMODEL_MUST_USE_OBSERVABLE",
                message: "ViewModel class is missing @Observable. All *ViewModel classes must use @Observable.",
                fix: """
                Add @Observable before the class declaration:
                  @Observable
                  final class FooViewModel {
                    var state: String = ""
                  }
                Do NOT use 'class Foo: ObservableObject' — that is the deprecated Combine pattern. \
                With @Observable, all stored properties are automatically observed. \
                Remove any @Published annotations.
                """
            ),
            .forbidViewBody(
                ruleID: "VIEWMODEL_NO_VIEW_BODY",
                message: "ViewModel file contains 'var body: some View'. A SwiftUI View was placed in the ViewModel layer.",
                fix: """
                Move the View struct to Sources/Views/ in a file named *View.swift. \
                ViewModels are @Observable classes with state and business logic — they never have 'var body'. \
                Rule: if a type has 'var body: some View', it belongs in Sources/Views/.
                """
            ),
            .requireFileSuffix(
                suffix: "ViewModel",
                ruleID: "VIEWMODEL_NAMING",
                message: "File in ViewModels/ is not named *ViewModel.swift.",
                fix: """
                Rename to *ViewModel.swift (e.g. HomeViewModel.swift). \
                If this file is not a ViewModel, move it to the correct layer: \
                Models/ for domain types, Views/ for UI, Repositories/ for data access.
                """
            ),
            .forbidCallExpression(
                callPattern: "Repository()",
                ruleID: "VIEWMODEL_NO_REPOSITORY_INSTANTIATION",
                message: "ViewModels/ must not directly instantiate concrete Repository types. Inject the repository protocol via init instead.",
                fix: """
                Remove 'XxxRepository()' from this ViewModel. \
                Steps: (1) Define a protocol in Sources/Repositories/ (e.g. TodoRepositoryProtocol). \
                (2) Accept the protocol in init: init(todoRepo: TodoRepositoryProtocol). \
                (3) At the DI root (Sources/App/), inject the real implementation: TodoRepository(). \
                This enables unit testing with MockTodoRepository without hitting Firestore.
                """
            ),
            .forbidTypeDowncast(
                typePattern: "Repository",
                ruleID: "VIEWMODEL_NO_REPOSITORY_DOWNCAST",
                message: "ViewModels/ must not downcast a Repository protocol to its concrete type.",
                fix: "Remove 'x as? XxxRepository'. Add the method you need to the Repository protocol instead."
            )
        ]
    )

    // -------------------------------------------------------------------------
    // MODELS  (Sources/Models/)
    // Allowed imports: Foundation only
    // Forbidden: SwiftUI, UIKit, Firebase
    // Pure domain value types — zero dependencies on UI or backend SDKs
    // -------------------------------------------------------------------------
    static let models = LayerConfig(
        name: "Models",
        subdirectory: "Models",
        rules: [
            .forbidImport(
                pattern: "SwiftUI",
                ruleID: "MODEL_NO_SWIFTUI",
                message: "Models/ must not import SwiftUI. Models are pure domain objects.",
                fix: """
                Remove 'import SwiftUI'. \
                Represent colors as String (hex code) or an enum. \
                Represent images as URL or Data. \
                Convert to SwiftUI Color/Image in the View layer.
                """
            ),
            .forbidImport(
                pattern: "UIKit",
                ruleID: "MODEL_NO_UIKIT",
                message: "Models/ must not import UIKit.",
                fix: "Remove 'import UIKit'. Use Foundation types (URL, Data, String)."
            ),
            .forbidImport(
                pattern: "Firebase",
                ruleID: "MODEL_NO_FIREBASE",
                message: "Models/ must not import Firebase. Models have no backend dependency.",
                fix: """
                Remove the Firebase import. \
                If you need Firestore-specific types (Timestamp, GeoPoint, DocumentID), \
                create a DTO in Sources/Repositories/ that maps between Firestore types and your domain Model.
                """
            ),
            .forbidImport(
                pattern: "UserNotifications",
                ruleID: "MODEL_NO_USERNOTIFICATIONS",
                message: "Models/ must not import UserNotifications. Notification scheduling belongs in Sources/App/ (DI root).",
                fix: """
                Remove 'import UserNotifications'. \
                Define a pure protocol in Models/ using Foundation types only. \
                Move the UNUserNotificationCenter conformance to Sources/App/. \
                Move mocks to the test target.
                """
            ),
            .forbidImport(
                pattern: "BackgroundTasks",
                ruleID: "MODEL_NO_BACKGROUNDTASKS",
                message: "Models/ must not import BackgroundTasks. BGTaskScheduler usage belongs in Sources/App/.",
                fix: """
                Remove 'import BackgroundTasks'. \
                Background task registration and handling belongs in Sources/App/ (DI root) \
                where all imports are allowed.
                """
            ),
            .forbidTypeDowncast(
                typePattern: "Repository",
                ruleID: "MODEL_NO_REPOSITORY_DOWNCAST",
                message: "Models/ must not downcast a protocol to a concrete Repository type (e.g. 'repo as? TodoRepository'). If you need a method that only the concrete type has, add it to the protocol instead.",
                fix: """
                Remove 'x as? XxxRepository'. \
                If you need access to a method only on the concrete type, add that method to the Repository protocol. \
                Downcasting a protocol to its concrete implementation breaks dependency inversion and makes the code untestable. \
                If the concrete type truly needs special behaviour, inject it directly via a separate protocol.
                """
            ),
            .forbidUntypedStoredProperty(
                forbiddenTypes: ["AnyObject", "Any"],
                nameSuffixes: ["Handle", "Listener", "Registration", "Subscription", "Cancellable"],
                ruleID: "MODEL_NO_UNTYPED_HANDLE",
                message: "Models/ must not store cancellable resources as 'AnyObject?' or 'Any?'. Type-erased handles defeat the compile-time .cancel() enforcement and historically caused a 300s xcodebuild hang from leaked Firestore listeners.",
                fix: """
                Replace 'AnyObject?' / 'Any?' with the typed 'ListenerHandle?' protocol (declared in Sources/Models/ListenerHandle.swift). \
                Repositories return a concrete conformer (e.g. FirestoreListenerHandle) that wraps the SDK handle. \
                Example: 'private var todosListenerHandle: ListenerHandle?' instead of 'private var todosListenerHandle: AnyObject?'. \
                Then you MUST add a 'deinit { todosListenerHandle?.cancel() }' — the HANDLE_REQUIRES_DEINIT_CLEANUP rule enforces this.
                """
            ),
            .requireDeinitCleanup(
                propertyTypePattern: "ListenerHandle",
                cleanupMethodName: "cancel",
                ruleID: "HANDLE_REQUIRES_DEINIT_CLEANUP",
                message: "Type stores a ListenerHandle? without a deinit that calls .cancel(). A leaked listener keeps the Firestore gRPC channel alive and blocks process exit.",
                fix: """
                Add a deinit to the class/actor that calls .cancel() on every ListenerHandle? stored property. \
                Example:
                  deinit {
                      todosListenerHandle?.cancel()
                  }
                For @MainActor classes in Swift 6, mark the handle 'nonisolated private var ...' so the nonisolated deinit can access it. \
                Idempotency is guaranteed by FirestoreListenerHandle.cancel() — belt-and-suspenders with explicit close() is fine.
                """
            )
        ]
    )

    // -------------------------------------------------------------------------
    // REPOSITORIES  (Sources/Repositories/)
    // Allowed imports: Foundation, FirebaseFirestore, FirebaseAuth
    // Forbidden: SwiftUI, UIKit
    // Data access layer — talks to Firebase, returns domain Models
    // -------------------------------------------------------------------------
    static let repositories = LayerConfig(
        name: "Repositories",
        subdirectory: "Repositories",
        rules: [
            .forbidImport(
                pattern: "SwiftUI",
                ruleID: "REPOSITORY_NO_SWIFTUI",
                message: "Repositories/ must not import SwiftUI. Repositories handle data access only.",
                fix: "Remove 'import SwiftUI'. Use Foundation types in Repository interfaces and return types."
            ),
            .forbidImport(
                pattern: "UIKit",
                ruleID: "REPOSITORY_NO_UIKIT",
                message: "Repositories/ must not import UIKit.",
                fix: "Remove 'import UIKit'. Use Data or URL instead of UIImage in Repository interfaces."
            ),
            .requireFunctionReturnType(
                funcNamePrefix: "listen",
                allowedReturnTypes: ["ListenerHandle?", "ListenerHandle"],
                ruleID: "REPOSITORY_LISTEN_FUNC_RETURN_TYPE",
                message: "Repository 'listen*' functions must return 'ListenerHandle?'. Returning 'AnyObject?' / 'Any?' bypasses compile-time .cancel() enforcement and allows the caller to silently leak the Firestore gRPC channel.",
                fix: """
                Change the return type to 'ListenerHandle?' (declared in Sources/Models/ListenerHandle.swift). \
                Wrap the Firestore ListenerRegistration in 'FirestoreListenerHandle' before returning: \
                  let reg = db.collection(...).addSnapshotListener { ... } \
                  return FirestoreListenerHandle(reg) \
                This gives callers a typed handle that the compiler can track through cleanup paths.
                """
            ),
            .forbidInlineClosureArgument(
                functionName: "runTransaction",
                ruleID: "REPOSITORY_NO_INLINE_FIRESTORE_TRANSACTION",
                message: "Firestore transaction blocks must not be declared inline in an actor-isolated Repository method. Firebase invokes the block on its transaction queue, which causes a Swift executor precondition trap.",
                fix: """
                Move the transaction block into a 'nonisolated static func make...TransactionBlock(...) -> (Transaction, NSErrorPointer) -> sending Any?' factory. \
                Capture only DocumentReference values and immutable scalars before calling runTransaction. \
                Pass the factory result to runTransaction; never dispatch transaction work to MainActor.
                """
            )
        ]
    )

    // -------------------------------------------------------------------------
    // STORE  (Sources/Store/)
    // Allowed imports: Foundation, Observation
    // Forbidden: SwiftUI, UIKit, Firebase
    // Observable app state and domain orchestration.
    // -------------------------------------------------------------------------
    static let store = LayerConfig(
        name: "Store",
        subdirectory: "Store",
        rules: [
            .forbidImport(
                pattern: "SwiftUI",
                ruleID: "STORE_NO_SWIFTUI",
                message: "Store/ must not import SwiftUI. The app store is UI-framework independent.",
                fix: "Remove 'import SwiftUI'. Convert to SwiftUI types in the View layer."
            ),
            .forbidImport(
                pattern: "UIKit",
                ruleID: "STORE_NO_UIKIT",
                message: "Store/ must not import UIKit.",
                fix: "Remove 'import UIKit'. Store Data or URL and convert in the View layer."
            ),
            .forbidImport(
                pattern: "Firebase",
                ruleID: "STORE_NO_FIREBASE",
                message: "Store/ must not import Firebase. The store talks to Repositories, not the SDK.",
                fix: "Remove the Firebase import. Inject a Repository protocol and call it from the store."
            ),
            .forbidUntypedStoredProperty(
                forbiddenTypes: ["AnyObject", "Any"],
                nameSuffixes: ["Handle", "Listener", "Registration", "Subscription", "Cancellable"],
                ruleID: "STORE_NO_UNTYPED_HANDLE",
                message: "Store/ must not store cancellable resources as 'AnyObject?' or 'Any?'.",
                fix: "Use the typed 'ListenerHandle?' protocol and cancel it in deinit."
            ),
            .requireDeinitCleanup(
                propertyTypePattern: "ListenerHandle",
                cleanupMethodName: "cancel",
                ruleID: "STORE_HANDLE_REQUIRES_DEINIT_CLEANUP",
                message: "Type stores a ListenerHandle? without a deinit that calls .cancel(). A leaked listener keeps the Firestore gRPC channel alive.",
                fix: "Add a deinit that calls .cancel() on every ListenerHandle? stored property."
            )
        ]
    )

    // -------------------------------------------------------------------------
    // DESIGN SYSTEM  (Sources/DesignSystem/)
    // Phase 10b — design tokens + reusable SwiftUI components consumed by
    // Views and ViewModels alike. Auto-generated Tokens (DSColor / DSDimension /
    // DSFont) come from `ds export --target ios` against design-system-builder
    // and are checked in under DesignSystem/Tokens/. Hand-written compound
    // components (Chip, Button, Modal, BottomSheet, TabBar) live under
    // DesignSystem/Components/.
    //
    // Allowed imports: SwiftUI, UIKit (DSColor uses UITraitCollection for the
    //   light/dark resolver), Foundation, CoreGraphics
    // Forbidden: Firebase (this layer is presentation-only — never talks to
    //   the network or persistence)
    // -------------------------------------------------------------------------
    static let designSystem = LayerConfig(
        name: "DesignSystem",
        subdirectory: "DesignSystem",
        rules: [
            .forbidImport(
                pattern: "Firebase",
                ruleID: "DESIGN_SYSTEM_NO_FIREBASE",
                message: "DesignSystem/ must not import Firebase. Design tokens and components are presentation-only.",
                fix: """
                Remove the Firebase import from DesignSystem code. \
                The DesignSystem layer must remain a pure presentation layer — colors, sizing, fonts, and reusable components only. \
                Any data dependency belongs in a ViewModel or Repository.
                """
            )
        ]
    )
}
