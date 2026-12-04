// =============================================================================
// LayerConfig+Presentation.swift — Views, ViewModels, DesignSystem
// =============================================================================

extension LayerConfig {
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
                    "expandedTodoId", "selected"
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
                Move .onTapGesture onto a background view (for example DSColor.surfacePage.onTapGesture { } inside \
                .background(...)). A gesture on the container also fires when a Button inside it is tapped, so the \
                container reacts to a touch the user aimed at the control.
                """
            ),
            .requireAccessibilityIdentifier(
                interactiveTypes: [
                    "Button", "TextField", "SecureField", "Toggle", "Slider", "Picker",
                    "DatePicker", "Stepper", "Link", "NavigationLink",
                ],
                excludedPathFragments: [],
                ruleID: "VIEW_INTERACTIVE_NEEDS_A11Y_ID",
                message: "An interactive control needs .accessibilityIdentifier so a UI test can address it.",
                fix: """
                Add .accessibilityIdentifier("screen-control") to the control's statement, for example \
                .accessibilityIdentifier("setting-member-archive"). Use the screen prefix the UI tests already \
                query (onboarding-, login-, setting-, todo-row-=, tab-). Alert and confirmationDialog actions \
                are exempt because a UI test reaches them by label.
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
                Steps: (1) Put the operation in a Store intent method or a Store service in Sources/Store/; Guide writes go through store.guides (GUIDE_ENTRY_ONLY). \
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
        ] + viewDriftRules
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
                (3) Do not hold a repository in the ViewModel: put the call in a Store intent method or a Store service \
                (Sources/Store/) and call that instead. UI_NO_REPOSITORY refuses repository names in ViewModels.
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
                ViewModels are @Observable classes that hold screen state and orchestrate actions; domain rules live in Models, Store or a service. They never have 'var body'. \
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
                message: "ViewModels/ must not hold or instantiate Repository types. Put the call in a Store intent method or a Store service.",
                fix: """
                Remove 'XxxRepository()' from this ViewModel. \
                Steps: (1) Add the operation as a method of FamilyDataStore (Sources/Store/) or of a service it owns. \
                (2) The Store holds the repository protocol and calls it; the ViewModel calls the Store method. \
                (3) At the DI root (Sources/App/Session.swift), construct the concrete repository and pass it to the Store. \
                This keeps the ViewModel testable with a fake Store instead of MockTodoRepository.
                """
            ),
            .forbidTypeDowncast(
                typePattern: "Repository",
                ruleID: "VIEWMODEL_NO_REPOSITORY_DOWNCAST",
                message: "ViewModels/ must not downcast a Repository protocol to its concrete type.",
                fix: "Remove 'x as? XxxRepository'. Add the method you need to the Repository protocol instead."
            )
        ] + viewModelDriftRules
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
