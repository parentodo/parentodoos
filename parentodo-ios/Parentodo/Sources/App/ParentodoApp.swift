import SwiftUI
import FirebaseCore
import FirebaseCrashlytics
import GoogleSignIn

@main
struct ParentodoApp: App {
    @State private var appState = AppState()

    init() {
        FirebaseApp.configure()
        // Crashlytics collection — toggle to false for GDPR consent gating
        Crashlytics.crashlytics().setCrashlyticsCollectionEnabled(true)
        if let clientID = FirebaseApp.app()?.options.clientID {
            GIDSignIn.sharedInstance.configuration = GIDConfiguration(clientID: clientID)
        }

    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(appState)
                .onOpenURL { url in
                    GIDSignIn.sharedInstance.handle(url)
                }
        }
    }
}
