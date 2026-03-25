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
        FirebaseApp.configure()
        // Crashlytics collection — toggle to false for GDPR consent gating
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
        if let clientID = FirebaseApp.app()?.options.clientID {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        }
        // Repositories must be created AFTER FirebaseApp.configure()
        // because Firestore.firestore() requires Firebase to be initialized
        authRepository = AuthRepository()
        userRepository = UserRepository()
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
