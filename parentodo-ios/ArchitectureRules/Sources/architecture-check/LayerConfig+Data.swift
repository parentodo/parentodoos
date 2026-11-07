// =============================================================================
// LayerConfig+Data.swift — Models, Store, Repositories
// =============================================================================

extension LayerConfig {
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
}
