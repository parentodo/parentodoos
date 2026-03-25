import SwiftUI
import FirebaseCore
import FirebaseCrashlytics
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState = AppState()
    private let authRepository: AuthRepository
    private let userRepository: UserRepository

    init() {
        let isTesting = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

        FirebaseApp.configure()

        // Skip Crashlytics + GIDSignIn in test host — they may throw NSExceptions
        // that kill the test runner before tests can start.
        if isTesting {
            authRepository = AuthRepository()
            userRepository = UserRepository()
            return
        }

        // Crashlytics collection — toggle to false for GDPR consent gating
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)

        // Wrap post-Firebase setup in ObjC exception catcher.
        // NSExceptions (e.g. from Firebase/Firestore internals) can't be caught
        // by Swift do-catch. This records the exception to Crashlytics before crashing.
        var auth: AuthRepository?
        var user: UserRepository?

        if let error = ObjCExceptionCatcher.runCatching({
            if let clientID = FirebaseApp.app()?.options.clientID {
                GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
            }
            auth = AuthRepository()
            user = UserRepository()
        }) {
            let name = (error as NSError).userInfo["ExceptionName"] ?? "unknown"
            let reason = (error as NSError).userInfo["ExceptionReason"] ?? "unknown"
            CrashLogger.recordError(error, context: [
                "phase": "startup",
                "exceptionName": "\(name)",
                "exceptionReason": "\(reason)"
            ])
            CrashLogger.log("FATAL NSException during startup: \(name) — \(reason)")
            // Re-crash after recording — Crashlytics persists to disk synchronously,
            // so the non-fatal will be uploaded on next launch.
            fatalError("Startup NSException recorded to Crashlytics: \(name) — \(reason)")
        }

        authRepository = auth!
        userRepository = user!
    }

    var body: some Scene {
        WindowGroup {
            RootView(
                authRepository: authRepository,
                userRepository: userRepository
            )
            .environment(appState)
            .onOpenURL { url in
                // Priority 1: Magic link sign-in
                if authRepository.isSignInWithEmailLink(url.absoluteString) {
                    appState.pendingMagicLinkURL = url
                    return
                }
                // Priority 2: Google OAuth callback
                GIDSignIn.sharedInstance.handle(url)
            }
        }
    }
}
